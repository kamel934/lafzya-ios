import AVFoundation
import CryptoKit

// Un son mono de 100 ms avec attaque et extinction douces, sans fichier à télécharger.
enum RecitationTone {
    static let wave: Data = {
        let rate = 24000, frames = rate / 10
        var data = Data("RIFF".utf8)
        func write<T:FixedWidthInteger>(_ x:T) {
            var value = x.littleEndian
            withUnsafeBytes(of:&value) { data.append(contentsOf:$0) }
        }
        write(UInt32(36 + frames * 2))
        data.append(contentsOf:"WAVEfmt ".utf8)
        write(UInt32(16)); write(UInt16(1)); write(UInt16(1))
        write(UInt32(rate)); write(UInt32(rate * 2)); write(UInt16(2)); write(UInt16(16))
        data.append(contentsOf:"data".utf8)
        write(UInt32(frames * 2))
        for i in 0..<frames {
            let t = Double(i) / Double(rate)
            let envelope = min(1, t / 0.006) * pow(1 - t * 10, 2)
            write(Int16(6300 * envelope * sin(2 * Double.pi * t * (620 - 1050 * t))))
        }
        return data
    }()
}

enum VoiceClips {
    private static let queue = DispatchQueue(label: "fr.lafzya.extraits", qos: .utility)
    #if os(macOS)
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    #else
    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Extraits", isDirectory: true)
    #endif
    static func url(_ id: String) -> URL {
        let name = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".m4a")
    }
    static func available(_ id: String) async -> Bool {
        await withCheckedContinuation { result in
            queue.async { result.resume(returning: FileManager.default.fileExists(atPath: url(id).path)) }
        }
    }
    static func delete(_ id: String) { queue.sync { try? FileManager.default.removeItem(at: url(id)) } }
    static func deleteAll() throws {
        try queue.sync {
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        }
    }
    static func save(_ samples: [Float], id: String) {
        guard samples.count >= 1600 else { return }
        queue.async {
            let path = url(id)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var root = folder
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try root.setResourceValues(values)
                let settings: [String:Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1,
                    AVSampleRateKey: 16000.0, AVEncoderBitRateKey: 32000,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
                ]
                let file = try AVAudioFile(forWriting: path, settings: settings)
                #if os(iOS)
                try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete], ofItemAtPath: path.path)
                #endif
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)),
                      let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
                buffer.frameLength = buffer.frameCapacity
                samples.withUnsafeBufferPointer { ptr in channel.update(from: ptr.baseAddress!, count: samples.count) }
                try file.write(from: buffer)
            } catch {
                try? FileManager.default.removeItem(at: path)
                DispatchQueue.main.async { NotificationCenter.default.post(name: .clipFailed, object: nil) }
            }
        }
    }
}

extension Notification.Name {
    static let clipFailed = Notification.Name("LafzyaClipFailed")
}

#if os(iOS)
import SwiftUI
import Tilawa

enum MicrophoneFailure: Error { case denied, unavailable }

// Un seul tap alimente le moteur et, sur demande, une mémoire circulaire de 24 s.
// Aucun fichier de séance complète n’est créé.
final class LocalMicrophone: @unchecked Sendable {
    private var session: TilawaSession
    private let engine = AVAudioEngine()
    private let capture: Bool
    private let lock = NSLock()
    private var ring = [Float]()
    private var cursor = 0
    private var stopped = false
    private var converter: AVAudioConverter?
    private var scheduled = [String:Int]()
    private static let rate = 16000
    private let output = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!

    private init(_ live: TilawaSession, capture: Bool) {
        self.session = live
        self.capture = capture
        ring = Array(repeating: 0, count: Self.rate * 24)
    }
    @MainActor static func open(_ live: TilawaSession, capture: Bool) async throws -> LocalMicrophone {
        let granted: Bool = await withCheckedContinuation { c in
            AVAudioApplication.requestRecordPermission { c.resume(returning: $0) }
        }
        guard granted else { throw MicrophoneFailure.denied }
        try Task.checkCancellation()
        let mic = LocalMicrophone(live, capture: capture)
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try audio.setActive(true)
            let node = mic.engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0,
                  let converter = AVAudioConverter(from: format, to: mic.output) else { throw MicrophoneFailure.unavailable }
            converter.downmix = true
            mic.converter = converter
            node.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak mic] buffer, _ in mic?.ingest(buffer) }
            mic.engine.prepare()
            try mic.engine.start()
            return mic
        } catch {
            mic.closeInput()
            throw MicrophoneFailure.unavailable
        }
    }

    private func ingest(_ input: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, let converter, converter.inputFormat == input.format else { return }
        let length = Double(input.frameLength) * 16000 / input.format.sampleRate
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(length) + 32) else { return }
        var sent = false
        converter.convert(to: buffer, error: nil) { _, flag in
            flag.pointee = sent ? .noDataNow : .haveData
            defer { sent = true }
            return sent ? nil : input
        }
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        session.pushAudio(samples, sampleRate: 16000)
        for sample in samples { ring[cursor % ring.count] = sample; cursor += 1 }
        flush(final: false)
    }

    // Une écoute neuve prend la suite, avec les dernières secondes de son : rien de ce qui vient d’être dit n’est perdu.
    func pass(to next: TilawaSession, last seconds: Double) {
        lock.lock()
        defer { lock.unlock() }
        session = next
        var start = cursor - min(cursor, ring.count, max(0, Int(seconds * Double(Self.rate))))
        while start < cursor {
            let end = min(cursor, start + Self.rate / 5)
            next.pushAudio((start..<end).map { ring[$0 % ring.count] }, sampleRate: 16000)
            start = end
        }
    }

    func mark(_ id: String, ms: Double) {
        guard capture, ms.isFinite, ms >= 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        scheduled[id] = min(cursor, Int(ms * 16))
        flush(final: stopped)
    }
    func retract(_ id: String) {
        lock.lock()
        scheduled[id] = nil
        lock.unlock()
        VoiceClips.delete(id)
    }
    private func flush(final: Bool) {
        for (id, point) in scheduled where final || cursor >= point + Self.rate * 2 {
            scheduled[id] = nil
            let start = max(0,point-Self.rate*6)
            let end = min(cursor,point+Self.rate*2)
            guard start >= cursor-ring.count, end > start else { continue }
            let size = ring.count
            let from = start % size
            let count = end-start
            let first = min(size-from,count)
            var clip = Array(ring[from..<(from+first)])
            if count > first { clip.append(contentsOf: ring.prefix(count-first)) }
            VoiceClips.save(clip, id: id)
        }
    }
    func closeInput() {
        lock.lock()
        if stopped { lock.unlock(); return }
        stopped = true
        flush(final: true)
        lock.unlock()
        engine.stop()
        if converter != nil { engine.inputNode.removeTap(onBus: 0) }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    func stop() async throws -> [TilawaEvent] {
        closeInput()
        return try await current.end()
    }
    private var current: TilawaSession {
        lock.lock()
        defer { lock.unlock() }
        return session
    }
    deinit { closeInput() }
}

struct ClipButton: View {
    let id: String
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var failed = false
    @State private var exists = false
    var body: some View {
        ZStack {
            if exists {
                Button {
                    if playing { stop(); return }
                    do {
                        let session = AVAudioSession.sharedInstance()
                        try session.setCategory(.playback, mode: .spokenAudio)
                        try session.setActive(true)
                        let audio = try AVAudioPlayer(contentsOf: VoiceClips.url(id))
                        player = audio
                        guard audio.play() else { throw CocoaError(.fileReadUnknown) }
                        playing = true
                    } catch { stop(); failed = true }
                } label: {
                    Image(systemName: playing ? "stop.circle" : "play.circle").font(.title2).frame(width: 44,height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(playing ? "Arrêter l’extrait" : "Écouter mon erreur")
                .task(id: playing) {
                    while playing && !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                        if player?.isPlaying != true { stop() }
                    }
                }
                .contextMenu {
                    Button("Supprimer l’extrait", role: .destructive) {
                        stop(); VoiceClips.delete(id); exists = false
                    }
                }
            }
        }
        .task(id: id) {
            exists = await VoiceClips.available(id)
        }
        .alert("Extrait indisponible", isPresented: $failed) { Button("OK") {} }
        .onDisappear { stop() }
    }
    private func stop() {
        guard player != nil || playing else { return }
        player?.stop()
        player = nil
        playing = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

@MainActor @Observable final class SurahPlayer {
    private var player: AVPlayer?
    private var task: Task<Void,Never>?
    private var rows = [[Int]]()
    private var repeats = 0
    private var generation = UUID()
    private(set) var current = 0
    private(set) var loading = false
    private(set) var paused = false
    var message: String?
    private(set) var word: Int?
    private(set) var plan: ListeningPlan?
    var playhead: RecitationLocation? {
        guard active, !loading, let plan else { return nil }
        return RecitationLocation(chapter:plan.chapter, verse:current, word:word ?? 1)
    }
    private struct Sync: Decodable {
        struct Payload: Decodable { let surah:Int; let words:[[Int]] }
        let data: Payload
    }
    private static func markers(_ url: URL, chapter: Int) async -> [Int:[[Int]]] {
        var request = URLRequest(url:url)
        request.timeoutInterval = 5
        guard let (bytes,_) = try? await URLSession.shared.data(for:request),
              let sync = try? JSONDecoder().decode(Sync.self,from:bytes), sync.data.surah == chapter else { return [:] }
        return Dictionary(grouping:sync.data.words.filter { $0.count >= 4 && $0[1] > 0 && $0[3] > $0[2] },by:{ $0[0] })
    }
    var active: Bool { player != nil || loading }
    func start(_ plan: ListeningPlan) {
        stop()
        message = nil
        loading = true
        current = plan.first
        self.plan = plan
        repeats = plan.loops
        let token = generation
        task = Task { [weak self] in
            do {
                let key = plan.reciter + "/r1"
                let url = URL(string:"https://api.mp3quran.net/v4/recitations/\(key)/surahs/\(plan.chapter)/ayah-timings")!
                async let words = Self.markers(url.deletingLastPathComponent().appendingPathComponent("word-timings"),chapter:plan.chapter)
                let (data, response) = try await URLSession.shared.data(from: url)
                try Task.checkCancellation()
                guard let self, token == self.generation else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let timings = try JSONDecoder().decode(Timings.self, from: data)
                self.rows = try timings.selected(for: plan)
                let file = String(format: "%03d.mp3",plan.chapter)
                let stream = URL(string:"https://cdn.mp3quran.net/audio/\(key)/\(file)")!
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.playback, mode: .spokenAudio)
                try audio.setActive(true)
                let item = AVPlayerItem(url: stream)
                item.preferredForwardBufferDuration = 12
                let player = AVPlayer(playerItem: item)
                self.player = player
                var waiting = 0
                while item.status == .unknown && waiting < 200 {
                    try await Task.sleep(for: .milliseconds(100))
                    waiting += 1
                }
                guard item.status == .readyToPlay else { throw URLError(.timedOut) }
                item.forwardPlaybackEndTime = CMTime(value: Int64(self.rows.last![2]), timescale: 1000)
                guard await self.seek(plan.first), token == self.generation else { throw URLError(.cannotOpenFile) }
                let marks = await words
                guard self.generation == token else { return }
                self.loading = false
                player.play()
                waiting = 0
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(100))
                    guard self.generation == token else { return }
                    if self.paused { continue }
                    guard item.status != .failed else { throw URLError(.networkConnectionLost) }
                    let seconds = player.currentTime().seconds
                    guard seconds.isFinite else { continue }
                    let ms = Int(seconds * 1000)
                    if let row = self.rows.last(where: { $0[1] <= ms }) { self.current = row[0] }
                    self.word = marks[self.current]?.first(where:{ $0[2] <= ms && ms < $0[3] })?[1]
                    if ms >= self.rows.last![2] - 25 || (item.duration.seconds.isFinite && seconds >= item.duration.seconds - 0.03) {
                        self.repeats -= 1
                        if self.repeats <= 0 { self.stop(); return }
                        guard await self.seek(plan.first), token == self.generation else { return }
                        player.play()
                    }
                    waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate ? waiting+1 : 0
                    if waiting > 250 { throw URLError(.timedOut) }
                    if player.timeControlStatus == .paused { self.paused = true }
                }
            } catch {
                guard let self, self.generation == token, !Task.isCancelled else { return }
                self.stop()
                self.message = "Audio ou minutage indisponible. Vérifiez la connexion et réessayez."
            }
        }
    }

    private func seek(_ verse: Int) async -> Bool {
        guard let player, let row = rows.first(where: { $0[0] == verse }) else { return false }
        let ok = await player.seek(to: CMTime(value: Int64(row[1]),timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        if ok && player === self.player { word = nil; current = verse }
        return ok
    }
    func skip(_ delta: Int) {
        let v = current + delta
        Task { _ = await seek(v) }
    }
    func toggle() {
        paused.toggle()
        if paused { player?.pause() } else { player?.play() }
    }
    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        player?.pause()
        if player != nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        player = nil
        word = nil
        plan = nil
        paused = false
        loading = false
    }
}

#endif

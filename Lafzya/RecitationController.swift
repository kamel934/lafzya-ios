import Foundation
import Observation
import Tilawa
import AVFAudio
import UIKit

@MainActor @Observable
final class RecitationController {
    private(set) var state: ListeningState = .off
    #if DEBUG && targetEnvironment(simulator)
    func simulateLock() { state = .following }

    // La traduction en direct sans micro, arrêtée sur le mot demandé.
    func simulateTranslation(_ reader: Reader, at p: Position?, seeking lost: Bool) {
        translating = true
        seeking = lost
        if let p {
            reader.beginVisit()
            reader.select(p)
        }
        heard = p
        state = p == nil ? .searching : .following
    }

    // Test de bout en bout avec le fichier du SDK, sans micro ni historique utilisateur.
    func verifyVoice(in corpus: URL) async {
        let folder = URL.documentsDirectory
        let result = folder.appendingPathComponent("voice-result.txt")
        do {
            let model = try await loadModel(at: corpus) { progress in
                if progress.stage == "model", progress.fromCache, progress.loaded == 2_293_351 {
                    try? Data("V5".utf8).write(to: folder.appendingPathComponent("voice-cached.txt"))
                }
            }
            let audio = try AVAudioFile(forReading: folder.appendingPathComponent("voice.wav"))
            let session = try await model.startFreeRecitation(policy: SessionPolicy(pronunciation: .all))
            let events = session.events
            while audio.framePosition < audio.length {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 8192) else { break }
                try audio.read(into: buffer)
                if buffer.frameLength == 0 { break }
                session.pushAudio(buffer)
            }
            _ = try await session.end()
            var verses = Set<Int>()
            for try await event in events {
                if case .position(let point) = event, point.state == .locked,
                   let hit = point.observed.first, hit.word.surah == 36 {
                    verses.insert(hit.word.ayah)
                }
            }
            let output = "Yasin \(verses.sorted())"
            try Data(output.utf8).write(to: result, options: .atomic)
        } catch {
            try? Data(String(describing:error).utf8).write(to: result, options: .atomic)
        }
    }
    #endif
    var errorMessage: String?
    var active: Bool { state != .off }
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var engine: Tilawa?

    @ObservationIgnored private var keepTail = false

    private(set) var drill: Drill?
    private(set) var paused = false
    private(set) var deadline: Date?
    private var order = PassageOrder()
    private var missed = MissedWords()
    private var arrived = false
    private(set) var finishedRange = false
    private(set) var startedAt = Date()
    @ObservationIgnored private var alertPlayer: AVAudioPlayer?
    private var lastSignal = -Double.infinity
    private func signal(_ reader: Reader, after prior:String?) {
        let study = reader.study
        guard state != .stopping, !reader.quiz.running, study.visibleSessionErrors != nil,
              study.feedback.vibrates, let issue = study.latest, prior != issue.id else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSignal >= 0.65 else { return }
        lastSignal = now
        let whole = issue.kind == .skipped || issue.kind == .foreign
        UIImpactFeedbackGenerator(style:whole ? .medium : .light).impactOccurred()
        if study.feedback.sounds {
            alertPlayer?.currentTime = 0
            alertPlayer?.play()
        }
    }
    private var lastLocked: Position?
    private var lastBook: Reading?
    private var possible: ForkMatch?
    private var clock = RecitationClock()
    private var capture: LocalMicrophone?
    @ObservationIgnored private var inactivity: Task<Void, Never>?
    // La traduction en direct suit la voix d’un autre, jamais celle de l’utilisateur.
    @ObservationIgnored private var trail = LiveTrail()
    @ObservationIgnored private var live: TilawaSession?
    // L’heure du dernier signe de voix. Vide quand l’écoute en cours n’a encore rien entendu.
    @ObservationIgnored private var voiced: TimeInterval?
    @ObservationIgnored private var renewing: TimeInterval?
    @ObservationIgnored private var books: [Int: Reading] = [:]
    private(set) var translating = false
    private(set) var heard: Position?
    // Vrai après quelques secondes sans mot : le français se repose et attend la suite.
    private(set) var quiet = false
    // Vrai quand la voix récite un passage que Lafzya n’a pas encore trouvé.
    private(set) var seeking = false
    private(set) var interrupted: Position?
    private var interruptedDrill: Drill?
    private(set) var context = ""

    func interrupt(_ reader: Reader) {
        guard active && state != .stopping else { return }
        if translating { stop(); return }
        let p = lastLocked ?? reader.position
        interrupted = p
        interruptedDrill = drill
        let book = lastBook ?? reader.reading
        if book.contains(p), !reader.study.exam && !reader.study.masked {
            let end = book.distance(p)
            context = (max(0,end-2)...end).map { i in
                let q = book.position(at: i)
                return book.verse(q.verse).words[q.index].arabic
            }.joined(separator: " ")
        } else { context = "" }
        stop()
    }

    func dismissResume() { interrupted = nil; interruptedDrill = nil; context = "" }

    func continueFromPause(_ reader: Reader) {
        guard let p = interrupted, !active else { return }
        var range = interruptedDrill
        if let old = range, old.contains(p) {
            // Reprendre le verset interrompu en entier pour que la validation reste possible.
            let resume = old.courseTail == nil ? p : Position.first(p.key)
            range = Drill(first: resume, last: old.last, exam: old.exam, hide: old.hide, courseTail: old.courseTail)
        }
        let resume = range?.first ?? p
        reader.select(resume)
        if reader.study.masked { reader.study.maskFromWord(resume) }
        start(.fromVerse, reader: reader, guided: range)
    }

    private func startClock(_ reader: Reader) {
        inactivity?.cancel()
        clock.heard(at: ProcessInfo.processInfo.systemUptime)
        inactivity = Task { [weak self, weak reader] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, let reader else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if self.translating {
                    let rest = self.clock.expired(at: now, after: LiveTrail.rest)
                    if self.quiet != rest { self.quiet = rest }
                    if let voiced = self.voiced, now - voiced >= LiveTrail.rest { self.renew(since: voiced) }
                    // Une prière compte de longs silences, une salle vide n’en finit pas.
                    guard self.clock.expired(at: now, after: 600) else { continue }
                    self.errorMessage = "La traduction en direct s’est arrêtée après dix minutes sans récitation."
                    self.stop()
                    return
                }
                if self.clock.expired(at: now) {
                    self.interrupt(reader)
                    return
                }
            }
        }
    }

    private func comparePassages(_ p: Position, reader: Reader) {
        guard let last = lastLocked, last != p, let book = lastBook, book.contains(last) else { return }
        if let match = possible {
            if p.key == match.heard.key && (1...3).contains(p.index-match.heard.index) {
                reader.learning.addMatch(match.expected, heard: match.heard)
            }
            possible = nil
        }
        let next = book.distance(last) + 1
        guard next < book.wordCount else { return }
        let expected = book.position(at: next)
        guard expected != p else { return }
        for other in reader.learning.alternatives(expected) where p.key == other.key && (0...3).contains(p.index-other.index) {
            if p.index > other.index { reader.learning.addMatch(expected, heard: other) }
            else { possible = ForkMatch(expected: expected, heard: other) }
            return
        }
    }

    @ObservationIgnored private var timeout: Task<Void, Never>?

    func resume(_ study: Study) {
        study.clearNotice()
        study.resetVoiceTiming()
        missed.rest()
        paused = false
    }

    func start(_ mode: ListeningMode, reader: Reader, guided: Drill? = nil) {
        guard worker == nil else { return }
        let testing = reader.quiz.running
        let temporary = testing && reader.quiz.temporary
        reader.clearWordSelection()
        dismissResume()
        lastLocked = nil
        lastBook = nil
        possible = nil
        let start = reader.position
        drill = guided
        order = PassageOrder()
        missed = MissedWords()
        startedAt = Date()
        lastSignal = -.infinity
        finishedRange = false
        paused = false
        arrived = false
        var remaining = guided?.express == true ? Array(reader.reviewGroups(express: true).dropFirst()) : []
        if (guided?.cue ?? 0) > 0 { remaining = reader.surpriseQueue }
        reader.surpriseQueue = []
        keepTail = false
        reader.study.begin(at: start, exam: guided?.exam == true, temporary:temporary)
        if let guided { reader.study.giveCue(guided, in: reader.reading) }
        let policy = SessionPolicy(pronunciation: reader.study.checks && reader.study.vowels
            ? .all : nil)
        state = .preparing
        errorMessage = nil
        worker = Task {
            var mic: LocalMicrophone?
            var session: TilawaSession?
            var failure: String?
            do {
                let model = try await loadModel(at: reader.corpus.mushaf.pdf.deletingLastPathComponent())
                while true {
                    let origin = drill?.first ?? start
                    let lastVerse = drill?.last.verse ?? reader.reading.chapter.count
                    try Task.checkCancellation()
                    let live: TilawaSession
                    switch drill != nil && drill?.last.chapter != origin.chapter ? .anywhere : mode {
                    case .anywhere:
                        // Aucun indice lié à la page ouverte, même si on change de sourate.
                        live = try await model.startFreeRecitation(policy: policy)
                    case .fromVerse:
                        let range = Passage(surah: origin.chapter, fromAyah: max(1, origin.verse), toAyah: lastVerse)
                        live = try await model.startMemorization(range, policy: policy)
                    }
                    session = live
                    try Task.checkCancellation()
                    let events = live.events
                    mic = try await LocalMicrophone.open(live, capture: !temporary && reader.learning.keepAudio)
                    capture = mic
                    if !testing && !reader.study.exam && reader.study.feedback.sounds {
                        alertPlayer = try? AVAudioPlayer(data:RecitationTone.wave)
                        alertPlayer?.prepareToPlay()
                    }
                    startClock(reader)
                    try Task.checkCancellation()
                    state = .searching
                    if guided?.express == true && deadline == nil {
                        deadline = Date().addingTimeInterval(180)
                        timeout = Task { [weak self] in
                            try? await Task.sleep(for: .seconds(180))
                            if !Task.isCancelled { self?.stop(commitTail: true) }
                        }
                    }
                    for try await event in events {
                        try Task.checkCancellation()
                        consume(event, reader: reader, move: true)
                        if reader.failed || arrived { break }
                    }
                    guard arrived && !reader.failed else { break }
                    if let current = drill, current.courseTail != nil {
                        guard let next = reader.nextCourseDrill(after:current) else { break }
                        remaining = [next]
                    }
                    guard !remaining.isEmpty else { break }
                    inactivity?.cancel()
                    let final = try await mic?.stop()
                    mic = nil
                    session = nil
                    for event in final ?? [] { consume(event, reader: reader, move: false) }
                    try Task.checkCancellation()
                    let next = remaining.removeFirst()
                    drill = next
                    order = PassageOrder()
                    missed = MissedWords()
                    arrived = false
                    paused = false
                    state = .preparing
                    reader.select(next.first)
                    guard !reader.failed, reader.position == next.first else { break }
                    reader.study.nextExercise(next.first)
                    lastLocked = nil
                    lastBook = nil
                    possible = nil
                    reader.study.giveCue(next, in: reader.reading)
                }
            } catch is CancellationError {
                // L’arrêt demandé conserve le bilan des mots déjà reconnus.
            } catch { failure = Self.explain(error) }
            // Une seule session à la fois, y compris si l’arrêt intervient pendant la permission.
            inactivity?.cancel()
            inactivity = nil
            timeout?.cancel()
            timeout = nil
            deadline = nil
            state = .stopping
            alertPlayer = nil
            let final: [TilawaEvent]?
            if let mic { final = try? await mic.stop() }
            else { final = try? await session?.end() }
            for event in final ?? [] {
                consume(event, reader: reader, move: keepTail || !Task.isCancelled)
            }
            if !Task.isCancelled { errorMessage = failure } else { failure = nil }
            if !translating { report(missed.finish(), reader) }
            capture = nil
            finishedRange = arrived
            if testing && reader.quiz.running {
                reader.quiz.spoken.formUnion(reader.study.spoken)
                reader.quiz.errors.append(contentsOf:reader.study.sessionErrors)
            }
            // Une page tournée ou un mot touché arrête aussi le micro : le bilan n’a plus sa place à l’écran.
            let recap = keepTail || !Task.isCancelled || interrupted != nil
            let report = reader.study.finishSession(in: recap ? reader.corpus.mushaf : nil)
            let show = guided != nil || reader.study.feedback == .silent
            if !testing && !reader.quiz.running && interrupted == nil && show && reader.panel == nil && reader.pending == nil && (report || guided != nil) && failure == nil && (!Task.isCancelled || keepTail || guided?.exam == true) {
                reader.panel = report ? .report : .emptyReport
            }
            drill = nil
            paused = false
            state = .off
            worker = nil
        }
    }

    private static func explain(_ error: Error) -> String {
        switch error {
        case MicrophoneFailure.denied: return "Autorisez le microphone pour Lafzya dans les réglages de l’iPhone."
        case MicrophoneFailure.unavailable: return "Le microphone est indisponible. Vérifiez la source audio puis réessayez."
        default: return "Le suivi vocal est indisponible. Vous pouvez continuer la lecture et réessayer."
        }
    }

    // Suivre un imam, une radio ou une vidéo : ni erreurs, ni bilan, ni progrès.
    // La page accompagne la voix et sa propre lecture attend à sa place.
    func translate(_ reader: Reader) {
        guard worker == nil, !reader.study.exam else { return }
        reader.clearWordSelection()
        dismissResume()
        drill = nil
        lastLocked = nil
        lastBook = nil
        startedAt = Date()
        finishedRange = false
        paused = false
        quiet = false
        keepTail = false
        errorMessage = nil
        trail = LiveTrail()
        voiced = nil
        renewing = nil
        seeking = false
        heard = nil
        translating = true
        state = .preparing
        worker = Task {
            var mic: LocalMicrophone?
            var failure: String?
            do {
                let model = try await loadModel(at: reader.corpus.mushaf.pdf.deletingLastPathComponent())
                try Task.checkCancellation()
                while true {
                    let session = try await model.startFreeRecitation(policy: SessionPolicy(pronunciation: nil))
                    live = session
                    try Task.checkCancellation()
                    let events = session.events
                    if let mic {
                        // Le son reçu depuis le dernier mot, sans la fin de ce mot.
                        let silence = ProcessInfo.processInfo.systemUptime - (renewing ?? 0)
                        renewing = nil
                        mic.pass(to: session, last: silence - 0.8)
                    } else {
                        let input = try await LocalMicrophone.open(session, capture: false)
                        mic = input
                        capture = input
                        startClock(reader)
                        try Task.checkCancellation()
                        state = .searching
                    }
                    do {
                        for try await event in events {
                            try Task.checkCancellation()
                            if case .position(let point) = event, renewing == nil { follow(point, reader: reader) }
                            if reader.failed { break }
                        }
                    } catch {
                        // Une écoute que l’on vient de fermer peut se plaindre : la suivante la remplace.
                        guard renewing != nil, !(error is CancellationError) else { throw error }
                    }
                    guard renewing != nil, !Task.isCancelled, !reader.failed else { break }
                }
            } catch is CancellationError {
                // Arrêté par l’utilisateur ou par le silence.
            } catch { failure = Self.explain(error) }
            inactivity?.cancel()
            inactivity = nil
            reader.endVisit()
            state = .stopping
            if let mic { _ = try? await mic.stop() } else { _ = try? await live?.end() }
            if !Task.isCancelled { errorMessage = failure }
            capture = nil
            live = nil
            books = [:]
            translating = false
            quiet = false
            seeking = false
            state = .off
            worker = nil
        }
    }

    // Plus personne ne récite : l’écoute en cours se ferme, une neuve attend la suite.
    private func renew(since moment: TimeInterval) {
        voiced = nil
        renewing = moment
        seeking = false
        trail.restart()
        books = [:]
        live?.dispose()
    }

    private func follow(_ point: PositionEvent, reader: Reader) {
        let now = ProcessInfo.processInfo.systemUptime, certain = point.state == .locked
        if point.observed.isEmpty { guard point.state == .lost, voiced != nil else { return } } else { voiced = now }
        let guesses = point.observed.prefix(certain ? 1 : point.observed.count).compactMap { hit -> LiveGuess? in
            guard let word = Self.locate(hit.word, in: reader), let first = Self.locate(hit.span.start, in: reader) else { return nil }
            return LiveGuess(word: word, first: first, confidence: hit.confidence)
        }
        let chapters = reader.corpus.chapters
        let moved = trail.hear(guesses, certain: certain, words: { self.text(of: $0, reader) }, count: { chapters[$0 - 1].count })
        if seeking != trail.lost { seeking = trail.lost }
        guard moved, let next = trail.place else { return }
        clock.heard(at: now)
        if quiet { quiet = false }
        guard heard != next else { return }
        // La page ne quitte sa lecture qu’au premier mot entendu.
        if heard == nil { reader.beginVisit() }
        reader.select(next)
        guard reader.position == next else { return }
        heard = next
        state = .following
    }

    // Les mots d’un verset sans leurs signes, pour reconnaître les mêmes mots ailleurs.
    private func text(of p: Position, _ reader: Reader) -> [String] {
        let chapters = reader.corpus.chapters
        guard chapters.indices.contains(p.chapter - 1), (1...chapters[p.chapter - 1].count).contains(p.verse) else { return [] }
        let book = books[p.chapter] ?? (p.chapter == reader.reading.chapter.id ? reader.reading : try? reader.corpus.read(p.chapter))
        books[p.chapter] = book
        return book?.verse(p.verse).words.map { LocalSearch.fold($0.arabic) } ?? []
    }

    private static func locate(_ word: WordRef, in reader: Reader) -> Position? {
        RecitationLocation(chapter: word.surah, verse: word.ayah, word: word.word).position(in: reader.corpus.mushaf)
    }

    private func consume(_ event: TilawaEvent, reader: Reader, move: Bool) {
        func locate(_ word: WordRef) -> Position? { Self.locate(word, in: reader) }
        switch event {
        case .checker(let issue):
            var state = issue.state.rawValue
            if paused && state != "resolved" && state != "uncertain" { return }
            guard let p = locate(issue.location), drill?.contains(p) != false,
                  let kind = Slip.classify(issue.errorClass.rawValue,
                                           expected: issue.expected, heard: issue.observed) else { return }
            if state == "uncertain", !paused, kind == .wrong || !reader.study.peeked.contains(p),
               HeardSlip.counts(kind, confidence: issue.confidence, at: p, last: lastLocked) { state = "confirmed" }
            if let locked = lastLocked, p.chapter != locked.chapter, state == "confirmed" { return }
            let detail = (kind == .vowel || kind == .consonant) ? ReviewItem.difference(issue.expected, issue.observed) : nil
            if kind == .skipped && state == "confirmed" &&
                reader.study.sessionErrors.contains(where:{ $0.kind == .skipped && $0.position.key == p.key }) { return }
            let prior = reader.study.latest?.id
            reader.study.check(id: issue.id, state: state, at: p, kind: kind, detail: detail)
            if state == "confirmed" { signal(reader,after:prior) }
            let clipID = reader.study.eventID(issue.id)
            if state == "confirmed", reader.learning.keepAudio,
               reader.study.history.first?.id == clipID {
                capture?.mark(clipID, ms: issue.timeMs)
            } else if state == "resolved" || state == "uncertain" {
                capture?.retract(clipID)
            }
            if reader.study.latest == nil {
                if paused { missed.rest() }
                paused = false
            }
            else if prior != reader.study.latest?.id && reader.study.feedback == .pause && !reader.study.exam {
                paused = true
            }
        case .position(let point) where move && !paused && !arrived:
            guard point.state == .locked, let hit = point.observed.first,
                  let next = locate(hit.word) else {
                if state != .stopping { state = point.state == .ambiguous ? .ambiguous : .searching }
                return
            }
            var first = locate(hit.span.start)
            let current = lastLocked.map { _ in lastBook ?? reader.reading } ?? reader.reading
            let prior = reader.study.latest?.id
            switch order.inspect(last:lastLocked,next:next,start:first,book:current) {
            case .wait: return
            case .foreign(let expected):
                reader.study.check(id:UUID().uuidString,state:"confirmed",at:expected,kind:.foreign)
                signal(reader,after:prior)
                return
            case .skip(let skipped):
                for v in skipped {
                    let p = Position(chapter:next.chapter,verse:v,index:0)
                    if !reader.study.sessionErrors.contains(where:{ $0.kind == .skipped && $0.position.key == p.key }) {
                        reader.study.check(id:"jump-\(p.key)",state:"confirmed",at:p,kind:.skipped)
                    }
                }
                signal(reader,after:prior)
                if first?.key != next.key { first = next }
            case .accept: break
            }
            if !reader.quiz.running && lastLocked != next { comparePassages(next, reader: reader) }
            if let drill, !drill.contains(next) {
                if next.order > drill.last.order && state == .following { arrived = true }
                return
            }
            if next != reader.position { reader.select(next) }
            guard reader.position == next else { return }
            if lastLocked != next { clock.heard(at: ProcessInfo.processInfo.systemUptime) }
            report(missed.hear(next, from: first, after: lastLocked, in: reader.reading), reader)
            signal(reader,after:prior)
            lastLocked = next
            lastBook = reader.reading
            if let drill, let lower = first, lower.order < drill.first.order { first = drill.first }
            let completed = reader.study.totals.completed
            reader.study.follow(next, spanStart: first, in: reader.reading, timeMs: point.timeMs)
            if reader.study.totals.completed > completed { reader.learning.markDay() }
            arrived = next == drill?.last && !paused
            if arrived { report(missed.finish(), reader) }
            if state != .stopping { state = .following }
        default: break
        }
    }

    private func report(_ words: [Position], _ reader: Reader) {
        for p in reader.study.overlooked(words) where drill?.contains(p) != false {
            reader.study.check(id: "gap-\(p.key)-\(p.index)", state: "confirmed", at: p, kind: .omitted)
        }
    }

    func stop(commitTail: Bool = false) {
        guard let worker else { return }
        inactivity?.cancel()
        capture?.closeInput()
        keepTail = commitTail
        state = .stopping
        worker.cancel()
    }

    private func loadModel(at corpus: URL, progress: (@Sendable (LoadProgress) -> Void)? = nil) async throws -> Tilawa {
        if let engine { return engine }
        let files = corpus.appendingPathComponent("Voice", isDirectory: true)
        // Le cache en lecture seule est fourni avec l’app. Aucun téléchargement au premier usage.
        var options = TilawaOptions(tier: .lite, telemetry: false, onProgress: progress)
        // Chez Tilawa 2.5.1, le registre v3 charge le suivi Lite et le vérificateur V5.
        // SessionPolicy.pronunciation active la vérification à chaque mot aligné.
        options.models = "v3"
        options.cacheDirectory = files
        options.assetBase = files
        let model = try await Tilawa.create(options)
        engine = model
        return model
    }
}

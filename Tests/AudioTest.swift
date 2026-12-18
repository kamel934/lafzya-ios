import AVFoundation

@main struct AudioTest {
    static func main() async throws {
        let signal = try AVAudioPlayer(data:RecitationTone.wave)
        precondition(abs(signal.duration - 0.1) < 0.001 && signal.numberOfChannels == 1)
        let id = UUID().uuidString
        defer { try? VoiceClips.deleteAll() }
        VoiceClips.save(Array(repeating: 0, count: 8 * 16000), id: id)
        let saved = await VoiceClips.available(id)
        precondition(saved)
        let path = VoiceClips.url(id)
        let file = try AVAudioFile(forReading: path)
        precondition(file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
        precondition(file.processingFormat.sampleRate == 16000 && file.processingFormat.channelCount == 1)
        precondition(abs(file.length - 128000) < 4096)
        let bytes = try Data(contentsOf: path).count
        precondition(bytes > 0 && bytes < 50000)
        VoiceClips.delete(id)
        let remains = await VoiceClips.available(id)
        precondition(!remains)
        print("OK — AAC mono 16 kHz, 8 s, \(bytes) octets, suppression.")
    }
}

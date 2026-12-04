import AVFoundation
import UIKit

/// Records a meeting to a small AAC file. Keeps going with the screen locked
/// (the app has the audio background mode) and keeps the screen awake while open.
@MainActor
final class MeetingRecorder: NSObject, ObservableObject {
    enum State: Equatable { case idle, recording, paused }

    @Published private(set) var state: State = .idle
    @Published private(set) var elapsed: TimeInterval = 0
    /// 0...1, for the level meter.
    @Published private(set) var level: Float = 0

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private(set) var fileURL: URL?
    private(set) var startedAt: Date?

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(in directory: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)

        let url = directory.appendingPathComponent("\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else { throw RecorderError.couldNotStart }
        try? (url as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)

        self.recorder = recorder
        fileURL = url
        startedAt = Date()
        state = .recording
        UIApplication.shared.isIdleTimerDisabled = true
        startTimer()
    }

    func pause() {
        recorder?.pause()
        state = .paused
    }

    func resume() {
        recorder?.record()
        state = .recording
    }

    /// Stops and returns the file and its length.
    func stop() -> (url: URL, duration: TimeInterval)? {
        let duration = recorder?.currentTime ?? elapsed
        recorder?.stop()
        recorder = nil
        timer?.invalidate()
        timer = nil
        state = .idle
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard let url = fileURL else { return nil }
        fileURL = nil
        return (url, max(duration, elapsed))
    }

    /// Throws the recording away.
    func discard() {
        if let result = stop() {
            try? FileManager.default.removeItem(at: result.url)
        }
        elapsed = 0
    }

    private func startTimer() {
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let recorder, state == .recording else { return }
        elapsed = recorder.currentTime
        recorder.updateMeters()
        // -50 dB and below is silence.
        let power = recorder.averagePower(forChannel: 0)
        level = max(0, min(1, (power + 50) / 50))
    }

    enum RecorderError: LocalizedError {
        case couldNotStart
        var errorDescription: String? { "The microphone couldn't start. Check it isn't in use by another app." }
    }
}

import AVFoundation
import Speech

/// Turns a meeting recording into text, on the device.
/// iOS 26 and later use Apple's newer long-form speech model; older versions use
/// on-device dictation.
enum MeetingTranscriber {
    enum TranscriberError: LocalizedError {
        case notAllowed, unavailable, nothingHeard

        var errorDescription: String? {
            switch self {
            case .notAllowed: return "Docket Pad isn't allowed to use speech recognition. Turn it on in Settings > Docket Pad."
            case .unavailable: return "Speech recognition isn't available on this device right now."
            case .nothingHeard: return "No speech was found in the recording."
            }
        }
    }

    static func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    static func transcribe(_ url: URL) async throws -> String {
        if #available(iOS 26.0, *) {
            if let text = try? await transcribeWithAnalyzer(url), !text.isEmpty {
                return text
            }
        }
        return try await transcribeWithDictation(url)
    }

    @available(iOS 26.0, *)
    private static func transcribeWithAnalyzer(_ url: URL) async throws -> String {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-GB")) else {
            throw TranscriberError.unavailable
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)

        let collector = Task { () -> [String] in
            var parts: [String] = []
            for try await result in transcriber.results {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { parts.append(text) }
            }
            return parts
        }

        if let lastSample = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: lastSample)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        let parts = try await collector.value
        return parts.joined(separator: " ")
    }

    private static func transcribeWithDictation(_ url: URL) async throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw TranscriberError.notAllowed }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-GB")) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else { throw TranscriberError.unavailable }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let text: String = try await withCheckedThrowingContinuation { continuation in
            var finished = false
            var segments: [String] = []
            _ = recognizer.recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let result, result.isFinal {
                    segments.append(result.bestTranscription.formattedString)
                }
                if let error {
                    finished = true
                    if segments.isEmpty {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: segments.joined(separator: " "))
                    }
                } else if result?.isFinal == true {
                    finished = true
                    continuation.resume(returning: segments.joined(separator: " "))
                }
            }
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { throw TranscriberError.nothingHeard }
        return clean
    }
}

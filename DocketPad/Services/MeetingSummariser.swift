import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct MeetingNotes: Equatable {
    var title: String
    var summary: String
    var actionPoints: [String]
    /// False when Apple Intelligence wasn't available and the basic extractor was used.
    var usedAppleIntelligence: Bool
}

/// Writes a summary and action points from a transcript. Uses Apple Intelligence's
/// on-device model where the iPad has it switched on; otherwise picks out likely
/// actions with simple rules. Nothing leaves the device either way.
enum MeetingSummariser {
    static func summarise(_ transcript: String) async -> MeetingNotes {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), OnDeviceModel.isAvailable,
           let notes = try? await OnDeviceModel.summarise(transcript) {
            return notes
        }
        #endif
        return basic(transcript)
    }

    static var appleIntelligenceAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return OnDeviceModel.isAvailable }
        #endif
        return false
    }

    // MARK: Basic rules (no Apple Intelligence)

    private static let actionPattern = #"\b(i'll|i will|we'll|we will|you'll|he'll|she'll|they'll|will you|can you|could you|need to|needs to|have to|has to|going to|action|follow up|follow-up|to do|todo|make sure|remember to|let's|send|email|call|ring|book|chase|check|update|arrange|organise|organize|by (monday|tuesday|wednesday|thursday|friday|tomorrow|next week|the end of))\b"#

    static func basic(_ transcript: String) -> MeetingNotes {
        let sentences = splitSentences(transcript)
        let actions = sentences.filter { sentence in
            sentence.split(separator: " ").count >= 4 &&
            sentence.lowercased().range(of: actionPattern, options: .regularExpression) != nil
        }
        let summarySentences = sentences.filter { $0.split(separator: " ").count >= 6 }.prefix(4)
        let summary = summarySentences.isEmpty ? String(transcript.prefix(400)) : summarySentences.joined(separator: " ")
        return MeetingNotes(
            title: "",
            summary: summary,
            actionPoints: Array(actions.prefix(12)),
            usedAppleIntelligence: false
        )
    }

    static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { substring, _, _, _ in
            if let s = substring?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                sentences.append(s)
            }
        }
        return sentences
    }

    /// Splits a long transcript into pieces the on-device model can read in one go.
    static func chunks(_ text: String, maxCharacters: Int = 5_000) -> [String] {
        var result: [String] = []
        var current = ""
        for sentence in splitSentences(text) {
            if current.count + sentence.count + 1 > maxCharacters, !current.isEmpty {
                result.append(current)
                current = ""
            }
            current += current.isEmpty ? sentence : " " + sentence
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
enum OnDeviceModel {
    @Generable
    struct Notes {
        @Guide(description: "A short title for the meeting, four to eight words")
        var title: String
        @Guide(description: "Three to six plain sentences saying what was discussed and decided")
        var summary: String
        @Guide(description: "Each action agreed in the meeting, as a short instruction starting with a verb, including who and when if they were said")
        var actionPoints: [String]
    }

    @Generable
    struct PartNotes {
        @Guide(description: "The main points discussed in this part, one short sentence each")
        var points: [String]
        @Guide(description: "Each action agreed in this part, as a short instruction starting with a verb, including who and when if they were said")
        var actions: [String]
    }

    static let instructions = """
    You write meeting notes in British English for a busy manager. Use only what is in the \
    transcript: never invent names, dates or decisions. Transcripts come from speech recognition, \
    so ignore filler words and obvious mis-hearings. Keep the wording plain and short.
    """

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func summarise(_ transcript: String) async throws -> MeetingNotes {
        let parts = MeetingSummariser.chunks(transcript)
        let source: String
        if parts.count <= 1 {
            source = "Transcript:\n\(transcript)"
        } else {
            // Long meeting: note each part first, then write the notes from those.
            var points: [String] = []
            var actions: [String] = []
            for part in parts {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(
                    to: "Note the main points and actions in this part of a meeting transcript.\n\n\(part)",
                    generating: PartNotes.self
                )
                points += response.content.points
                actions += response.content.actions
            }
            let joined = "Main points:\n" + points.map { "- \($0)" }.joined(separator: "\n")
                + "\n\nActions:\n" + actions.map { "- \($0)" }.joined(separator: "\n")
            source = String(joined.prefix(6_000))
        }

        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(
            to: "Write the meeting notes: a title, a short summary and the action points.\n\n\(source)",
            generating: Notes.self
        )
        let notes = response.content
        return MeetingNotes(
            title: notes.title.trimmingCharacters(in: .whitespacesAndNewlines),
            summary: notes.summary.trimmingCharacters(in: .whitespacesAndNewlines),
            actionPoints: notes.actionPoints
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty },
            usedAppleIntelligence: true
        )
    }
}
#endif

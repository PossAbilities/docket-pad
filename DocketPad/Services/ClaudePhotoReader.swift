import Foundation
import UIKit

/// Reads handwriting in photos of paper notes with Claude, which copes with messy writing
/// far better than the on-device reader. The photo is sent to Anthropic's API over HTTPS
/// using the API key saved in Settings (kept in the Keychain).
enum ClaudePhotoReader {
    static let keychainKey = "anthropicAPIKey"
    static let model = "claude-sonnet-5-5"
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    static var isConfigured: Bool {
        !(Keychain.get(keychainKey) ?? "").isEmpty
    }

    enum ReaderError: LocalizedError {
        case noKey, badResponse(Int, String), empty

        var errorDescription: String? {
            switch self {
            case .noKey:
                return "Add your Claude API key in Settings to read photos with Claude."
            case .badResponse(let code, let message):
                if code == 401 { return "Claude didn't accept the API key. Check it in Settings." }
                if code == 429 || code == 529 { return "Claude is busy right now. Try again in a moment." }
                return "Claude couldn't read the photo (\(code)). \(message)"
            case .empty:
                return "Claude didn't find any writing in the photo."
            }
        }
    }

    static let instructions = """
    This is a photo of a handwritten note. Copy out the handwriting exactly as written, line \
    by line, keeping the writer's line breaks and a blank line between paragraphs. Correct \
    obvious misreadings only where the intended word is clear from context; keep the writer's \
    own spelling otherwise. Write a drawn tick box at the start of a line as "[ ] " (or "[x] " \
    if it's ticked). Ignore printed rules, margins and page furniture. Reply with only the \
    transcription: no introduction, no notes, no formatting. If there is no handwriting, reply \
    with nothing.
    """

    static func readLines(from images: [UIImage]) async throws -> [String] {
        guard let key = Keychain.get(keychainKey), !key.isEmpty else { throw ReaderError.noKey }
        var all: [String] = []
        for image in images {
            let lines = try await read(image, key: key)
            if !all.isEmpty, !lines.isEmpty { all.append("") }
            all.append(contentsOf: lines)
        }
        if all.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { throw ReaderError.empty }
        return all
    }

    /// Instructions for one line of writing from the page (Smart writing).
    static let lineInstructions = """
    This image is one line of handwriting. Write out exactly what it says. Correct obvious \
    misreadings only where the intended word is clear. Reply with only the text, on one line, \
    with no quotes or notes. If it isn't readable writing (a doodle or a mark), reply with nothing.
    """

    /// Reads any image of handwriting with the given instructions. Nil if no key is set.
    static func transcribe(_ image: UIImage, instructions: String) async throws -> [String]? {
        guard let key = Keychain.get(keychainKey), !key.isEmpty else { return nil }
        return try await read(image, key: key, instructions: instructions)
    }

    private static func read(_ image: UIImage, key: String, instructions: String = ClaudePhotoReader.instructions) async throws -> [String] {
        guard let jpeg = prepared(image).jpegData(compressionQuality: 0.85) else { return [] }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 2_000,
            "messages": [[
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
                    ["type": "text", "text": instructions],
                ],
            ]],
        ]
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? ""
            throw ReaderError.badResponse(status, message)
        }
        let text = (json?["content"] as? [[String: Any]] ?? [])
            .filter { ($0["type"] as? String) == "text" }
            .compactMap { $0["text"] as? String }
            .joined(separator: "\n")
        return text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Upright, and no longer than 1568 pixels on the long side (what Claude reads at full detail).
    private static func prepared(_ image: UIImage) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1568 / max(longest, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

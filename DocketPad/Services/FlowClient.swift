import Foundation
import Security

/// Sends a task to Flow as JSON over HTTPS. The address is any endpoint that accepts a POST:
/// an n8n webhook, or a Supabase Edge Function in front of Flow's tasks table.
/// The token is kept in the Keychain, never in settings.
enum FlowClient {
    static let urlKey = "flowURL"
    static let tokenKey = "flowToken"

    enum FlowError: LocalizedError {
        case notSetUp
        case notSecure
        case rejected(Int)

        var errorDescription: String? {
            switch self {
            case .notSetUp: return "Add your Flow address in Settings first."
            case .notSecure: return "The Flow address must start with https://."
            case .rejected(let code): return code == 0 ? "Flow didn't answer." : "Flow turned it down (error \(code))."
            }
        }
    }

    struct Payload: Encodable {
        let title: String
        let source: String
        let notebook: String
        let sheetNumber: Int
        let pageID: String
        let taskID: String
        let writtenAt: Date
    }

    static func configuredURL() throws -> URL {
        let raw = (UserDefaults.standard.string(forKey: urlKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let url = URL(string: raw), url.host != nil else { throw FlowError.notSetUp }
        guard url.scheme?.lowercased() == "https" else { throw FlowError.notSecure }
        return url
    }

    static func send(_ task: NoteTask, notebookTitle: String) async throws {
        let payload = Payload(
            title: task.text,
            source: "Docket Pad",
            notebook: notebookTitle,
            sheetNumber: task.sheetNumber,
            pageID: task.pageID.uuidString,
            taskID: task.id.uuidString,
            writtenAt: task.created
        )
        try await post(payload)
    }

    static func sendTest() async throws {
        let payload = Payload(
            title: "Test from Docket Pad",
            source: "Docket Pad",
            notebook: "Test",
            sheetNumber: 0,
            pageID: "test",
            taskID: UUID().uuidString,
            writtenAt: Date()
        )
        try await post(payload)
    }

    private static func post(_ payload: Payload) async throws {
        let url = try configuredURL()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = Keychain.get(tokenKey), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(payload)

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw FlowError.rejected(0) }
        guard (200..<300).contains(http.statusCode) else { throw FlowError.rejected(http.statusCode) }
    }
}

/// Minimal Keychain wrapper for one app's secrets.
enum Keychain {
    private static let service = "uk.org.possabilities.docketpad"

    static func set(_ value: String, for key: String) {
        delete(key)
        guard !value.isEmpty, let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

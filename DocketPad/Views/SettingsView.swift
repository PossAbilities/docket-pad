import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore

    @AppStorage(FlowClient.urlKey) private var flowURL = ""
    @AppStorage("pencilOnly") private var pencilOnly = true
    @AppStorage("checkInEnabled") private var checkInEnabled = false
    @AppStorage("checkInHour") private var checkInHour = 8
    @AppStorage("checkInMinute") private var checkInMinute = 30
    @AppStorage(HandwritingStyle.storageKey) private var handwritingStyle = HandwritingStyle.casual.rawValue

    @State private var token = ""
    @State private var testState: TestState = .idle
    @State private var claudeKey = ""
    @State private var claudeKeySaved = ClaudePhotoReader.isConfigured

    private enum TestState: Equatable {
        case idle, sending, worked
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                if claudeKeySaved {
                    Label("Claude reads your handwriting", systemImage: "checkmark.circle")
                        .foregroundStyle(Brand.impression)
                    Button("Remove key", role: .destructive) {
                        Keychain.delete(ClaudePhotoReader.keychainKey)
                        claudeKeySaved = false
                    }
                } else {
                    SecureField("Claude API key (sk-ant-…)", text: $claudeKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save key") {
                        let clean = claudeKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        Keychain.set(clean, for: ClaudePhotoReader.keychainKey)
                        claudeKey = ""
                        claudeKeySaved = true
                    }
                    .disabled(claudeKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Reading handwriting")
            } footer: {
                Text("With a key, Claude reads photos of paper notes and the writing on your pages (Find tasks and Smart writing), which copes with messy handwriting far better. The image is sent to Anthropic's API: about 1p a page or photo, less for a single line, on your Claude Platform account. Without a key, everything is read on the iPad. The key is kept in the Keychain.")
            }

            Section {
                TextField("https://", text: $flowURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Token (optional)", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { Keychain.set(token, for: FlowClient.tokenKey) }
                Button("Save and send a test task") {
                    Keychain.set(token, for: FlowClient.tokenKey)
                    runTest()
                }
                .disabled(testState == .sending)
                switch testState {
                case .idle:
                    EmptyView()
                case .sending:
                    ProgressView()
                case .worked:
                    Label("Flow got the test task.", systemImage: "checkmark.circle")
                        .foregroundStyle(Brand.impression)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Brand.serial)
                }
            } header: {
                Text("Flow")
            } footer: {
                Text("Send to Flow posts each task as JSON to this address: an n8n webhook, or a Supabase function that adds it to Flow. The token is kept in the Keychain.")
            }

            Section {
                Toggle("Morning check-in", isOn: $checkInEnabled)
                    .onChange(of: checkInEnabled) { _, on in
                        if on {
                            Task {
                                let allowed = await CheckInScheduler.requestPermission()
                                if !allowed { checkInEnabled = false }
                                reschedule()
                            }
                        } else {
                            reschedule()
                        }
                    }
                if checkInEnabled {
                    DatePicker("Time", selection: checkInTime, displayedComponents: .hourAndMinute)
                }
            } footer: {
                Text("Weekdays only. Tells you how many tasks still need a decision.")
            }

            Section {
                Picker("Style", selection: $handwritingStyle) {
                    ForEach(HandwritingStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                Image(uiImage: HandwritingWriter.preview(HandwritingStyle(rawValue: handwritingStyle) ?? .casual))
                    .accessibilityHidden(true)
            } header: {
                Text("Handwriting")
            } footer: {
                Text("Used when Docket Pad writes on a page for you: text from a photo, and meeting minutes.")
            }

            Section {
                Toggle("Only Apple Pencil writes", isOn: $pencilOnly)
            } footer: {
                Text("Your hand can rest on the page, and fingers scroll. On iPhone, fingers always write.")
            }

            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            }
        }
        .navigationTitle("Settings")
        .onAppear { token = Keychain.get(FlowClient.tokenKey) ?? "" }
    }

    private var checkInTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: checkInHour, minute: checkInMinute, second: 0, of: Date()) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                checkInHour = parts.hour ?? 8
                checkInMinute = parts.minute ?? 30
                reschedule()
            }
        )
    }

    private func reschedule() {
        CheckInScheduler.schedule(
            openCount: library.needsDecisionCount,
            enabled: checkInEnabled,
            hour: checkInHour,
            minute: checkInMinute
        )
    }

    private func runTest() {
        testState = .sending
        Task {
            do {
                try await FlowClient.sendTest()
                testState = .worked
            } catch {
                testState = .failed(error.localizedDescription)
            }
        }
    }
}

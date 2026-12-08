import PhotosUI
import SwiftUI
import VisionKit

/// Photograph a paper note, check what was read, then write it onto the page in handwriting.
struct AddFromPhotoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HandwritingStyle.storageKey) private var styleRaw = HandwritingStyle.casual.rawValue

    /// Called with the lines to write and the lines to add as tasks.
    let onWrite: (_ lines: [String], _ tasks: [String], _ style: HandwritingStyle) -> Void

    private enum Phase { case choose, reading, review, failed(String) }

    @State private var phase: Phase = .choose
    @State private var showingScanner = false
    @State private var photoItem: PhotosPickerItem?
    @State private var text = ""
    @State private var addTasks = true

    private var isReviewing: Bool {
        if case .review = phase { return true }
        return false
    }

    private var style: HandwritingStyle { HandwritingStyle(rawValue: styleRaw) ?? .casual }

    private var lines: [String] {
        text.components(separatedBy: .newlines)
    }

    private var foundTasks: [String] {
        TaskDetector.detect(lines).filter(\.isTask).map(\.text)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .choose: chooser
                case .reading: ProgressView(ClaudePhotoReader.isConfigured ? "Claude is reading the note…" : "Reading the note…")
                case .review: review
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Couldn't read that photo", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try another photo") { phase = .choose }
                    }
                }
            }
            .navigationTitle("Add from photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if isReviewing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Write on page") {
                            onWrite(lines, addTasks ? foundTasks : [], style)
                            dismiss()
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .fullScreenCover(isPresented: $showingScanner) {
                DocumentScanner { images in
                    showingScanner = false
                    if !images.isEmpty { read(images) }
                }
                .ignoresSafeArea()
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        read([image])
                    } else {
                        phase = .failed("That photo couldn't be opened.")
                    }
                    photoItem = nil
                }
            }
        }
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Take a photo of a paper note and Docket Pad will write it onto this page in your handwriting style, as ink you can edit.")
                .foregroundStyle(Brand.secondary)
            if VNDocumentCameraViewController.isSupported {
                Button {
                    showingScanner = true
                } label: {
                    Label("Scan a page", systemImage: "doc.viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.navy)
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Choose a photo", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(Brand.navy)
            Text(ClaudePhotoReader.isConfigured
                 ? "The scanner straightens the page and evens out the light. Claude reads the writing; the photo is sent to Anthropic to do that."
                 : "The scanner straightens the page and evens out the light. For much better reading of handwriting, add your Claude API key in Settings.")
                .font(.footnote)
                .foregroundStyle(Brand.secondary)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: 560)
    }

    private var review: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 220)
                    .font(.body)
            } header: {
                Text("What was read")
            } footer: {
                Text("Fix any misread words before writing it on the page.")
            }

            Section("Handwriting") {
                Picker("Style", selection: $styleRaw) {
                    ForEach(HandwritingStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                Image(uiImage: HandwritingWriter.preview(style))
                    .accessibilityLabel("Preview of \(style.title) handwriting")
            }

            Section {
                Toggle(foundTasks.count == 1 ? "Add 1 task to Today" : "Add \(foundTasks.count) tasks to Today", isOn: $addTasks)
                    .disabled(foundTasks.isEmpty)
                ForEach(foundTasks, id: \.self) { task in
                    Label(task, systemImage: "square")
                        .foregroundStyle(Brand.ink)
                }
            } footer: {
                Text("Lines starting with a box, or with #flow or \"todo\", count as tasks.")
            }
        }
    }

    private func read(_ images: [UIImage]) {
        phase = .reading
        Task {
            do {
                let found = try await PhotoTextReader.readLines(from: images)
                if found.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    phase = .failed("No writing was found. Try again with the page filling the frame and good light.")
                } else {
                    text = found.joined(separator: "\n")
                    phase = .review
                }
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

/// Apple's document scanner: finds the page edges, straightens it and evens the light.
struct DocumentScanner: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void
        init(onFinish: @escaping ([UIImage]) -> Void) { self.onFinish = onFinish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onFinish([])
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onFinish([])
        }
    }
}

import AVFoundation
import SwiftUI

/// Record a meeting; get a summary and action points back.
struct MeetingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var recording = false
    @State private var permissionProblem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Meetings")
                    .font(Brand.heading(34, relativeTo: .largeTitle))
                    .foregroundStyle(Brand.navy)

                SheetCard {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Record a meeting")
                                .font(Brand.heading(22))
                                .foregroundStyle(Brand.navy)
                            Text("Docket Pad listens, writes it up, and pulls out the action points. It all happens on this iPad.")
                                .foregroundStyle(Brand.secondary)
                        }
                        Spacer(minLength: 8)
                        Button {
                            Task { await startRecording() }
                        } label: {
                            Image(systemName: "record.circle")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 64, height: 64)
                                .background(Brand.record, in: Circle())
                        }
                        .accessibilityLabel("Start recording")
                    }
                    .padding(20)
                }

                if !MeetingSummariser.appleIntelligenceAvailable {
                    Text("Apple Intelligence is off or not supported on this device, so summaries will be basic: the main sentences and anything that sounds like an action. Turn it on in Settings > Apple Intelligence & Siri for proper write-ups.")
                        .font(.footnote)
                        .foregroundStyle(Brand.secondary)
                }

                if !library.meetings.isEmpty {
                    Text("Recorded")
                        .font(Brand.heading(20))
                        .foregroundStyle(Brand.navy)
                        .padding(.top, 8)
                    ForEach(library.meetings) { meeting in
                        NavigationLink(value: meeting.id) {
                            MeetingRow(meeting: meeting)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Brand.desk)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: UUID.self) { id in
            MeetingDetailView(meetingID: id)
        }
        .fullScreenCover(isPresented: $recording) {
            RecordMeetingView()
        }
        .alert("Can't record yet", isPresented: Binding(
            get: { permissionProblem != nil },
            set: { if !$0 { permissionProblem = nil } }
        )) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(permissionProblem ?? "")
        }
    }

    private func startRecording() async {
        guard await MeetingRecorder.requestPermission() else {
            permissionProblem = "Docket Pad needs the microphone to record meetings."
            return
        }
        guard await MeetingTranscriber.requestPermission() else {
            permissionProblem = "Docket Pad needs speech recognition to write up meetings. It runs on this iPad."
            return
        }
        recording = true
    }
}

private struct MeetingRow: View {
    let meeting: Meeting

    var body: some View {
        SheetCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(meeting.title)
                        .font(.headline)
                        .foregroundStyle(Brand.ink)
                        .multilineTextAlignment(.leading)
                    Text("\(meeting.started.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) · \(MeetingFormat.duration(meeting.duration))")
                        .font(Brand.serialFont(12))
                        .foregroundStyle(Brand.secondary)
                }
                Spacer()
                MeetingStatusLabel(meeting: meeting)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MeetingStatusLabel: View {
    let meeting: Meeting

    var body: some View {
        switch meeting.status {
        case .transcribing:
            Label("Writing up", systemImage: "waveform").labelStyle(.titleAndIcon).font(.caption).foregroundStyle(Brand.secondary)
        case .summarising:
            Label("Summarising", systemImage: "text.badge.star").font(.caption).foregroundStyle(Brand.secondary)
        case .failed:
            Label("Needs a retry", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Brand.serial)
        case .ready:
            if meeting.pageID != nil {
                Label("Filed", systemImage: "checkmark").font(.caption).foregroundStyle(Brand.impression)
            } else {
                Text(meeting.actionPoints.count == 1 ? "1 action" : "\(meeting.actionPoints.count) actions")
                    .font(.caption)
                    .foregroundStyle(Brand.impression)
            }
        }
    }
}

enum MeetingFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

// MARK: Recording

struct RecordMeetingView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var recorder = MeetingRecorder()

    @State private var title = ""
    @State private var errorText: String?
    @State private var confirmDiscard = false

    var body: some View {
        VStack(spacing: 28) {
            TextField("Meeting name (optional)", text: $title)
                .font(Brand.heading(26))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.top, 40)

            Spacer()

            Text(MeetingFormat.duration(recorder.elapsed))
                .font(.system(size: 64, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .monospacedDigit()
                .accessibilityLabel("Recorded \(MeetingFormat.duration(recorder.elapsed))")

            LevelMeter(level: recorder.level, active: recorder.state == .recording, reduceMotion: reduceMotion)
                .frame(height: 56)
                .padding(.horizontal, 40)

            Text(recorder.state == .paused ? "Paused" : "Recording. You can lock the iPad; it keeps listening.")
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)

            Spacer()

            HStack(spacing: 28) {
                Button {
                    confirmDiscard = true
                } label: {
                    Image(systemName: "trash")
                        .font(.title2)
                        .frame(width: 60, height: 60)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .accessibilityLabel("Discard recording")

                Button {
                    finish()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 30))
                        .frame(width: 84, height: 84)
                        .background(Brand.record, in: Circle())
                }
                .accessibilityLabel("Stop and write up")

                Button {
                    recorder.state == .paused ? recorder.resume() : recorder.pause()
                } label: {
                    Image(systemName: recorder.state == .paused ? "play.fill" : "pause.fill")
                        .font(.title2)
                        .frame(width: 60, height: 60)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .accessibilityLabel(recorder.state == .paused ? "Resume" : "Pause")
            }
            .foregroundStyle(.white)
            .padding(.bottom, 48)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.navy.ignoresSafeArea())
        .task { start() }
        .confirmationDialog("Discard this recording?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) {
                recorder.discard()
                dismiss()
            }
        }
        .alert("Recording problem", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil; dismiss() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func start() {
        guard recorder.state == .idle else { return }
        do {
            try recorder.start(in: library.meetingsURL)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func finish() {
        let started = recorder.startedAt ?? Date()
        guard let result = recorder.stop() else { dismiss(); return }
        if result.duration < 2 {
            try? FileManager.default.removeItem(at: result.url)
        } else {
            library.addMeeting(audio: result.url, started: started, duration: result.duration, title: title)
        }
        dismiss()
    }
}

private struct LevelMeter: View {
    let level: Float
    let active: Bool
    let reduceMotion: Bool

    var body: some View {
        GeometryReader { proxy in
            let bars = 24
            HStack(alignment: .center, spacing: 4) {
                ForEach(0..<bars, id: \.self) { i in
                    // Bars near the middle respond most.
                    let weight = 1 - abs(Double(i) - Double(bars - 1) / 2) / (Double(bars) / 2)
                    let height = active ? max(4, proxy.size.height * CGFloat(Double(level) * (0.35 + 0.65 * weight))) : 4
                    Capsule()
                        .fill(Color.white.opacity(active ? 0.9 : 0.35))
                        .frame(height: height)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: level)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Detail

struct MeetingDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    let meetingID: UUID

    @StateObject private var player = MeetingPlayer()
    @State private var selected: Set<String> = []
    @State private var showingFile = false
    @State private var showingTranscript = false
    @State private var confirmDelete = false

    var body: some View {
        if let meeting = library.meeting(meetingID) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(meeting.title)
                            .font(Brand.heading(30, relativeTo: .largeTitle))
                            .foregroundStyle(Brand.navy)
                        Text("\(meeting.started.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())) · \(MeetingFormat.duration(meeting.duration))")
                            .font(Brand.serialFont(13))
                            .foregroundStyle(Brand.secondary)
                    }

                    playerRow(meeting)

                    switch meeting.status {
                    case .transcribing, .summarising:
                        SheetCard {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text(meeting.status == .transcribing
                                     ? "Writing up the recording. A long meeting can take a few minutes; you can leave this screen."
                                     : "Writing the summary and action points…")
                                    .foregroundStyle(Brand.secondary)
                            }
                            .padding(20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    case .failed:
                        SheetCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(meeting.failure ?? "Something went wrong writing this up.")
                                    .foregroundStyle(Brand.serial)
                                Button("Try again") { library.process(meeting.id) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Brand.navy)
                            }
                            .padding(20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    case .ready:
                        summaryCard(meeting)
                        actionsCard(meeting)
                    }

                    if !meeting.transcript.isEmpty {
                        DisclosureGroup("Transcript", isExpanded: $showingTranscript) {
                            Text(meeting.transcript)
                                .textSelection(.enabled)
                                .foregroundStyle(Brand.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 8)
                        }
                        .tint(Brand.navy)
                        .padding(16)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Brand.desk)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if meeting.status == .ready {
                            Button("Write up again", systemImage: "arrow.clockwise") {
                                library.updateMeeting(meeting.id) { $0.notebookID = nil; $0.pageID = nil }
                                library.process(meeting.id)
                            }
                        }
                        Button("Delete meeting", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
            .onAppear {
                selected = Set(meeting.actionPoints)
                player.load(library.audioURL(for: meeting))
            }
            .onChange(of: meeting.actionPoints) { _, actions in selected = Set(actions) }
            .onDisappear { player.stop() }
            .sheet(isPresented: $showingFile) {
                FileMeetingSheet(meetingID: meeting.id, actions: meeting.actionPoints.filter { selected.contains($0) })
            }
            .confirmationDialog("Delete this meeting and its recording?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    player.stop()
                    library.deleteMeeting(meeting.id)
                    dismiss()
                }
            } message: {
                Text("Pages and tasks already filed from it stay.")
            }
        } else {
            ContentUnavailableView("Meeting not found", systemImage: "waveform.slash")
        }
    }

    private func playerRow(_ meeting: Meeting) -> some View {
        HStack(spacing: 12) {
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
                    .background(Brand.navy, in: Circle())
                    .foregroundStyle(.white)
            }
            .accessibilityLabel(player.isPlaying ? "Pause recording" : "Play recording")
            Text(player.isPlaying ? "Playing" : "Play the recording")
                .foregroundStyle(Brand.secondary)
        }
    }

    private func summaryCard(_ meeting: Meeting) -> some View {
        SheetCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Summary")
                    .font(Brand.heading(20))
                    .foregroundStyle(Brand.navy)
                Text(meeting.summary.isEmpty ? "Nothing to summarise." : meeting.summary)
                    .foregroundStyle(Brand.ink)
                    .textSelection(.enabled)
                if !meeting.usedAppleIntelligence {
                    Text("Basic summary: Apple Intelligence wasn't available.")
                        .font(.footnote)
                        .foregroundStyle(Brand.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func actionsCard(_ meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Perforation()
            VStack(alignment: .leading, spacing: 10) {
                Text("Action points")
                    .font(Brand.heading(20))
                    .foregroundStyle(Brand.impression)
                if meeting.actionPoints.isEmpty {
                    Text("No actions were heard.")
                        .foregroundStyle(Brand.impression.opacity(0.8))
                } else {
                    ForEach(meeting.actionPoints, id: \.self) { action in
                        Button {
                            if selected.contains(action) { selected.remove(action) } else { selected.insert(action) }
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: selected.contains(action) ? "checkmark.square.fill" : "square")
                                Text(action).multilineTextAlignment(.leading)
                            }
                            .foregroundStyle(Brand.impression)
                            .frame(minHeight: 36, alignment: .leading)
                        }
                        .accessibilityAddTraits(selected.contains(action) ? .isSelected : [])
                    }
                }
                if let pageID = meeting.pageID, let notebookID = meeting.notebookID,
                   let book = library.notebook(notebookID),
                   let number = library.pageNumber(of: pageID, in: notebookID) {
                    Label("Filed in \(book.title), page \(number)", systemImage: "checkmark")
                        .font(.subheadline)
                        .foregroundStyle(Brand.impression)
                        .padding(.top, 4)
                }
                Button {
                    showingFile = true
                } label: {
                    Text(meeting.pageID == nil ? "File in a book" : "File again")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.navy)
                .padding(.top, 6)
                Text("Makes a meeting minutes page with the summary written at the top and the ticked actions in the carbon strip. Ticked actions also go to Today.")
                    .font(.footnote)
                    .foregroundStyle(Brand.impression.opacity(0.8))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.carbon)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Choose the book a meeting's minutes page goes in.
struct FileMeetingSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lastCanvasWidth") private var canvasWidth: Double = 834
    @AppStorage("lastMeetingBook") private var lastBook = ""

    let meetingID: UUID
    let actions: [String]

    @State private var chosen: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(library.notebooks) { book in
                        Button {
                            chosen = book.id
                        } label: {
                            HStack {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color(hex: book.cover.hex))
                                    .frame(width: 22, height: 30)
                                VStack(alignment: .leading) {
                                    Text(book.title).foregroundStyle(Brand.ink)
                                    Text(book.shelf).font(.caption).foregroundStyle(Brand.secondary)
                                }
                                Spacer()
                                if chosen == book.id {
                                    Image(systemName: "checkmark").foregroundStyle(Brand.navy)
                                }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                } header: {
                    Text("Which book?")
                } footer: {
                    Text(actions.count == 1 ? "1 action will go to Today." : "\(actions.count) actions will go to Today.")
                }
            }
            .navigationTitle("File meeting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("File") {
                        guard let chosen else { return }
                        lastBook = chosen.uuidString
                        library.fileMeeting(meetingID, in: chosen, actions: actions, pageWidth: CGFloat(canvasWidth))
                        dismiss()
                    }
                    .disabled(chosen == nil)
                }
            }
            .onAppear {
                if chosen == nil {
                    chosen = UUID(uuidString: lastBook).flatMap { id in library.notebook(id)?.id } ?? library.notebooks.first?.id
                }
            }
        }
    }
}

/// Plays a meeting back.
@MainActor
final class MeetingPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    private var player: AVAudioPlayer?

    func load(_ url: URL) {
        guard player == nil else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = self
    }

    func toggle() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            isPlaying = true
        }
    }

    func stop() {
        player?.stop()
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.isPlaying = false }
    }
}

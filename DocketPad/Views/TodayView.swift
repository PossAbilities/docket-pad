import SwiftUI

/// The morning check-in: every task you wrote down that still needs a decision.
struct TodayView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var sending: Set<UUID> = []
    @State private var errorText: String?

    private var items: [NoteTask] { library.todayItems }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(Brand.heading(34, relativeTo: .largeTitle))
                        .foregroundStyle(Brand.navy)
                    Text(summary)
                        .font(.body)
                        .foregroundStyle(Brand.secondary)
                }
                .padding(.bottom, 8)

                if items.isEmpty {
                    emptyState
                } else {
                    ForEach(items) { task in
                        TaskSheetRow(
                            task: task,
                            source: library.sourceLine(for: task),
                            isSending: sending.contains(task.id),
                            reduceMotion: reduceMotion,
                            onDone: { update(task, to: .done) },
                            onLater: { update(task, to: .later) },
                            onSend: { send(task) },
                            onUndo: { update(task, to: .open) }
                        )
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Brand.desk)
        .toolbar(.hidden, for: .navigationBar)
        .alert("Couldn't send to Flow", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var summary: String {
        let count = library.needsDecisionCount
        switch count {
        case 0: return "Everything you wrote down is dealt with."
        case 1: return "One thing you wrote down still needs a decision."
        default: return "\(count) things you wrote down still need a decision."
        }
    }

    private var emptyState: some View {
        SheetCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nothing waiting")
                    .font(Brand.heading(22))
                    .foregroundStyle(Brand.navy)
                Text("Write a task on any page with a box in front of it, then tap Find tasks at the top of the page.")
                    .foregroundStyle(Brand.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // Strong ease-out, as in the brand's tear-off motion.
    private var tearAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.52)
    }

    private func update(_ task: NoteTask, to status: TaskStatus) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.24)) {
            library.setStatus(status, for: task.id)
        }
    }

    private func send(_ task: NoteTask) {
        let title = library.notebook(task.notebookID)?.title ?? "Notebook"
        sending.insert(task.id)
        Task {
            defer { sending.remove(task.id) }
            do {
                try await FlowClient.send(task, notebookTitle: title)
                withAnimation(tearAnimation) {
                    library.setStatus(.sent, for: task.id)
                }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

struct TaskSheetRow: View {
    let task: NoteTask
    let source: String
    let isSending: Bool
    let reduceMotion: Bool
    let onDone: () -> Void
    let onLater: () -> Void
    let onSend: () -> Void
    let onUndo: () -> Void

    var body: some View {
        SheetCard {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(source)
                            .font(.footnote)
                            .foregroundStyle(Brand.secondary)
                        Spacer()
                        Text(Brand.sheetLabel(task.sheetNumber))
                            .font(Brand.serialFont(12))
                            .foregroundStyle(Brand.serial)
                    }
                    Text(task.text)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    if task.status != .sent {
                        HStack(spacing: 8) {
                            Button("Done", action: onDone)
                                .buttonStyle(OutlineButtonStyle())
                            Button("Tomorrow", action: onLater)
                                .buttonStyle(OutlineButtonStyle())
                            Spacer(minLength: 0)
                            Button(action: onSend) {
                                if isSending {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Send to Flow")
                                }
                            }
                            .buttonStyle(FilledButtonStyle())
                            .disabled(isSending)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)

                if task.status == .sent {
                    VStack(spacing: 0) {
                        Perforation()
                        HStack {
                            Text("Copy in Flow")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Button("Undo", action: onUndo)
                                .font(.subheadline)
                                .underline()
                                .frame(minHeight: 44)
                        }
                        .foregroundStyle(Brand.impression)
                        .padding(.horizontal, 18)
                        .background(Brand.carbon)
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .clipped()
        }
        .accessibilityElement(children: .contain)
    }
}

struct OutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .overlay(Capsule().stroke(Color(hex: 0xB9BBC4), lineWidth: 1))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.16), value: configuration.isPressed)
    }
}

struct FilledButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Brand.navy, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.16), value: configuration.isPressed)
    }
}

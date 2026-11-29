import SwiftUI
import UIKit

struct ConversationView: View {
    @StateObject private var engine = ConversationEngine()
    @AppStorage(Prefs.autoSwitchKey) private var autoSwitch = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                speakerBar
                    .padding(.horizontal)
                    .padding(.top, 8)
                transcript
                bottomBar
            }
            .navigationTitle("Conversation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Swap speakers", systemImage: "arrow.left.arrow.right") { engine.swapSpeakers() }
                        Button("Clear conversation", systemImage: "trash", role: .destructive) { engine.clear() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
            .alert("TalkBridge", isPresented: Binding(get: { engine.message != nil }, set: { if !$0 { engine.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(engine.message ?? "")
            }
            .onDisappear { engine.stop() }
        }
    }

    // MARK: Speakers

    private var speakerBar: some View {
        HStack(spacing: 10) {
            speakerCard(0)
            Image(systemName: "arrow.left.arrow.right")
                .foregroundStyle(.secondary)
            speakerCard(1)
        }
    }

    private func speakerCard(_ index: Int) -> some View {
        let lang = engine.speakers[index]
        return Menu {
            Button {
                engine.setSpeaker(index, to: nil)
            } label: {
                Label("Detect automatically", systemImage: "waveform.badge.magnifyingglass")
            }
            Divider()
            ForEach(AppLanguage.allCases) { option in
                Button("\(option.flag) \(option.name)") { engine.setSpeaker(index, to: option) }
            }
        } label: {
            VStack(spacing: 4) {
                Text("Speaker \(index + 1)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(index == 0 ? Color.accentColor : Color.orange)
                if let lang {
                    Text("\(lang.flag) \(lang.shortName)")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text(index == 0 ? "First voice" : "Second voice")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                Text(engine.pinned[index] ? "Set by you" : (lang == nil ? "Detects automatically" : "Detected"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                if !autoSwitch && engine.activeSpeaker == index {
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(index == 0 ? Color.accentColor : Color.orange, lineWidth: 3)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Speaker \(index + 1): \(lang?.name ?? "detect automatically")")
    }

    // MARK: Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if engine.lines.isEmpty && engine.liveText.isEmpty {
                        emptyState
                    }
                    ForEach(engine.lines) { line in
                        LineBubble(line: line).id(line.id)
                    }
                    if !engine.liveText.isEmpty {
                        Text(engine.liveText)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .italic()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                            .id("live")
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 12)
            }
            .onChange(of: engine.lines) { _, lines in
                if let last = lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            .onChange(of: engine.liveText) { _, text in
                if !text.isEmpty { proxy.scrollTo("live", anchor: .bottom) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.2.wave.2")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text("Put the phone between you and tap Listen.")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(autoSwitch
                 ? "The first voice sets Speaker 1's language and the next language heard sets Speaker 2. After that, each person's words are translated and read aloud in the other's language as soon as they stop talking."
                 : "Speaker 1 talks first. When it's the other person's turn, tap the big switch button. Each person's words are translated and read aloud in the other's language; languages are detected automatically, or tap a speaker to choose.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text("Tip: take turns, and pause briefly when you finish a sentence.")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 40)
        .padding(.horizontal, 24)
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                LevelMeter(level: engine.level, active: engine.phase == .hearing)
                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)

            if !autoSwitch && engine.isRunning {
                switchButton
            }

            Button {
                if engine.isRunning {
                    engine.stop()
                } else {
                    Task { await engine.start() }
                }
            } label: {
                Label(engine.isRunning ? "Stop" : "Listen to conversation",
                      systemImage: engine.isRunning ? "stop.fill" : "mic.fill")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(engine.isRunning ? .red : .accentColor)
        }
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.bar)
    }

    /// Big round button: it's the other person's turn now.
    private var switchButton: some View {
        let next = 1 - engine.activeSpeaker
        let color = next == 0 ? Color.accentColor : Color.orange
        return Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            engine.switchSpeaker()
        } label: {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 112, height: 112)
                .background(color, in: Circle())
                .shadow(color: color.opacity(0.35), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Switch to Speaker \(next + 1)")
        .padding(.vertical, 4)
    }

    private var statusText: String {
        let turn = engine.speakers[engine.activeSpeaker].map { " (\($0.shortName))" } ?? ""
        switch engine.phase {
        case .idle: return "Not listening"
        case .listening where !autoSwitch: return "Speaker \(engine.activeSpeaker + 1)\(turn), go ahead…"
        case .hearing where !autoSwitch: return "Hearing Speaker \(engine.activeSpeaker + 1)…"
        case .listening: return engine.speakers[1] == nil && engine.speakers[0] != nil ? "Listening for the second voice…" : "Listening…"
        case .hearing: return "Hearing someone…"
        case .working: return "Translating…"
        case .speaking: return "Reading the translation aloud…"
        }
    }
}

private struct LineBubble: View {
    let line: ConversationLine

    var body: some View {
        let isFirst = line.speaker == 0
        HStack {
            if !isFirst { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Speaker \(line.speaker + 1) · \(line.language.flag) \(line.language.shortName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isFirst ? Color.accentColor : Color.orange)
                if let translation = line.translation {
                    Text(translation)
                        .font(.title3.weight(.semibold))
                        .textSelection(.enabled)
                    Text(line.original)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Text(line.original)
                        .font(.title3)
                        .textSelection(.enabled)
                }
                if let note = line.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(12)
            .background(
                (isFirst ? Color.accentColor : Color.orange).opacity(0.12),
                in: RoundedRectangle(cornerRadius: 16)
            )
            if isFirst { Spacer(minLength: 40) }
        }
    }
}

private struct LevelMeter: View {
    let level: Float
    let active: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(Float(i) / 5 < level ? (active ? Color.green : Color.accentColor) : Color.secondary.opacity(0.25))
                    .frame(width: 4, height: CGFloat(6 + i * 3))
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }
}

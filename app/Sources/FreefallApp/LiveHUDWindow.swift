import AppKit
import Combine
import FreefallClient
import FreefallCore
import SwiftUI

final class LiveHUDController {
    private let state: AppState
    private var panel: NSPanel?
    private var observer: AnyCancellable?

    init(state: AppState) {
        self.state = state
        observer = state.$showLiveHUD
            .combineLatest(state.$handsFreeActive, state.$listening, state.$live)
            .combineLatest(state.$tasks, state.$hudGraceTaskRun, state.$onboarded)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.sync() }
            }
    }

    func sync() {
        if state.shouldShowLiveHUD {
            show()
        } else {
            hide()
        }
    }

    private func show() {
        let p = panel ?? makePanel()
        positionTopCenter(p)
        if !p.isVisible {
            p.orderFrontRegardless()
        }
    }

    private func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 112),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.contentView = NSHostingView(rootView: LiveHUDView(state: state))
        panel = p
        return p
    }

    private func positionTopCenter(_ p: NSPanel) {
        guard !p.isVisible else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.visibleFrame else { return }
        let size = p.frame.size
        let x = frame.midX - size.width / 2
        let y = frame.maxY - size.height - 14
        p.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }
}

struct LiveHUDView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                statusBadge
                Text(modeLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(P.ink2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(P.hairline.opacity(0.6)))
                Spacer(minLength: 4)
                Button {
                    if state.handsFreeEnabled {
                        state.toggleHandsFree()
                    } else {
                        state.listening ? state.stopListening() : state.startListening()
                    }
                } label: {
                    Image(systemName: (state.handsFreeActive || state.listening) ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle((state.handsFreeActive || state.listening) ? .white : P.ink2)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill((state.handsFreeActive || state.listening) ? P.canopy : P.hairline))
                }
                .buttonStyle(.plain)
                .help("Toggle voice (\(state.companion.talk.display))")

                if state.current != nil || state.handsFreeActive || state.listening || state.live {
                    Button { state.stop() } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(P.cutaway))
                    }
                    .buttonStyle(.plain)
                    .help("Stop (Esc twice)")
                }
            }

            if let task = state.hudTask {
                Text(task.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                let recentSteps = Array(task.steps.suffix(3))
                if !recentSteps.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(recentSteps) { step in
                            HStack(spacing: 6) {
                                Image(systemName: stepIcon(step.status))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(stepColor(step.status))
                                Text(step.text)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(P.ink2)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    }
                } else if task.state == "done", let note = task.notes.last, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(P.ink2)
                        .lineLimit(2)
                }
            } else if state.handsFreeActive {
                Text("Listening for your voice. Speak naturally and pause to send.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(P.ink2)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(width: 390, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
    }

    private var borderColor: Color {
        if state.current != nil { return P.canopy.opacity(0.65) }
        if state.handsFreeActive || state.listening { return P.canopy.opacity(0.45) }
        return P.hairline
    }

    private var modeLabel: String {
        switch state.effectiveMode {
        case .drive: return "Drive"
        case .background: return "Background"
        case .guide: return "Guide"
        case .dryRun: return "Dry-run"
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 6) {
            if state.current != nil && (state.label == .thinking || state.label == .working) {
                ProgressView()
                    .controlSize(.mini)
                Text(state.label == .working ? "Cooking" : "Thinking")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(P.ink)
            } else if state.handsFreeActive || state.listening || state.live {
                AudioBars(level: state.liveMicLevel)
                Text(state.handsFreeActive ? "Hands-free" : "Listening")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(P.canopy)
            } else {
                Circle()
                    .fill(P.landed)
                    .frame(width: 8, height: 8)
                Text("Done")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(P.ink)
            }
        }
    }

    private func stepIcon(_ s: Step.Status) -> String {
        switch s {
        case .done: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .active, .waiting, .todo: return "circle.dotted"
        }
    }

    private func stepColor(_ s: Step.Status) -> Color {
        switch s {
        case .done: return P.landed
        case .failed: return P.cutaway
        case .active, .waiting, .todo: return P.canopy
        }
    }
}

private struct AudioBars: View {
    let level: Double
    private let weights: [Double] = [0.45, 0.8, 1.0, 0.75, 0.4]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<weights.count, id: \.self) { i in
                let h = max(3, min(13, 3 + level * 12 * weights[i]))
                Capsule()
                    .fill(P.canopy)
                    .frame(width: 2.5, height: h)
            }
        }
        .frame(height: 13)
    }
}

import SwiftUI
import AppKit

struct RebootOverlayView: View {
    @ObservedObject var voiceManager: VoiceCommandManager

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.yellow)

                Text("FORCE RESTART INITIATED")
                    .font(.headline.bold())
                    .foregroundColor(.white)
            }

            Text("\(voiceManager.rebootCountdown)")
                .font(.system(size: 64, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .contentTransition(.numericText())

            Text("Immediate reboot in progress. Say \"Abort\" or \"Cancel\" to stop.")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white.opacity(0.95))
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(width: 420)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color(red: 0.72, green: 0.10, blue: 0.12).opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.white.opacity(0.35), lineWidth: 2)
        )
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
    }
}

final class RebootOverlayController {
    private var panel: NSPanel?

    func show(voiceManager: VoiceCommandManager) {
        if panel != nil { return }

        let hosting = NSHostingController(rootView: RebootOverlayView(voiceManager: voiceManager))
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.contentViewController = hosting
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.center()
        newPanel.orderFrontRegardless()

        self.panel = newPanel
    }

    func hide() {
        panel?.close()
        panel = nil
    }
}

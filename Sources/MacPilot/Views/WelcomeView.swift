import SwiftUI

class WelcomeAnimator: ObservableObject {
    @Published var pulse = false
}

struct WelcomeView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var animator = WelcomeAnimator()

    var body: some View {
        ZStack {
            // Subtle animated dark charcoal, blue, and cyan background
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.09, blue: 0.11),
                    animator.pulse
                        ? Color(red: 0.05, green: 0.18, blue: 0.30)
                        : Color(red: 0.06, green: 0.12, blue: 0.22),
                    Color(red: 0.08, green: 0.09, blue: 0.11)
                ],
                startPoint: animator.pulse ? .topLeading : .bottomLeading,
                endPoint: animator.pulse ? .bottomTrailing : .topTrailing
            )
            .ignoresSafeArea()
            .onAppear {
                withAnimation(.easeInOut(duration: 5).repeatForever(autoreverses: true)) {
                    animator.pulse.toggle()
                }
            }

            VStack(spacing: 24) {
                Spacer()

                // MacPilot Logo
                ZStack {
                    Circle()
                        .fill(Color.cyan.opacity(0.15))
                        .frame(width: 110, height: 110)
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.blue, .cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }

                // Title & Tagline
                VStack(spacing: 8) {
                    Text("MacPilot")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundColor(.white)

                    Text("Your Mac. Your Voice. Your Control.")
                        .font(.title3)
                        .foregroundColor(.white.opacity(0.8))
                }

                // Get Started Button
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        appState.currentScreen = .auth
                    }
                } label: {
                    Text("Get Started")
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding(.horizontal, 36)
                        .padding(.vertical, 12)
                        .background(Color.blue)
                        .clipShape(Capsule())
                        .shadow(color: .blue.opacity(0.4), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 8)

                Spacer()

                // Privacy Statement
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundColor(.cyan)
                    Text("Microphone access is used strictly to process your spoken commands on your Mac.")
                }
                .font(.caption)
                .foregroundColor(.white.opacity(0.6))
                .padding(.bottom, 20)
            }
            .padding(.horizontal, 40)
        }
    }
}

import SwiftUI

class AuthFormState: ObservableObject {
    @Published var nameInput: String = ""
    @Published var isSigningIn: Bool = false
}

struct AuthView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var form = AuthFormState()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.09, blue: 0.11),
                    Color(red: 0.06, green: 0.13, blue: 0.24),
                    Color(red: 0.08, green: 0.09, blue: 0.11)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                HStack {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appState.currentScreen = .welcome
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("Back")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
                .padding(.top, 16)

                Spacer()

                VStack(spacing: 20) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 48))
                        .foregroundStyle(.cyan)

                    VStack(spacing: 6) {
                        Text("Personalize Your Assistant")
                            .font(.title2.bold())
                            .foregroundColor(.white)

                        Text("Sign in to sync your profile, or continue locally in Guest Mode.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("What should MacPilot call you?")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white.opacity(0.8))

                        TextField("Enter your name (optional)", text: $form.nameInput)
                            .textFieldStyle(.plain)
                            .padding(12)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
                            )
                            .foregroundColor(.white)
                    }

                    Button {
                        let trimmed = form.nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        appState.preferredUserName = trimmed.isEmpty ? "Pilot" : trimmed
                        appState.isGuestMode = false
                        withAnimation(.easeInOut(duration: 0.25)) {
                            appState.currentScreen = .onboarding
                        }
                    } label: {
                        HStack {
                            Image(systemName: "apple.logo")
                            Text("Continue with Profile")
                        }
                        .font(.headline)
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white)
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)

                    Button {
                        let trimmed = form.nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        appState.preferredUserName = trimmed.isEmpty ? "Guest" : trimmed
                        appState.isGuestMode = true
                        withAnimation(.easeInOut(duration: 0.25)) {
                            appState.currentScreen = .onboarding
                        }
                    } label: {
                        Text("Continue as Guest")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.cyan)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.cyan.opacity(0.12))
                            .cornerRadius(10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.cyan.opacity(0.3), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(28)
                .frame(maxWidth: 420)
                .background(Color.white.opacity(0.06))
                .cornerRadius(20)
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )

                Spacer()
            }
            .padding(.horizontal, 32)
        }
        .onAppear {
            form.nameInput = appState.preferredUserName
        }
    }
}

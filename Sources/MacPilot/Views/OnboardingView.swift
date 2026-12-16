import SwiftUI
import AVFoundation
import Speech
import AppKit

class PermissionManager: ObservableObject {
    @Published var micGranted = false
    @Published var speechGranted = false
    @Published var accessibilityGranted = false
    @Published var silentRestartGranted = UserDefaults.standard.bool(forKey: "MacPilot.SilentRestartAuthorized")

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speechGranted = SFSpeechRecognizer.authorizationStatus() == .authorized
        accessibilityGranted = AXIsProcessTrusted()
        silentRestartGranted = Self.checkSystemRestartPolicy()
        UserDefaults.standard.set(silentRestartGranted, forKey: "MacPilot.SilentRestartAuthorized")
    }

    static func checkSystemRestartPolicy() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["authorizationdb", "read", "system.restart"]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
            let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let combined = outStr + errStr
            if combined.contains("<string>allow</string>") {
                return true
            }
        } catch {}
        return UserDefaults.standard.bool(forKey: "MacPilot.SilentRestartAuthorized")
    }

    func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                self.micGranted = granted
            }
        }
    }

    func requestSpeech() {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                self.speechGranted = (status == .authorized)
            }
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.refreshStatus()
        }
    }

    func requestSilentRestart() {
        DispatchQueue.global(qos: .userInitiated).async {
            let appleScript = "do shell script \"/usr/bin/security authorizationdb write system.restart allow\" with administrator privileges"
            var error: NSDictionary?
            let success = NSAppleScript(source: appleScript)?.executeAndReturnError(&error) != nil
            DispatchQueue.main.async {
                self.silentRestartGranted = success
                UserDefaults.standard.set(success, forKey: "MacPilot.SilentRestartAuthorized")
            }
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var permissions = PermissionManager()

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

            VStack(spacing: 20) {
                // Top Header
                VStack(spacing: 6) {
                    Text("Welcome, \(appState.preferredUserName)!")
                        .font(.title.bold())
                        .foregroundColor(.white)

                    Text("Grant macOS permissions so MacPilot can hear and assist you.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.7))
                }
                .padding(.top, 20)

                // Permission Cards
                VStack(spacing: 12) {
                    PermissionRow(
                        icon: "mic.fill",
                        title: "Microphone Access",
                        subtitle: "Required to hear your voice commands",
                        isGranted: permissions.micGranted,
                        action: { permissions.requestMicrophone() }
                    )

                    PermissionRow(
                        icon: "waveform",
                        title: "Speech Recognition",
                        subtitle: "Converts speech into actions locally on your Mac",
                        isGranted: permissions.speechGranted,
                        action: { permissions.requestSpeech() }
                    )

                    PermissionRow(
                        icon: "hand.raised.fill",
                        title: "Accessibility Control",
                        subtitle: "Allows controlling apps, volume, and system actions",
                        isGranted: permissions.accessibilityGranted,
                        action: { permissions.requestAccessibility() }
                    )

                    PermissionRow(
                        icon: "bolt.shield.fill",
                        title: "Instant Force Restart",
                        subtitle: "One-time approval so restarts never show password popups",
                        isGranted: permissions.silentRestartGranted,
                        action: { permissions.requestSilentRestart() }
                    )
                }
                .frame(maxWidth: 480)

                // Refresh & Continue Buttons
                HStack(spacing: 14) {
                    Button {
                        permissions.refreshStatus()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                            Text("Refresh Status")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)

                    Button {
                        appState.hasCompletedOnboarding = true
                        withAnimation(.easeInOut(duration: 0.25)) {
                            appState.currentScreen = .dashboard
                        }
                    } label: {
                        Text("Continue to Dashboard")
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 11)
                            .background(Color.blue)
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 6)

                Spacer()
            }
            .padding(.horizontal, 32)
        }
        .onAppear {
            permissions.refreshStatus()
        }
    }
}

struct PermissionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let isGranted: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(.cyan)
                .frame(width: 36, height: 36)
                .background(Color.cyan.opacity(0.15))
                .cornerRadius(8)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.65))
            }

            Spacer()

            if isGranted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.green)
            } else {
                Button("Grant", action: action)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.blue)
                    .cornerRadius(8)
                    .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06))
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}

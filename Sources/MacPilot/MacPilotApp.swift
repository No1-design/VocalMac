import SwiftUI
import AppKit

@main
struct MacPilotApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var voiceManager = VoiceCommandManager()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                switch appState.currentScreen {
                case .welcome:
                    WelcomeView(appState: appState)
                case .auth:
                    AuthView(appState: appState)
                case .onboarding:
                    OnboardingView(appState: appState)
                case .dashboard:
                    Color.clear
                        .frame(width: 1, height: 1)
                        .onAppear {
                            enterBackgroundMode()
                        }
                }
            }
            .frame(minWidth: 760, minHeight: 540)
        }
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra(
            "MacPilot",
            systemImage: voiceManager.isRebootPending
                ? "exclamationmark.triangle.fill"
                : (voiceManager.isListening ? "waveform.circle.fill" : "waveform.circle")
        ) {
            MenuBarChatView(appState: appState, voiceManager: voiceManager, openWindow: openWindow)
        }
        .menuBarExtraStyle(.window)
    }

    private func enterBackgroundMode() {
        for window in NSApp.windows where window.canBecomeMain {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
        voiceManager.userName = appState.preferredUserName.isEmpty ? "Pilot" : appState.preferredUserName
        voiceManager.startListening()
    }
}

final class MenuBarUIState: ObservableObject {
    @Published var showAISettings = false
    @Published var showMemoryDrawer = false
    @Published var showStudioBar = true
}

struct MenuBarChatView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var voiceManager: VoiceCommandManager
    let openWindow: OpenWindowAction
    @ObservedObject private var uiState = MenuBarUIState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top Status & Controls Row
            HStack(spacing: 6) {
                Image(systemName: voiceManager.isListening ? "mic.fill" : "mic.slash.fill")
                    .foregroundColor(voiceManager.isListening ? .green : .secondary)
                Text("MacPilot")
                    .font(.headline)

                Spacer()

                Button {
                    uiState.showMemoryDrawer.toggle()
                    if uiState.showMemoryDrawer { uiState.showAISettings = false }
                } label: {
                    Text("\(voiceManager.memoryStore.memories.count) saved")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(uiState.showMemoryDrawer ? Color.blue : Color.blue.opacity(0.15))
                        .foregroundColor(uiState.showMemoryDrawer ? .white : .primary)
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button {
                    uiState.showStudioBar.toggle()
                } label: {
                    Image(systemName: "books.vertical.fill")
                        .font(.caption)
                        .foregroundColor(uiState.showStudioBar ? .purple : .secondary)
                }
                .buttonStyle(.plain)
                .help("Toggle Notebook Studio & Drive Sources")

                Button {
                    uiState.showAISettings.toggle()
                    if uiState.showAISettings {
                        uiState.showMemoryDrawer = false
                        voiceManager.aiBrain.refreshOllamaModels()
                    }
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.caption)
                        .foregroundColor(uiState.showAISettings ? .blue : .secondary)
                }
                .buttonStyle(.plain)

                Toggle("Speak Back", isOn: $voiceManager.speakRepliesEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                Image(systemName: voiceManager.speakRepliesEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.caption)
                    .foregroundColor(voiceManager.speakRepliesEnabled ? .blue : .secondary)
            }

            // Multi-Chat Thread Bar
            HStack(spacing: 6) {
                Menu {
                    ForEach(voiceManager.chatStore.threads) { thread in
                        Button {
                            voiceManager.chatStore.activeThreadID = thread.id
                            voiceManager.objectWillChange.send()
                        } label: {
                            HStack {
                                Text(thread.title)
                                if thread.id == voiceManager.chatStore.activeThreadID {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.caption2)
                        Text(voiceManager.chatStore.activeThread.title)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.07))
                    .cornerRadius(6)
                }
                .menuStyle(.borderlessButton)

                Button {
                    voiceManager.chatStore.createNewThread()
                    voiceManager.objectWillChange.send()
                } label: {
                    Image(systemName: "plus.bubble")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help("New Chat Thread")

                if voiceManager.chatStore.threads.count > 1 {
                    Button {
                        voiceManager.chatStore.deleteThread(id: voiceManager.chatStore.activeThreadID)
                        voiceManager.objectWillChange.send()
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Delete Current Thread")
                }

                Spacer()

                Button {
                    voiceManager.chatStore.attachFilesFromPanel { status in
                        voiceManager.addAssistantReply(status)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.badge.plus")
                        Text("+ File")
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.purple.opacity(0.16))
                    .foregroundColor(.purple)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .help("Attach PDF, TXT, Markdown, CSV, or Code from Drive")
            }

            // NotebookLM-style Attached Sources & Generation Studio Bar
            if uiState.showStudioBar {
                VStack(alignment: .leading, spacing: 5) {
                    if !voiceManager.chatStore.activeThread.sources.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(voiceManager.chatStore.activeThread.sources) { src in
                                    HStack(spacing: 4) {
                                        Image(systemName: "doc.text.fill")
                                            .font(.system(size: 9))
                                        Text(src.fileName)
                                            .font(.caption2)
                                            .lineLimit(1)
                                        Button {
                                            voiceManager.chatStore.removeSource(id: src.id)
                                            voiceManager.objectWillChange.send()
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.purple.opacity(0.12))
                                    .cornerRadius(5)
                                }
                            }
                        }
                    }

                    HStack(spacing: 5) {
                        StudioChip(title: "Study Guide", icon: "book.fill") {
                            voiceManager.generateStudioArtifact(type: "study_guide")
                        }
                        StudioChip(title: "Quiz Me", icon: "questionmark.circle.fill") {
                            voiceManager.generateStudioArtifact(type: "quiz")
                        }
                        StudioChip(title: "Summary", icon: "text.alignleft") {
                            voiceManager.generateStudioArtifact(type: "summary")
                        }
                        StudioChip(title: "Flashcards", icon: "rectangle.stack.fill") {
                            voiceManager.generateStudioArtifact(type: "flashcards")
                        }
                        Spacer()
                        Button {
                            voiceManager.exportLatestResponseToDesktop()
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .help("Save latest AI output as .md on Desktop")
                    }
                }
                .padding(6)
                .background(Color.primary.opacity(0.04))
                .cornerRadius(8)
            }

            if uiState.showMemoryDrawer {
                MemoryManagerDrawer(memoryStore: voiceManager.memoryStore)
            }

            if uiState.showAISettings {
                AISettingsPanel(voiceManager: voiceManager, aiBrain: voiceManager.aiBrain)
            }

            // Scrollable Chat Feed
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(voiceManager.chatStore.activeThread.messages) { msg in
                            HStack {
                                if msg.isUser { Spacer() }
                                Text(msg.text)
                                    .font(.caption)
                                    .padding(8)
                                    .background(msg.isUser ? Color.blue.opacity(0.85) : Color.primary.opacity(0.08))
                                    .foregroundColor(msg.isUser ? .white : .primary)
                                    .cornerRadius(10)
                                    .textSelection(.enabled)
                                if !msg.isUser { Spacer() }
                            }
                            .id(msg.id)
                        }

                        if voiceManager.isThinking {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .scaleEffect(0.6)
                                Text("Generating...")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.leading, 4)
                        }
                    }
                }
                .frame(height: 320)
                .onChange(of: voiceManager.chatStore.activeThread.messages.count) {
                    if let lastID = voiceManager.chatStore.activeThread.messages.last?.id {
                        withAnimation {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }

            // Input Box
            HStack(spacing: 6) {
                TextField("Ask about files, command Mac, or chat...", text: $voiceManager.typedInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .onSubmit {
                        voiceManager.sendCurrentTypedInput()
                    }

                Button(action: { voiceManager.sendCurrentTypedInput() }) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                }
                .buttonStyle(.plain)
                .disabled(voiceManager.typedInput.trimmingCharacters(in: .whitespaces).isEmpty || voiceManager.isThinking)
            }

            HStack {
                Text("Heard: \(voiceManager.lastTranscript)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("⌥Space")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            HStack {
                Button(voiceManager.isListening ? "Pause" : "Listen") {
                    if voiceManager.isListening {
                        voiceManager.stopListening()
                    } else {
                        voiceManager.userName = appState.preferredUserName.isEmpty ? "Pilot" : appState.preferredUserName
                        voiceManager.startListening()
                    }
                }
                .disabled(voiceManager.isRebootPending)

                Spacer()

                Button("Clear") {
                    voiceManager.chatStore.clearActiveMessages()
                    voiceManager.objectWillChange.send()
                }
                .font(.caption)

                Button("Setup") {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    appState.currentScreen = .onboarding
                    openWindow(id: "main")
                }
                .disabled(voiceManager.isRebootPending)

                Button("Quit") {
                    voiceManager.stopListening()
                    NSApp.terminate(nil)
                }
                .disabled(voiceManager.isRebootPending)
            }
        }
        .padding(14)
        .frame(width: 520)
    }
}

struct StudioChip: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.blue.opacity(0.12))
            .foregroundColor(.blue)
            .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }
}

struct MemoryManagerDrawer: View {
    @ObservedObject var memoryStore: MemoryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Saved Memories")
                    .font(.caption.bold())
                Spacer()
                if !memoryStore.memories.isEmpty {
                    Button("Clear All") {
                        memoryStore.clearAll()
                    }
                    .font(.caption2)
                    .foregroundColor(.red)
                    .buttonStyle(.plain)
                }
            }

            if memoryStore.memories.isEmpty {
                Text("No memories saved yet. Say \"Remember that...\"")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(memoryStore.memories) { item in
                            HStack(spacing: 6) {
                                Text("• \(item.content)")
                                    .font(.caption2)
                                    .lineLimit(2)
                                Spacer()
                                Button {
                                    memoryStore.memories.removeAll { $0.id == item.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(maxHeight: 85)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }
}

struct AISettingsPanel: View {
    @ObservedObject var voiceManager: VoiceCommandManager
    @ObservedObject var aiBrain: AIBrain

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Brain:", selection: $aiBrain.backendMode) {
                ForEach(AIBackendMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .font(.caption2)

            if aiBrain.backendMode == .ollama || aiBrain.backendMode == .auto {
                if !aiBrain.availableOllamaModels.isEmpty {
                    Picker("Ollama:", selection: $aiBrain.ollamaModel) {
                        ForEach(aiBrain.availableOllamaModels, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                    .font(.caption2)
                } else {
                    TextField("Ollama Model (e.g. qwen3.5:4b)", text: $aiBrain.ollamaModel)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption2)
                }
            }

            if aiBrain.backendMode == .gemini || aiBrain.backendMode == .auto {
                SecureField("Gemini API Key (optional)", text: $aiBrain.geminiAPIKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption2)
            }

            Divider()

            Toggle("Wake Word Mode (\"Hey Pilot...\")", isOn: $voiceManager.wakeWordEnabled)
                .font(.caption2)

            Toggle("Launch MacPilot at Login", isOn: Binding(
                get: { voiceManager.launchAtLoginEnabled },
                set: { voiceManager.setLaunchAtLogin($0) }
            ))
            .font(.caption2)
        }
        .padding(8)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }
}

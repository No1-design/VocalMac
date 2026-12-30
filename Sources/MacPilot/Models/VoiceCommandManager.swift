import SwiftUI
import AVFoundation
import Speech
import AppKit
import Carbon
import ServiceManagement
import ApplicationServices

class VoiceCommandManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var isListening = false
    @Published var lastTranscript = "Waiting for voice commands..."
    @Published var lastAction = "None"
    @Published var errorMessage: String?
    @Published var isRebootPending = false
    @Published var rebootCountdown = 10
    @Published var speakRepliesEnabled = false
    @Published var wakeWordEnabled: Bool {
        didSet { UserDefaults.standard.set(wakeWordEnabled, forKey: "MacPilot.WakeWordEnabled") }
    }
    @Published var launchAtLoginEnabled: Bool = false
    @Published var typedInput = ""
    @Published var isThinking = false

    let memoryStore = MemoryStore()
    let chatStore = ChatStore()
    let aiBrain = AIBrain()
    var userName: String = "Pilot"

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var lastExecutedCommand = ""
    private var lastExecutionTime = Date.distantPast
    private var rebootTimer: Timer?
    private let overlayController = RebootOverlayController()
    private var isSpeakingReply = false
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    override init() {
        self.wakeWordEnabled = UserDefaults.standard.bool(forKey: "MacPilot.WakeWordEnabled")
        super.init()
        synthesizer.delegate = self
        if #available(macOS 13.0, *) {
            self.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        }
        setupGlobalHotkey()
    }

    deinit {
        if let g = globalKeyMonitor { NSEvent.removeMonitor(g) }
        if let l = localKeyMonitor { NSEvent.removeMonitor(l) }
    }

    private func setupGlobalHotkey() {
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.modifierFlags.contains(.option) && event.keyCode == 49 {
                DispatchQueue.main.async {
                    self?.toggleListeningViaHotkey()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.modifierFlags.contains(.option) && event.keyCode == 49 {
                DispatchQueue.main.async {
                    self?.toggleListeningViaHotkey()
                }
                return nil
            }
            return event
        }
    }

    func toggleListeningViaHotkey() {
        NSSound.beep()
        if isListening {
            stopListening()
            lastTranscript = "Paused (Option+Space to resume)"
        } else {
            startListening()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            } catch {
                launchAtLoginEnabled = enabled
            }
        }
    }

    func speak(_ text: String) {
        guard speakRepliesEnabled else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeakingReply = true
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.52
        synthesizer.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        isSpeakingReply = false
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        isSpeakingReply = false
    }

    func addAssistantReply(_ text: String, shouldSpeak: Bool = true) {
        DispatchQueue.main.async {
            self.chatStore.appendMessage(ChatMessage(isUser: false, text: text))
            self.objectWillChange.send()
            if shouldSpeak {
                self.speak(text)
            }
        }
    }

    func sendCurrentTypedInput() {
        let message = typedInput
        typedInput = ""
        submitTypedMessage(message)
    }

    func submitTypedMessage(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        chatStore.appendMessage(ChatMessage(isUser: true, text: trimmed))
        objectWillChange.send()
        let normalized = normalizeText(trimmed)

        if isRebootPending {
            if normalized == "abort" || normalized == "cancel" {
                cancelRebootCountdown()
            } else {
                addAssistantReply("Restart countdown active.")
            }
            return
        }

        if let action = matchAndExecute(normalized, allowDirectAI: false) {
            lastAction = action
        } else {
            askAIBrain(prompt: trimmed)
        }
    }

    func generateStudioArtifact(type: String) {
        let sources = chatStore.activeThread.sources
        let prompt: String
        switch type {
        case "study_guide":
            prompt = "Generate a comprehensive, well-organized Study Guide (key concepts, definitions, and takeaways) from my attached notebook sources and memories."
        case "quiz":
            prompt = "Create a 5-question practice quiz (with an answer key at the bottom) based on my attached notebook sources and memories."
        case "summary":
            prompt = "Write a clear executive summary with bulleted key findings from all attached notebook sources."
        case "flashcards":
            prompt = "Generate 8 Q&A flashcards formatted cleanly as **Q:** and **A:** from my attached notebook sources and memories."
        default:
            prompt = "Synthesize the key insights from my attached notebook sources."
        }
        let label = sources.isEmpty ? "Generate \(type.replacingOccurrences(of: "_", with: " "))" : "Generate \(type.replacingOccurrences(of: "_", with: " ")) from \(sources.count) source(s)"
        chatStore.appendMessage(ChatMessage(isUser: true, text: label))
        objectWillChange.send()
        askAIBrain(prompt: prompt, isStudioGeneration: true)
    }

    func exportLatestResponseToDesktop() {
        guard let lastReply = chatStore.activeThread.messages.last(where: { !$0.isUser })?.text else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let cleanTitle = chatStore.activeThread.title
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "/", with: "-")
        let fileName = "MacPilot_\(cleanTitle)_\(formatter.string(from: Date())).md"
        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop/\(fileName)")
        try? lastReply.write(toFile: path, atomically: true, encoding: .utf8)
        addAssistantReply("Exported to Desktop as \(fileName).")
    }

    private func normalizeText(_ input: String) -> String {
        return input
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "?!.,")))
    }

    func requestPermissionsAndStartListening() {
        SFSpeechRecognizer.requestAuthorization { [weak self] speechStatus in
            guard speechStatus == .authorized else {
                DispatchQueue.main.async {
                    self?.errorMessage = "Speech Recognition permission denied. Enable it in System Settings."
                }
                return
            }

            AVCaptureDevice.requestAccess(for: .audio) { [weak self] micGranted in
                DispatchQueue.main.async {
                    if micGranted {
                        self?.startListening()
                    } else {
                        self?.errorMessage = "Microphone permission denied. Enable it in System Settings."
                    }
                }
            }
        }
    }

    func startListening() {
        guard !isListening else { return }

        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)

        if speechStatus == .notDetermined || micStatus == .notDetermined {
            requestPermissionsAndStartListening()
            return
        }

        guard speechStatus == .authorized, micStatus == .authorized else {
            errorMessage = "Grant Microphone & Speech permissions in System Settings."
            return
        }

        stopListening()
        errorMessage = nil

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            request.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isListening = true
                self.lastTranscript = self.wakeWordEnabled ? "Listening for \"Hey Pilot\"..." : "Listening..."
            }
        } catch {
            DispatchQueue.main.async {
                self.errorMessage = "Mic error: \(error.localizedDescription)"
            }
            return
        }

        recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    guard !self.isSpeakingReply else { return }
                    self.lastTranscript = text
                    self.evaluateTranscript(text, isFinal: result.isFinal)
                }
            }

            if error != nil || (result?.isFinal ?? false) {
                DispatchQueue.main.async {
                    if self.isListening {
                        self.restartListeningCycle()
                    }
                }
            }
        }
    }

    func stopListening() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        DispatchQueue.main.async {
            self.isListening = false
        }
    }

    private func restartListeningCycle() {
        stopListening()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.startListening()
        }
    }

    private func evaluateTranscript(_ rawText: String, isFinal: Bool) {
        let lower = normalizeText(rawText)
        guard !lower.isEmpty else { return }

        if isRebootPending {
            if lower.hasSuffix("abort") || lower.hasSuffix("cancel") || lower == "abort" || lower == "cancel" {
                cancelRebootCountdown()
            }
            return
        }

        var phraseToCheck = lower
        if wakeWordEnabled {
            let wakes = ["hey pilot ", "hey macpilot ", "okay pilot ", "ok pilot "]
            if let wake = wakes.compactMap({ phraseToCheck.range(of: $0, options: .backwards) }).first {
                phraseToCheck = String(phraseToCheck[wake.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else {
                return
            }
        }

        let words = phraseToCheck.split(separator: " ").map(String.init)
        let recentPhrase = words.suffix(14).joined(separator: " ")

        if recentPhrase == lastExecutedCommand && Date().timeIntervalSince(lastExecutionTime) < 2.5 {
            return
        }

        if (recentPhrase.contains("remember ") || recentPhrase.contains("ask pilot") || recentPhrase.contains("ask macpilot") || recentPhrase.contains("study mode")) && !isFinal {
            return
        }

        if let action = matchAndExecute(recentPhrase, allowDirectAI: wakeWordEnabled && isFinal) {
            lastExecutedCommand = recentPhrase
            lastExecutionTime = Date()
            lastAction = action
            chatStore.appendMessage(ChatMessage(isUser: true, text: recentPhrase.capitalized))
            objectWillChange.send()
            restartListeningCycle()
        }
    }

    private func startRebootCountdown() {
        guard !isRebootPending else { return }
        isRebootPending = true
        rebootCountdown = 10
        lastAction = "FORCE RESTART IN 10s"
        overlayController.show(voiceManager: self)
        speak("Force restart initiated. Ten seconds.")

        rebootTimer?.invalidate()
        rebootTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }

            if self.rebootCountdown > 1 {
                self.rebootCountdown -= 1
                self.lastAction = "FORCE RESTART IN \(self.rebootCountdown)s"
                NSSound.beep()
            } else {
                timer.invalidate()
                self.isRebootPending = false
                self.overlayController.hide()
                self.lastAction = "Force Restarting Mac..."
                self.executeUniversalForceRestart()
            }
        }
    }

    private func executeUniversalForceRestart() {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        for app in NSWorkspace.shared.runningApplications {
            if app.activationPolicy == .regular && app.processIdentifier != currentPID {
                app.forceTerminate()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"Finder\" to restart"])
        }
    }

    private func cancelRebootCountdown() {
        rebootTimer?.invalidate()
        rebootTimer = nil
        isRebootPending = false
        rebootCountdown = 10
        overlayController.hide()
        lastExecutedCommand = "cancel"
        lastExecutionTime = Date()
        lastAction = "Reboot Aborted"
        lastTranscript = "Reboot cancelled. Ready..."
        addAssistantReply("Restart aborted.")
        restartListeningCycle()
    }

    private func matchAndExecute(_ phrase: String, allowDirectAI: Bool) -> String? {
        let cleanUser = userName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        // 0. Secret Force Restart
        let validRebootPhrases = [
            "force restart \(cleanUser) mac",
            "force restart \(cleanUser)'s mac",
            "force restart \(cleanUser)s mac",
            "override reboot"
        ]
        if validRebootPhrases.contains(where: { phrase.contains($0) }) {
            startRebootCountdown()
            return "FORCE RESTART IN 10s"
        }

        // 1. Notebook / File Attach / New Chat
        if phrase.contains("attach file") || phrase.contains("add file") || phrase.contains("upload file") {
            chatStore.attachFilesFromPanel { [weak self] status in
                self?.addAssistantReply(status)
            }
            return "Attach File"
        }

        if phrase == "new chat" || phrase == "new thread" {
            chatStore.createNewThread()
            objectWillChange.send()
            return "New Chat"
        }

        // 2. Window Management & Focus Scenes
        if phrase.contains("snap left") || phrase.contains("window left") {
            snapFrontmostWindow(mode: "left")
            addAssistantReply("Snapped active window left.")
            return "Snap Left"
        }
        if phrase.contains("snap right") || phrase.contains("window right") {
            snapFrontmostWindow(mode: "right")
            addAssistantReply("Snapped active window right.")
            return "Snap Right"
        }
        if phrase.contains("maximize window") || phrase.contains("full screen window") {
            snapFrontmostWindow(mode: "max")
            addAssistantReply("Maximized active window.")
            return "Maximize Window"
        }
        if phrase.contains("center window") {
            snapFrontmostWindow(mode: "center")
            addAssistantReply("Centered active window.")
            return "Center Window"
        }
        if phrase == "study mode" || phrase.contains("start study mode") || phrase.contains("activate study mode") || phrase.contains("turn on study mode") {
            runShellCommand("/usr/bin/open", args: ["-a", "Notes"])
            startCountdownTimer(seconds: 25 * 60)
            return "Study Mode"
        }

        // 3. Memory Commands
        if phrase.contains("forget everything") || phrase.contains("clear memory") || phrase.contains("clear memories") {
            memoryStore.clearAll()
            addAssistantReply("All saved memories cleared.")
            return "Cleared Memory"
        }

        if phrase.contains("what do you remember") || phrase.contains("list memories") || phrase.contains("my memories") || phrase.contains("show memories") {
            if memoryStore.memories.isEmpty {
                addAssistantReply("You haven't saved any memories yet. Say or type 'Remember that...' to store one.")
            } else {
                let list = memoryStore.memories.prefix(8).map { "• \($0.content)" }.joined(separator: "\n")
                addAssistantReply("Here is what I remember:\n\(list)")
            }
            return "Listed Memories"
        }

        let memoryRecallTriggers = [
            "remind me", "what did i tell you", "do you remember",
            "what's my ", "whats my ", "what is my ", "tell me my ", "do you know my "
        ]
        if memoryRecallTriggers.contains(where: { phrase.contains($0) }) {
            let matches = memoryStore.search(query: phrase)
            if let top = matches.first {
                addAssistantReply("You told me: \(top.content)")
                return "Recalled Memory"
            } else if phrase.contains("remind me") || phrase.contains("what did i tell you") || phrase.contains("do you remember") {
                addAssistantReply("I didn't find a saved memory matching that.")
                return "Memory Not Found"
            }
        }

        if let range = phrase.range(of: "remember that ", options: .backwards) ?? phrase.range(of: "remember ", options: .backwards) {
            let note = String(phrase[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard note.count >= 2 else { return nil }
            memoryStore.remember(note)
            addAssistantReply("Got it. I'll remember: \(note)")
            return "Saved to Memory"
        }

        // 4. Clipboard Reading & AI Summarization
        if phrase.contains("summarize") && phrase.contains("clipboard") {
            if let clip = NSPasteboard.general.string(forType: .string), !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                askAIBrain(prompt: "Summarize this copied clipboard text concisely:\n\n\(clip.prefix(3500))")
                return "Summarized Clipboard"
            } else {
                addAssistantReply("Your clipboard is empty.")
                return "Empty Clipboard"
            }
        }

        if phrase.contains("clipboard") || phrase.contains("what did i copy") {
            if let clip = NSPasteboard.general.string(forType: .string), !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let preview = clip.count > 260 ? String(clip.prefix(260)) + "..." : clip
                addAssistantReply("Clipboard:\n\(preview)")
            } else {
                addAssistantReply("Your clipboard is currently empty.")
            }
            return "Read Clipboard"
        }

        // 5. Time & Date
        if phrase.contains("what time") || phrase.contains("current time") || phrase == "time" {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            addAssistantReply("It is currently \(formatter.string(from: Date())).")
            return "Checked Time"
        }

        if phrase.contains("what's the date") || phrase.contains("whats the date") || phrase.contains("today's date") || phrase.contains("todays date") || phrase.contains("what day is it") {
            let formatter = DateFormatter()
            formatter.dateStyle = .full
            addAssistantReply("Today is \(formatter.string(from: Date())).")
            return "Checked Date"
        }

        // 6. Battery & Wi-Fi Status
        if phrase.contains("battery") {
            checkBatteryStatus()
            return "Checked Battery"
        }

        if phrase.contains("wi-fi") || phrase.contains("wifi") || phrase.contains("network") {
            checkWifiStatus()
            return "Checked Wi-Fi"
        }

        // 7. Screenshot & Empty Trash
        if phrase.contains("screenshot") || phrase.contains("screen shot") {
            takeScreenshot()
            return "Captured Screenshot"
        }

        if phrase.contains("empty trash") || phrase.contains("empty the trash") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"Finder\" to empty trash"])
            addAssistantReply("Emptying Trash.")
            return "Emptied Trash"
        }

        // 8. Dark Mode & Display Brightness
        if phrase.contains("dark mode") || phrase.contains("light mode") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"])
            addAssistantReply("Toggled macOS appearance mode.")
            return "Toggled Appearance"
        }

        if phrase.contains("brightness up") || phrase.contains("brighter") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"System Events\" to key code 144"])
            addAssistantReply("Brightness up.")
            return "Brightness Up"
        }

        if phrase.contains("brightness down") || phrase.contains("dimmer") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"System Events\" to key code 145"])
            addAssistantReply("Brightness down.")
            return "Brightness Down"
        }

        // 9. Media Controls
        if phrase.contains("play music") || phrase.contains("pause music") || phrase == "play" || phrase == "pause" {
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"Music\" to playpause"])
            addAssistantReply("Toggled playback.")
            return "Play/Pause"
        }

        if phrase.contains("next track") || phrase.contains("next song") || phrase.contains("skip song") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"Music\" to next track"])
            addAssistantReply("Next track.")
            return "Next Track"
        }

        if phrase.contains("previous track") || phrase.contains("previous song") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"Music\" to previous track"])
            addAssistantReply("Previous track.")
            return "Previous Track"
        }

        // 10. Apple Shortcuts
        if let range = phrase.range(of: "run shortcut ", options: .backwards) {
            let name = String(phrase[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            runShellCommand("/usr/bin/shortcuts", args: ["run", name])
            addAssistantReply("Running shortcut \"\(name)\".")
            return "Ran Shortcut"
        }

        // 11. Quick Calculator
        if let range = phrase.range(of: "calculate ", options: .backwards) ?? phrase.range(of: "what is ", options: .backwards) ?? phrase.range(of: "what's ", options: .backwards) {
            let exprCandidate = String(phrase[range.upperBound...])
                .replacingOccurrences(of: "x", with: "*")
                .replacingOccurrences(of: "times", with: "*")
                .replacingOccurrences(of: "divided by", with: "/")
                .replacingOccurrences(of: "plus", with: "+")
                .replacingOccurrences(of: "minus", with: "-")
                .trimmingCharacters(in: .whitespaces)
            let allowed = CharacterSet(charactersIn: "0123456789+-*/.() ")
            if !exprCandidate.isEmpty,
               exprCandidate.rangeOfCharacter(from: allowed.inverted) == nil,
               exprCandidate.rangeOfCharacter(from: CharacterSet(charactersIn: "+-*/")) != nil {
                let expression = NSExpression(format: exprCandidate)
                if let result = expression.expressionValue(with: nil, context: nil) as? NSNumber {
                    addAssistantReply("\(exprCandidate) = \(result)")
                    return "Calculated"
                }
            }
        }

        // 12. Timer
        if phrase.contains("timer") {
            if let seconds = parseTimerSeconds(from: phrase) {
                startCountdownTimer(seconds: seconds)
                return "Started Timer"
            }
        }

        // 13. Open or Quit Apps
        if let range = phrase.range(of: "quit ", options: .backwards) ?? phrase.range(of: "close ", options: .backwards) {
            let appName = String(phrase[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard appName.count >= 2 else { return nil }
            runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"\(appName)\" to quit"])
            addAssistantReply("Closing \(appName.capitalized).")
            return "Closed \(appName.capitalized)"
        }

        if let range = phrase.range(of: "open ", options: .backwards) {
            let appName = String(phrase[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard appName.count >= 2 else { return nil }
            runShellCommand("/usr/bin/open", args: ["-a", appName])
            addAssistantReply("Opening \(appName.capitalized).")
            return "Opened \(appName.capitalized)"
        }

        // 14. Volume controls
        if phrase.contains("volume up") || phrase.contains("turn up volume") || phrase.contains("turn the volume up") || phrase.contains("louder") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "set volume output volume ((output volume of (get volume settings)) + 15)"])
            addAssistantReply("Volume up.")
            return "Volume Up (+15%)"
        }
        if phrase.contains("volume down") || phrase.contains("turn down volume") || phrase.contains("turn the volume down") || phrase.contains("quieter") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "set volume output volume ((output volume of (get volume settings)) - 15)"])
            addAssistantReply("Volume down.")
            return "Volume Down (-15%)"
        }
        if phrase.hasSuffix("mute") || phrase.contains("mute volume") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "set volume with output muted"])
            return "Muted Audio"
        }
        if phrase.hasSuffix("unmute") || phrase.contains("unmute volume") {
            runShellCommand("/usr/bin/osascript", args: ["-e", "set volume without output muted"])
            addAssistantReply("Unmuted.")
            return "Unmuted Audio"
        }

        // 15. Lock screen
        if phrase.contains("lock screen") || phrase.contains("lock my mac") || phrase.hasSuffix("lock mac") {
            addAssistantReply("Locking display.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self.runShellCommand("/usr/bin/pmset", args: ["displaysleepnow"])
            }
            return "Locked Display"
        }

        // 15.5. Remote iPhone Personal Hotspot
        if phrase.contains("turn on hotspot") || phrase.contains("phone hotspot") || phrase.contains("enable hotspot") || phrase == "hotspot on" {
            addAssistantReply("Sending HOTSPOT_ON email...")
            HotspotController.enableAndConnect { [weak self] _, message in
                self?.addAssistantReply(message)
            }
            return "Enabling Hotspot"
        }

        if phrase.contains("turn off hotspot") || phrase.contains("disable hotspot") || phrase == "hotspot off" {
            addAssistantReply("Sending HOTSPOT_OFF email...")
            HotspotController.disableHotspot { [weak self] _, message in
                self?.addAssistantReply(message)
            }
            return "Disabling Hotspot"
        }

        // 16. Spoken AI Question
        if let range = phrase.range(of: "ask pilot ", options: .backwards)
            ?? phrase.range(of: "ask macpilot ", options: .backwards) {
            let question = String(phrase[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard question.count >= 2 else { return nil }
            askAIBrain(prompt: question)
            return "Asked AI"
        }

        // 16.5. List available commands
        if phrase.contains("what are my commands") || phrase.contains("list commands") || phrase == "commands" || phrase == "help" {
            let commandsList = """
            Here are your MacPilot commands:
            • Hotspot: "turn on hotspot", "turn off hotspot"
            • Apps: "open [app]", "quit [app]"
            • Windows: "snap left", "snap right", "maximize window", "center window"
            • System: "battery", "wifi", "screenshot", "dark mode", "brightness up/down", "volume up/down", "mute/unmute", "lock screen", "empty trash"
            • Media & Timers: "play/pause", "next/previous song", "timer [X] min", "study mode"
            • Memory: "remember that...", "what do you remember", "clear memory"
            • Clipboard & Math: "clipboard", "summarize clipboard", "calculate [expr]"
            • Web Search: "search up [query]", "search for [query]", "google [query]"
            """
            addAssistantReply(commandsList)
            return "Listed Commands"
        }

        // 17. Web search
        let searchTriggers = [
            "search up ",
            "search for ",
            "google ",
            "look up "
        ]
        if let range = searchTriggers.compactMap({ phrase.range(of: $0, options: .backwards) }).first {
            let query = String(phrase[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { return nil }
            aiBrain.fallbackWebSearch(query: query) { [weak self] answer in
                self?.addAssistantReply(answer)
            }
            return "Searched: \(query)"
        }

        if allowDirectAI && phrase.count >= 3 {
            askAIBrain(prompt: phrase)
            return "Asked AI"
        }

        return nil
    }

    func askAIBrain(prompt: String, isStudioGeneration: Bool = false) {
        DispatchQueue.main.async {
            self.isThinking = true
        }
        let thread = chatStore.activeThread
        let screenInfo = fetchActiveScreenContext()

        aiBrain.generateReply(
            userPrompt: prompt,
            userName: userName,
            memories: memoryStore.memories,
            sources: thread.sources,
            screenContext: screenInfo,
            recentHistory: thread.messages,
            isStudioGeneration: isStudioGeneration
        ) { [weak self] rawReply in
            guard let self = self else { return }
            let cleanReply = self.parseAndExecuteAIToolTags(in: rawReply)
            DispatchQueue.main.async {
                self.isThinking = false
                self.addAssistantReply(cleanReply)
            }
        }
    }

    private func parseAndExecuteAIToolTags(in reply: String) -> String {
        var cleaned = reply
        let pattern = #"\[ACTION:([A-Z_]+)(?:\|([^\]]+))?\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return reply }
        let nsRange = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
        let matches = regex.matches(in: cleaned, range: nsRange)

        for match in matches {
            let actionRange = Range(match.range(at: 1), in: cleaned)
            let argRange = match.range(at: 2).location != NSNotFound ? Range(match.range(at: 2), in: cleaned) : nil
            let action = actionRange.map { String(cleaned[$0]) } ?? ""
            let arg = argRange.map { String(cleaned[$0]).trimmingCharacters(in: .whitespaces) } ?? ""

            switch action {
            case "OPEN_APP":
                if !arg.isEmpty { runShellCommand("/usr/bin/open", args: ["-a", arg]) }
            case "QUIT_APP":
                if !arg.isEmpty { runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"\(arg)\" to quit"]) }
            case "REMEMBER":
                if !arg.isEmpty {
                    DispatchQueue.main.async { self.memoryStore.remember(arg) }
                }
            case "TIMER":
                if let sec = Int(arg), sec > 0 {
                    DispatchQueue.main.async { self.startCountdownTimer(seconds: sec) }
                }
            case "DARK_MODE":
                runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"])
            case "SCREENSHOT":
                takeScreenshot()
            case "PLAY_PAUSE":
                runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"Music\" to playpause"])
            case "BRIGHTNESS_DOWN":
                runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"System Events\" to key code 145"])
            case "BRIGHTNESS_UP":
                runShellCommand("/usr/bin/osascript", args: ["-e", "tell application \"System Events\" to key code 144"])
            case "SNAP_LEFT":
                snapFrontmostWindow(mode: "left")
            case "SNAP_RIGHT":
                snapFrontmostWindow(mode: "right")
            case "MAXIMIZE":
                snapFrontmostWindow(mode: "max")
            case "HOTSPOT_ON":
                HotspotController.enableAndConnect { [weak self] _, message in
                    self?.addAssistantReply(message)
                }
            case "HOTSPOT_OFF":
                HotspotController.disableHotspot { [weak self] _, message in
                    self?.addAssistantReply(message)
                }
            default:
                break
            }
        }

        cleaned = regex.stringByReplacingMatches(in: cleaned, range: nsRange, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Done." : cleaned
    }

    private func fetchActiveScreenContext() -> String {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let appName = frontApp.localizedName,
              appName != "MacPilot" else {
            return ""
        }
        var info = "Frontmost App: \(appName)"
        if appName == "Safari" || appName == "Google Chrome" {
            let script = appName == "Safari"
                ? "tell application \"Safari\" to get {name, URL} of front document"
                : "tell application \"Google Chrome\" to get {title, URL} of active tab of front window"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !out.isEmpty {
                info += " | Active Tab: \(out)"
            }
        }
        return info
    }

    private func snapFrontmostWindow(mode: String) {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let fullHeight = NSScreen.main?.frame.height ?? screen.height
        let topY = Int(fullHeight - (screen.origin.y + screen.height))
        let x: Int
        let w: Int
        let h = Int(screen.height)
        var y = topY

        switch mode {
        case "left":
            x = Int(screen.origin.x)
            w = Int(screen.width / 2)
        case "right":
            x = Int(screen.origin.x + screen.width / 2)
            w = Int(screen.width / 2)
        case "center":
            w = Int(screen.width * 0.72)
            x = Int(screen.origin.x + (screen.width - CGFloat(w)) / 2)
            y = topY + Int(screen.height * 0.08)
        default: // max
            x = Int(screen.origin.x)
            w = Int(screen.width)
        }

        let targetH = mode == "center" ? Int(screen.height * 0.84) : h
        let appleScript = """
        tell application "System Events"
            set frontProc to first process whose frontmost is true
            if (count of windows of frontProc) > 0 then
                set position of front window of frontProc to {\(x), \(y)}
                set size of front window of frontProc to {\(w), \(targetH)}
            end if
        end tell
        """
        runShellCommand("/usr/bin/osascript", args: ["-e", appleScript])
    }

    private func checkBatteryStatus() {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["-g", "batt"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try? process.run()
            process.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let lines = output.components(separatedBy: .newlines)
            if let battLine = lines.first(where: { $0.contains("%") }) {
                let parts = battLine.components(separatedBy: "\t").last ?? battLine
                self.addAssistantReply("Battery status: \(parts.trimmingCharacters(in: .whitespaces))")
            } else {
                self.addAssistantReply("No internal battery detected (desktop Mac).")
            }
        }
    }

    private func checkWifiStatus() {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            process.arguments = ["-getairportnetwork", "en0"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try? process.run()
            process.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            self.addAssistantReply(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func takeScreenshot() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let fileName = "MacPilot_\(formatter.string(from: Date())).png"
        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop/\(fileName)")
        runShellCommand("/usr/sbin/screencapture", args: ["-x", path])
        addAssistantReply("Screenshot saved to Desktop as \(fileName).")
    }

    private func parseTimerSeconds(from phrase: String) -> Int? {
        let tokens = phrase.split(separator: " ").map(String.init)
        for (i, token) in tokens.enumerated() {
            if let num = Int(token), num > 0 {
                let next = i + 1 < tokens.count ? tokens[i + 1] : ""
                if next.hasPrefix("min") { return num * 60 }
                if next.hasPrefix("sec") { return num }
                if next.hasPrefix("hour") { return num * 3600 }
            }
        }
        return nil
    }

    private func startCountdownTimer(seconds: Int) {
        let label = seconds >= 60 ? "\(seconds / 60) minute(s)" : "\(seconds) second(s)"
        addAssistantReply("Timer set for \(label).")
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self] in
            NSSound.beep()
            self?.addAssistantReply("Time's up! Your \(label) timer finished.")
        }
    }

    private func runShellCommand(_ executable: String, args: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
            try? process.run()
            process.waitUntilExit()
        }
    }
}

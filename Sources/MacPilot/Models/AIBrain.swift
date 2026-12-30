import Foundation
import AppKit

enum AIBackendMode: String, CaseIterable, Identifiable {
    case auto = "Auto (Ollama → Gemini)"
    case ollama = "Local Ollama"
    case gemini = "Gemini API"
    case webOnly = "Web Search Only"

    var id: String { rawValue }
}

final class AIBrain: ObservableObject {
    @Published var backendMode: AIBackendMode {
        didSet { UserDefaults.standard.set(backendMode.rawValue, forKey: "MacPilot.AIBackendMode") }
    }
    @Published var geminiAPIKey: String {
        didSet { UserDefaults.standard.set(geminiAPIKey, forKey: "MacPilot.GeminiAPIKey") }
    }
    @Published var geminiModel: String {
        didSet { UserDefaults.standard.set(geminiModel, forKey: "MacPilot.GeminiModel") }
    }
    @Published var ollamaModel: String {
        didSet { UserDefaults.standard.set(ollamaModel, forKey: "MacPilot.OllamaModel") }
    }
    @Published var availableOllamaModels: [String] = []

    init() {
        let savedMode = UserDefaults.standard.string(forKey: "MacPilot.AIBackendMode") ?? AIBackendMode.auto.rawValue
        self.backendMode = AIBackendMode(rawValue: savedMode) ?? .auto
        self.geminiAPIKey = UserDefaults.standard.string(forKey: "MacPilot.GeminiAPIKey") ?? ""
        self.geminiModel = UserDefaults.standard.string(forKey: "MacPilot.GeminiModel") ?? "gemini-4-hydrogen"
        self.ollamaModel = UserDefaults.standard.string(forKey: "MacPilot.OllamaModel") ?? "qwen3.5:4b"
        refreshOllamaModels()
    }

    func refreshOllamaModels() {
        guard let url = URL(string: "http://localhost:11434/api/tags") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = json["models"] as? [[String: Any]] else { return }

            let names = models.compactMap { $0["name"] as? String }
            DispatchQueue.main.async {
                self.availableOllamaModels = names
                if !names.isEmpty && !names.contains(self.ollamaModel) {
                    self.ollamaModel = names[0]
                }
            }
        }.resume()
    }

    func generateReply(
        userPrompt: String,
        userName: String,
        memories: [MemoryItem],
        sources: [AttachedSource],
        screenContext: String,
        recentHistory: [ChatMessage],
        isStudioGeneration: Bool = false,
        completion: @escaping (String) -> Void
    ) {
        let systemPrompt = buildSystemPrompt(
            userName: userName,
            memories: memories,
            sources: sources,
            screenContext: screenContext,
            isStudioGeneration: isStudioGeneration
        )

        switch backendMode {
        case .webOnly:
            fallbackWebSearch(query: userPrompt, completion: completion)
        case .ollama:
            callOllama(systemPrompt: systemPrompt, userPrompt: userPrompt, history: recentHistory) { reply in
                if let reply = reply, !reply.isEmpty {
                    completion(reply)
                } else {
                    completion("Couldn't reach Ollama at localhost:11434 (make sure Ollama is open with '\(self.ollamaModel)').")
                }
            }
        case .gemini:
            callGemini(systemPrompt: systemPrompt, userPrompt: userPrompt, history: recentHistory) { reply in
                if let reply = reply, !reply.isEmpty {
                    completion(reply)
                } else {
                    completion("Gemini API request failed. Check your API key in MacPilot Settings.")
                }
            }
        case .auto:
            callOllama(systemPrompt: systemPrompt, userPrompt: userPrompt, history: recentHistory) { ollamaReply in
                if let ollamaReply = ollamaReply, !ollamaReply.isEmpty {
                    completion(ollamaReply)
                    return
                }
                if !self.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.callGemini(systemPrompt: systemPrompt, userPrompt: userPrompt, history: recentHistory) { geminiReply in
                        if let geminiReply = geminiReply, !geminiReply.isEmpty {
                            completion(geminiReply)
                        } else {
                            completion("Couldn't reach Ollama or Gemini API. Try \"what are my commands\" or use \"search up ...\" to search the web.")
                        }
                    }
                } else {
                    completion("Ollama isn't running and no Gemini API key is set. Try \"what are my commands\" or use \"search up ...\" to search the web.")
                }
            }
        }
    }

    private func buildSystemPrompt(
        userName: String,
        memories: [MemoryItem],
        sources: [AttachedSource],
        screenContext: String,
        isStudioGeneration: Bool
    ) -> String {
        let name = userName.isEmpty ? "Pilot" : userName
        let lengthInstruction = isStudioGeneration
            ? "Create a well-structured, thorough, clean Markdown deliverable based on the attached sources."
            : "Keep conversational responses clear, direct, and concise (2-5 sentences unless asked for detail)."

        var prompt = """
        You are MacPilot, an intelligent macOS desktop assistant and NotebookLM-style research studio for \(name).
        \(lengthInstruction)

        TOOL CALLING: If the user naturally asks you to perform a Mac action, include one or more exact action tags at the very end of your reply:
        - [ACTION:OPEN_APP|<AppName>]
        - [ACTION:QUIT_APP|<AppName>]
        - [ACTION:REMEMBER|<fact to save>]
        - [ACTION:TIMER|<seconds>]
        - [ACTION:DARK_MODE]
        - [ACTION:SCREENSHOT]
        - [ACTION:PLAY_PAUSE]
        - [ACTION:BRIGHTNESS_DOWN]
        - [ACTION:BRIGHTNESS_UP]
        - [ACTION:SNAP_LEFT]
        - [ACTION:SNAP_RIGHT]
        - [ACTION:MAXIMIZE]
        - [ACTION:HOTSPOT_ON]
        - [ACTION:HOTSPOT_OFF]
        Only emit [ACTION:...] tags when the user explicitly wants an action executed.
        """

        if !screenContext.isEmpty {
            prompt += "\n\nActive Mac Screen Context:\n\(screenContext)"
        }

        if !memories.isEmpty {
            let memLines = memories.prefix(25).map { "- \($0.content)" }.joined(separator: "\n")
            prompt += "\n\nSaved User Memories:\n\(memLines)"
        }

        if !sources.isEmpty {
            prompt += "\n\nAttached Notebook Sources (ground your answers in these documents and cite file names):"
            for src in sources.prefix(5) {
                let snippet = String(src.extractedText.prefix(6000))
                prompt += "\n\n--- SOURCE: \(src.fileName) ---\n\(snippet)"
            }
        }

        return prompt
    }

    private func callOllama(
        systemPrompt: String,
        userPrompt: String,
        history: [ChatMessage],
        completion: @escaping (String?) -> Void
    ) {
        guard let url = URL(string: "http://localhost:11434/api/chat") else {
            completion(nil)
            return
        }

        var messages: [[String: String]] = [["role": "system", "content": systemPrompt]]
        for msg in history.suffix(6) {
            messages.append(["role": msg.isUser ? "user" : "assistant", "content": msg.text])
        }
        if history.last?.text != userPrompt {
            messages.append(["role": "user", "content": userPrompt])
        }

        let payload: [String: Any] = [
            "model": ollamaModel.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": messages,
            "stream": false
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let message = json["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                completion(nil)
                return
            }
            completion(content.trimmingCharacters(in: .whitespacesAndNewlines))
        }.resume()
    }

    private func callGemini(
        systemPrompt: String,
        userPrompt: String,
        history: [ChatMessage],
        completion: @escaping (String?) -> Void
    ) {
        let key = geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(key)") else {
            completion(nil)
            return
        }

        var contents: [[String: Any]] = []
        for msg in history.suffix(6) {
            contents.append([
                "role": msg.isUser ? "user" : "model",
                "parts": [["text": msg.text]]
            ])
        }
        if history.last?.text != userPrompt {
            contents.append([
                "role": "user",
                "parts": [["text": userPrompt]]
            ])
        }

        let payload: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": contents
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let text = parts.first?["text"] as? String else {
                completion(nil)
                return
            }
            completion(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }.resume()
    }

    func fallbackWebSearch(query: String, completion: @escaping (String) -> Void) {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let apiURL = URL(string: "https://api.duckduckgo.com/?q=\(encoded)&format=json&no_html=1&skip_disambig=1") else {
            completion("Unable to search right now.")
            return
        }

        URLSession.shared.dataTask(with: apiURL) { data, _, _ in
            var summary = ""
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let abstract = json["AbstractText"] as? String, !abstract.isEmpty {
                    summary = abstract
                } else if let answer = json["Answer"] as? String, !answer.isEmpty {
                    summary = answer
                }
            }

            if summary.isEmpty {
                summary = "Tip: Add a free Gemini API key or run Ollama for AI & document generation—or view Google results in your browser."
                if let webURL = URL(string: "https://www.google.com/search?q=\(encoded)") {
                    DispatchQueue.main.async {
                        NSWorkspace.shared.open(webURL)
                    }
                }
            }
            completion(summary)
        }.resume()
    }
}

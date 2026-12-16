import Foundation
import PDFKit
import AppKit
import UniformTypeIdentifiers

struct AttachedSource: Identifiable, Codable {
    let id: UUID
    let fileName: String
    let extractedText: String
    let addedAt: Date

    init(id: UUID = UUID(), fileName: String, extractedText: String, addedAt: Date = Date()) {
        self.id = id
        self.fileName = fileName
        self.extractedText = extractedText
        self.addedAt = addedAt
    }
}

struct ChatMessage: Identifiable, Codable {
    let id: UUID
    let isUser: Bool
    let text: String
    let timestamp: Date

    init(id: UUID = UUID(), isUser: Bool, text: String, timestamp: Date = Date()) {
        self.id = id
        self.isUser = isUser
        self.text = text
        self.timestamp = timestamp
    }
}

struct ChatThread: Identifiable, Codable {
    let id: UUID
    var title: String
    var messages: [ChatMessage]
    var sources: [AttachedSource]
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String = "New Chat",
        messages: [ChatMessage] = [
            ChatMessage(isUser: false, text: "MacPilot Studio ready. Attach PDFs/notes from your drive, chat naturally with AI tool control, or press Option+Space.")
        ],
        sources: [AttachedSource] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.messages = messages
        self.sources = sources
        self.updatedAt = updatedAt
    }
}

final class ChatStore: ObservableObject {
    @Published var threads: [ChatThread] = [] {
        didSet { save() }
    }
    @Published var activeThreadID: UUID

    private let fileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacPilot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("chat_threads.json")

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ChatThread].self, from: data),
           !decoded.isEmpty {
            self.threads = decoded
            self.activeThreadID = decoded[0].id
        } else {
            let initial = ChatThread(title: "Main Assistant")
            self.threads = [initial]
            self.activeThreadID = initial.id
            save()
        }
    }

    var activeIndex: Int {
        threads.firstIndex(where: { $0.id == activeThreadID }) ?? 0
    }

    var activeThread: ChatThread {
        get {
            guard !threads.isEmpty else {
                let fresh = ChatThread(title: "New Chat")
                threads = [fresh]
                activeThreadID = fresh.id
                return fresh
            }
            return threads[activeIndex]
        }
        set {
            guard !threads.isEmpty else { return }
            threads[activeIndex] = newValue
        }
    }

    func createNewThread(title: String? = nil) {
        let count = threads.count + 1
        let thread = ChatThread(title: title ?? "Chat \(count)")
        threads.insert(thread, at: 0)
        activeThreadID = thread.id
    }

    func deleteThread(id: UUID) {
        threads.removeAll { $0.id == id }
        if threads.isEmpty {
            let fresh = ChatThread(title: "Main Assistant")
            threads = [fresh]
            activeThreadID = fresh.id
        } else if activeThreadID == id {
            activeThreadID = threads[0].id
        }
    }

    func appendMessage(_ message: ChatMessage) {
        guard !threads.isEmpty else { return }
        let idx = activeIndex
        threads[idx].messages.append(message)
        threads[idx].updatedAt = Date()

        // Auto-name generic threads after first user message
        if message.isUser && (threads[idx].title.hasPrefix("Chat ") || threads[idx].title == "New Chat") {
            let clean = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                threads[idx].title = String(clean.prefix(24))
            }
        }
    }

    func clearActiveMessages() {
        guard !threads.isEmpty else { return }
        let idx = activeIndex
        threads[idx].messages = [
            ChatMessage(isUser: false, text: "Thread cleared. Attached files remain loaded.")
        ]
    }

    func attachFilesFromPanel(completion: @escaping (String) -> Void) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.allowedContentTypes = [
                .pdf, .plainText, .utf8PlainText, .json, .commaSeparatedText, .sourceCode, .html, .rtf
            ]
            panel.prompt = "Add to Notebook"

            panel.begin { [weak self] response in
                guard response == .OK, let self = self else { return }
                var addedNames: [String] = []
                for url in panel.urls {
                    if let text = Self.extractText(from: url), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let clipped = String(text.prefix(18000))
                        let source = AttachedSource(fileName: url.lastPathComponent, extractedText: clipped)
                        let idx = self.activeIndex
                        self.threads[idx].sources.removeAll { $0.fileName == source.fileName }
                        self.threads[idx].sources.append(source)
                        addedNames.append(url.lastPathComponent)
                    }
                }
                if !addedNames.isEmpty {
                    completion("Attached \(addedNames.joined(separator: ", ")) to \"\(self.activeThread.title)\". Ask questions or click Studio presets to generate study guides, quizzes, or summaries!")
                }
            }
        }
    }

    func removeSource(id: UUID) {
        guard !threads.isEmpty else { return }
        threads[activeIndex].sources.removeAll { $0.id == id }
    }

    static func extractText(from url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { return nil }
            var full = ""
            let pageLimit = min(doc.pageCount, 40)
            for i in 0..<pageLimit {
                if let pageText = doc.page(at: i)?.string {
                    full += pageText + "\n"
                }
            }
            return full
        }
        if let str = try? String(contentsOf: url, encoding: .utf8) {
            return str
        }
        if let attr = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            return attr.string
        }
        return nil
    }

    private func save() {
        if let data = try? JSONEncoder().encode(threads) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

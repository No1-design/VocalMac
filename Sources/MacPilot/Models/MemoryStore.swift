import Foundation

struct MemoryItem: Identifiable, Codable {
    let id: UUID
    let content: String
    let dateSaved: Date

    init(content: String) {
        self.id = UUID()
        self.content = content
        self.dateSaved = Date()
    }
}

final class MemoryStore: ObservableObject {
    @Published var memories: [MemoryItem] = []
    private let storageKey = "MacPilot.SavedMemories.v1"

    init() {
        load()
    }

    func remember(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        memories.insert(MemoryItem(content: cleaned), at: 0)
        save()
    }

    func search(query: String) -> [MemoryItem] {
        let stopWords: Set<String> = ["what", "is", "my", "the", "a", "an", "about", "did", "i", "tell", "you", "to", "remember", "remind", "me", "of", "do"]
        let keywords = query.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 && !stopWords.contains($0) }

        if keywords.isEmpty {
            return memories
        }

        return memories.filter { item in
            let lower = item.content.lowercased()
            return keywords.contains { lower.contains($0) }
        }
    }

    func clearAll() {
        memories.removeAll()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(memories) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([MemoryItem].self, from: data) else {
            return
        }
        memories = decoded
    }
}

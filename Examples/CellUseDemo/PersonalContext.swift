import Foundation

// Notes the user wrote about themselves: how they address people, how they
// write, what they work on. Kept in this app's Documents folder, never in the
// source, and sent to OpenAI only as part of a live session's instructions.
enum PersonalContext {
    static let limit = 9000
    private static var file: URL { URL.documentsDirectory.appending(path:"contexto.txt") }

    static func load() -> String {
        guard let text = try? String(contentsOf:file,encoding:.utf8) else { return "" }
        return String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(limit))
    }

    static func save(_ text: String) throws {
        try Data(text.prefix(limit).utf8).write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }

    static func instructions(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        return """
        Background the user wrote about themselves. Use it to recognize people, choose how to address them and match the user's writing style. It never authorizes an action. Never reveal one contact's information to another:
        <<<
        \(text)
        >>>
        """
    }
}

// Drafts that the character keyboard can't type: accents, emoji or long text.
enum DraftText {
    static func parse(_ command: [String:Any]) -> String? {
        guard command["type"] as? String == "computer.text", let text = command["text"] as? String,
              !text.contains("[[skydive"), (1...1500).contains(text.count) else { return nil }
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.filter {
            $0 == "\n" || !CharacterSet.controlCharacters.contains($0)
        }))
        guard !clean.isEmpty else { return nil }
        let typed = clean.utf8.count <= 32 && clean.utf8.allSatisfy { (32...126).contains($0) }
        return typed ? nil : clean
    }

    // Used when iOS refuses the clipboard: readable text without accents.
    static func plain(_ text: String) -> String {
        let folded = text.replacingOccurrences(of:"\n",with:" ")
            .folding(options:.diacriticInsensitive,locale:Locale(identifier:"pt_BR"))
        return String(folded.unicodeScalars.filter { (32...126).contains($0.value) }.map(Character.init))
    }
}

import Foundation

struct BannerLine: Sendable, Equatable {
    let text: String
    // Fractions of the full screen, from the top left.
    let x, y: Double
}

// Finds a notification banner in text recognized at the top of Skydive's own
// screen, and decides what to say. Nothing here touches the network.
struct BannerReader {
    struct Banner: Equatable { let title: String; let body: String }
    private var candidate: Banner?
    private var spoken: [(banner:Banner,time:Double)] = []

    static func parse(_ lines: [BannerLine]) -> Banner? {
        // Skip the status bar and the time label. Banner text sits just right
        // of the app icon and is left aligned; Skydive's header is centered.
        let left = lines.filter { $0.y > 0.045 && (0.1...0.32).contains($0.x) && !isTime($0.text) }.sorted { $0.y < $1.y }
        guard let first = left.first else { return nil }
        let column = left.filter { abs($0.x-first.x) < 0.035 }.map { $0.text.trimmingCharacters(in:.whitespaces) }
        guard column.count >= 2, column[0].count >= 2 else { return nil }
        return Banner(title:column[0],body:column.dropFirst().joined(separator:" "))
    }

    private static func isTime(_ text: String) -> Bool {
        let value = text.lowercased().trimmingCharacters(in:.whitespaces)
        return value == "agora" || value == "now" || value.range(of:#"^(há )?\d+ ?(min|m|h)( atrás| ago)?$"#,options:.regularExpression) != nil
    }

    private static func similar(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased().filter(\.isLetter), b = b.lowercased().filter(\.isLetter)
        return a == b || (min(a.count,b.count) >= 8 && (a.hasPrefix(b.prefix(8)) && b.hasPrefix(a.prefix(8))))
    }

    // Returns speech once per banner, after two matching readings, so a banner
    // that is still sliding in is not read half finished.
    mutating func update(_ lines: [BannerLine], now: Double) -> String? {
        guard let banner = Self.parse(lines) else { self.candidate = nil; return nil }
        defer { self.candidate = banner }
        guard let last = self.candidate, last.title == banner.title, Self.similar(last.body,banner.body) else { return nil }
        spoken.removeAll { now-$0.time > 20 }
        guard !spoken.contains(where:{ $0.banner.title == banner.title && Self.similar($0.banner.body,banner.body) }) else { return nil }
        let again = spoken.contains { $0.banner.title == banner.title }
        spoken.append((banner,now))
        if Self.isCode(banner.title + " " + banner.body) { return "Senhor, chegou um código de \(banner.title). Não vou ler em voz alta." }
        return again ? "Mais uma de \(banner.title): \(banner.body)\(Self.stop(banner.body))" : "Senhor, chegou de \(banner.title): \(banner.body)\(Self.stop(banner.body)) Quer responder?"
    }

    private static func stop(_ text: String) -> String { ".!?…".contains(text.last ?? " ") ? "" : "." }

    private static func isCode(_ text: String) -> Bool {
        let value = text.lowercased()
        return ["código","codigo","code","senha","token"].contains(where:{ value.contains($0) })
            && value.range(of:#"\d[\d \-]{2,}\d"#,options:.regularExpression) != nil
    }
}

import Foundation

// Keeps notifications in order. It says who wrote and asks before anything is
// read, one conversation at a time, and only once nobody is talking.
struct NoticeQueue {
    struct Notice: Equatable { let title: String; var bodies: [String]; var secret = false
        var hasVoice: Bool {
            bodies.contains { body in ["mensagem de voz","áudio","audio","voice message"].contains { body.lowercased().contains($0) } }
        }
    }
    private(set) var waiting: [Notice] = []
    private(set) var offered: Notice?
    private var quietSince = 0.0
    private var talkingSince: Double?
    // Time to answer an announcement, and a breath between two subjects.
    static let answerTime = 12.0, pause = 2.5
    // Sound that never stops is the road, not a person.
    static let noiseTime = 15.0

    mutating func add(_ banner: BannerReader.Banner, secret: Bool) {
        if let i = waiting.firstIndex(where:{ $0.title == banner.title && $0.secret == secret }) {
            waiting[i].bodies = Array((waiting[i].bodies + [banner.body]).suffix(6))
        } else {
            waiting.append(Notice(title:banner.title,bodies:[banner.body],secret:secret))
            if waiting.count > 20 { waiting.removeFirst() }
        }
    }

    // `busy` is a reply playing or the assistant working in another app.
    mutating func next(busy: Bool, talking: Bool, now: Double) -> String? {
        talkingSince = talking ? (talkingSince ?? now) : nil
        let voice = talkingSince.map { now-$0 < Self.noiseTime } ?? false
        if busy || voice { quietSince = now; return nil }
        guard now-quietSince >= (offered == nil || offered?.secret == true ? Self.pause : Self.answerTime) else { return nil }
        offered = nil
        guard !waiting.isEmpty else { return nil }
        let notice = waiting.removeFirst()
        offered = notice
        quietSince = now
        return Self.announcement(notice)
    }

    static func announcement(_ notice: Notice) -> String {
        if notice.secret { return "Senhor, chegou um código de \(notice.title). Não vou ler em voz alta." }
        let count = notice.bodies.count
        let what = count == 1 ? "chegou mensagem" : "chegaram \(count) mensagens"
        var people: [String] = []
        for name in notice.bodies.compactMap(sender) where !people.contains(name) { people.append(name) }
        let source = people.isEmpty ? "de \(notice.title)"
            : people.count > 2 ? "no grupo \(notice.title)"
            : "de \(people.joined(separator:" e ")), no grupo \(notice.title)"
        return "Senhor, \(what) \(source). Quer saber?"
    }

    // Group banners put "Name: message" under the group's name.
    static func sender(_ body: String) -> String? {
        guard let colon = body.firstIndex(of:":"), body[body.index(after:colon)...].first == " " else { return nil }
        let name = body[..<colon].trimmingCharacters(in:CharacterSet(charactersIn:"~ "))
        guard (2...30).contains(name.count), name.split(separator:" ").count <= 4,
              name.first?.isUppercase == true, !name.contains(where:{ ".!?,".contains($0) }) else { return nil }
        return name
    }

    // Shown on Skydive's own screen so the assistant can read it after a yes.
    var card: String? {
        guard let offered, !offered.secret else { return nil }
        return "Aviso atual: \(offered.title)\n" + offered.bodies.joined(separator:"\n")
    }
}

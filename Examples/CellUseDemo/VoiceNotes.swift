import SwiftUI

// Transcripts of received voice notes, made by the user's own computer.
struct VoiceNote: Decodable, Sendable, Equatable {
    let quem, grupo, hora, texto: String

    @MainActor static var available: Bool { !(UserDefaults.standard.string(forKey:ReplySpeaker.serverPreference) ?? "").isEmpty }

    @MainActor static func load() async throws -> [VoiceNote] {
        let settings = UserDefaults.standard
        guard let raw = settings.string(forKey:ReplySpeaker.serverPreference)?.trimmingCharacters(in:.whitespaces),
              let base = URL(string:raw) else { throw URLError(.badURL) }
        var request = URLRequest(url:base.appending(path:"v1/audios"),timeoutInterval:12)
        request.setValue("Bearer " + (settings.string(forKey:ReplySpeaker.serverKeyPreference) ?? ""),forHTTPHeaderField:"Authorization")
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode([VoiceNote].self,from:data)
    }

    // The newest voice note from the conversation a banner announced.
    @MainActor static func matching(_ title: String) async -> String? {
        guard available, let notes = try? await load() else { return nil }
        func plain(_ text: String) -> String { text.lowercased().filter(\.isLetter) }
        let wanted = plain(title)
        guard wanted.count >= 2 else { return nil }
        return notes.first { note in
            [note.quem,note.grupo].map(plain).contains { $0 == wanted || (wanted.count >= 6 && $0.hasPrefix(wanted)) }
        }.map { "Transcrição do áudio de \($0.quem), \($0.hora): \($0.texto)" }
    }
}

struct VoiceNotesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notes: [VoiceNote] = []
    @State private var status = "Buscando os áudios…"

    var body: some View {
        NavigationStack {
            List {
                if !status.isEmpty { Text(status) }
                ForEach(Array(notes.enumerated()),id:\.offset) { _, note in
                    VStack(alignment:.leading,spacing:4) {
                        Text(verbatim:note.quem + (note.grupo.isEmpty ? "" : " em " + note.grupo) + ", " + note.hora).font(.subheadline.bold())
                        Text(verbatim:note.texto).font(.subheadline)
                    }.privacySensitive()
                }
            }
            .navigationTitle("Áudios transcritos")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Fechar") { dismiss() } }
                ToolbarItem(placement:.primaryAction) { Button("Atualizar") { Task { await refresh() } } }
            }
            .task { await refresh() }
        }
    }

    private func refresh() async {
        do {
            notes = try await VoiceNote.load()
            status = notes.isEmpty ? "Nenhum áudio nas últimas 12 horas." : ""
        } catch { status = "O notebook não respondeu." }
    }
}

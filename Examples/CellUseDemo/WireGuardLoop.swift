import CryptoKit
import Foundation
import Security
import SwiftUI
import UIKit

@MainActor enum WireGuardLoop {
    typealias Key = Curve25519.KeyAgreement.PrivateKey
    enum Failure: Error { case storage, bind }
    private static func keys() throws -> (Key,Key) {
        let q: [String:Any] = [
            kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "Skydive") + ".wireguard",
            kSecAttrAccount as String:"loop-v1"
        ]
        var result: CFTypeRef?
        var read = q
        read[kSecReturnData as String] = true
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 64 {
            return (try Key(rawRepresentation:Data(data.prefix(32))), try Key(rawRepresentation:Data(data.suffix(32))))
        }
        guard status == errSecItemNotFound else { throw Failure.storage }
        let server = Key(), client = Key()
        var add = q
        add[kSecValueData as String] = server.rawRepresentation + client.rawRepresentation
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(add as CFDictionary,nil) == errSecSuccess else { throw Failure.storage }
        return (server,client)
    }

    static func start() throws {
        let (server,client) = try keys()
        let code = server.rawRepresentation.base64EncodedString().withCString { s in
            client.publicKey.rawRepresentation.base64EncodedString().withCString { c in sky_emp_start(s,c) }
        }
        guard code == 0 else { throw Failure.bind }
    }
    static func stop() { _ = sky_emp_stop() }

    static func exportURL() throws -> URL {
        let (server,client) = try keys()
        let text = """
        [Interface]
        PrivateKey = \(client.rawRepresentation.base64EncodedString())
        Address = 10.7.0.10/32
        MTU = 1280

        [Peer]
        PublicKey = \(server.publicKey.rawRepresentation.base64EncodedString())
        AllowedIPs = 10.7.0.1/32
        Endpoint = 127.0.0.1:51820
        PersistentKeepalive = 25

        """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("SkyDive.conf")
        try Data(text.utf8).write(to:file,options:[.atomic,.completeFileProtection])
        return file
    }
}

private struct ExportPicker: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting:[url],asCopy:true)
    }
    func updateUIViewController(_ controller:UIDocumentPickerViewController,context:Context) {}
}

private struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct WireGuardExport: View {
    // sheet(item:) hands the file to the picker. With isPresented the first
    // presentation captured a nil URL and showed a blank sheet.
    @State private var file: ExportFile?
    @State private var saved: URL?
    @State private var failed = false
    var body: some View {
        VStack(spacing:8) {
            Button("Export SkyDive.conf") {
                do { let url = try WireGuardLoop.exportURL(); saved = url; file = ExportFile(url:url) }
                catch { failed = true }
            }.buttonStyle(.bordered)
            Text("Save to On My iPhone. Import in WireGuard, then delete the file. It contains a private key.").font(.footnote)
            if failed { Text("Unlock your phone and try exporting again.").foregroundStyle(.red) }
        }.sheet(item:$file,onDismiss:{
            if let saved { try? FileManager.default.removeItem(at:saved) }
            saved = nil
        }) { ExportPicker(url:$0.url) }
    }
}

import CoasterKit
import CoasterRemote
import CryptoKit
import Foundation

enum SharedMailbox {
    static let address: RelayAddress? = {
        guard let u = Bundle.main.url(forResource: "Mailbox", withExtension: "txt"), let text = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        return read(text)
    }()

    static func trace(of a: RelayAddress) -> String { SHA256.hash(data: Data("\(a.host) \(a.password)".utf8)).prefix(4).map { String(format: "%02x", $0) }.joined() }

    static func read(_ text: String) -> RelayAddress? {
        var found: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let i = line.firstIndex(of: "=") else { continue }
            found[line[..<i].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        guard let a = found["address"], let u = found["user"], let p = found["password"], !a.isEmpty, !u.isEmpty, !p.isEmpty, u.utf8.count <= 40, p.utf8.count <= 64 else { return nil }
        return SetupModel.address(a, u, p)
    }
}

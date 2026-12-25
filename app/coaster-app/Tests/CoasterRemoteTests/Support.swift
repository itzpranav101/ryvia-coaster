import CoasterKit
import XCTest
@testable import CoasterRemote

extension Data {
    init(hex: String) {
        self.init()
        var digits = Array(hex.utf8)[...]
        while let a = digits.popFirst(), let b = digits.popFirst() { append(UInt8(String(bytes: [a, b], encoding: .ascii)!, radix: 16)!) }
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

@MainActor
class RelayTestCase: XCTestCase {
    static let weather: ClosedRange<UInt64> = {
        let ends = (ProcessInfo.processInfo.environment["WEATHER"] ?? "6").split(separator: "-").compactMap { UInt64($0) }
        return ends.count == 2 && ends[0] <= ends[1] ? ends[0]...ends[1] : 1...max(1, ends.first ?? 6)
    }()

    func until(_ what: String, limit: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(limit)
        while !condition() {
            guard Date() < end else { return XCTFail("Waited in vain: \(what)", file: file, line: line) }
            try? await Task.sleep(for: .milliseconds(3))
        }
    }

    func pause(_ seconds: TimeInterval) async { try? await Task.sleep(for: .seconds(seconds)) }

    func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-remote-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent(name)
    }
}

import Foundation
#if canImport(UIKit)
import UIKit
#endif

public final class ClockWatch: Sendable {
    private let tokens: Tokens
    private struct Tokens: @unchecked Sendable { var all: [NSObjectProtocol] }

    @MainActor
    public init(_ changed: @escaping @MainActor () -> Void) {
        var names: [Notification.Name] = [.NSSystemClockDidChange, .NSSystemTimeZoneDidChange]
        #if canImport(UIKit) && !os(watchOS)
        names.append(UIApplication.willEnterForegroundNotification)
        #endif
        tokens = Tokens(all: names.map { NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { _ in MainActor.assumeIsolated(changed) } })
    }

    deinit { tokens.all.forEach(NotificationCenter.default.removeObserver) }

    public static func offset() -> TimeInterval {
        Date().timeIntervalSince1970 - TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
    }
}

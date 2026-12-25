import Foundation

public enum LinkState: Equatable, Sendable {
    case idle
    case bluetoothOff
    case unauthorized
    case unsupported
    case scanning
    case connecting
    case connected
    case failed(String)

    public var isConnected: Bool { self == .connected }
}

public enum TransportEvent {
    case state(LinkState)
    case notify(CoasterCharacteristic, Data)
    case rssi(Int)
}

public enum TransportError: Error, LocalizedError, Equatable {
    case notConnected
    case notSupported(String)
    case pairingFailed
    case pairingRemoved
    case other(String)

    public static let overtaken = TransportError.other("The coaster has something else now. It was changed at the coaster or from another device in the meantime.")

    public var errorDescription: String? {
        switch self {
        case .notConnected: return "The coaster isn't connected."
        case .notSupported(let what): return "The coaster doesn't support \(what)."
        case .pairingFailed:
            #if os(iOS)
            return "Pairing didn't complete. Tap Pair when your iPhone asks, then try again. If it keeps failing, open Settings > Bluetooth, tap the info button beside the coaster, tap Forget This Device, and connect again."
            #else
            return "Pairing didn't complete. Click Connect if macOS asks, then try again. If it keeps failing, remove \"Coaster\" in System Settings > Bluetooth and reconnect."
            #endif
        case .pairingRemoved:
            #if os(iOS)
            return "The coaster has forgotten this iPhone. Open Settings > Bluetooth, tap the info button beside the coaster, tap Forget This Device, then come back and tap Try Again."
            #else
            return "The coaster has forgotten this Mac. Remove \"Coaster\" in System Settings > Bluetooth, then click Try Again."
            #endif
        case .other(let message): return message
        }
    }
}

@MainActor
public protocol CoasterTransport: AnyObject {
    var onEvent: ((TransportEvent) -> Void)? { get set }
    var displayName: String { get }
    var isDemo: Bool { get }
    var valuesTakenAt: Date? { get }
    func supports(_ characteristic: CoasterCharacteristic) -> Bool
    func start()
    func stop()
    func read(_ characteristic: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void)
    func write(_ characteristic: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void)
}

extension CoasterTransport {
    public var valuesTakenAt: Date? { nil }
}

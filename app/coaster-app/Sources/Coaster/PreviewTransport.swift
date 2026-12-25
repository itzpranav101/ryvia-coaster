import Foundation
import CoasterKit

@MainActor
final class PreviewTransport: CoasterTransport {
    var onEvent: ((TransportEvent) -> Void)?
    let displayName = "Coaster"
    let isDemo = false

    private var state: LinkState
    var holdsEncryptedWrites = false
    private var settings = CoasterSettings()
    private var status = CoasterStatus()
    private let current: Bool

    init(state: LinkState, drinksToday: Int = 7, current: Bool = true) {
        self.state = state
        self.current = current
        settings.psEmpty = 310
        settings.psBottle = 2680
        status.drinksToday = UInt16(drinksToday)
        status.goal = settings.goalSips
        status.bottleRaw = BottleState.on.rawValue
        status.calibrated = true
        status.prox = 2684
        status.lux = 180
        status.sinceDrinkS = 1260
        status.logCount = 0
    }

    func start() {
        onEvent?(.state(state))
        if state.isConnected {
            onEvent?(.rssi(-58))
            onEvent?(.notify(.status, status.encoded()))
        }
    }

    func supports(_ characteristic: CoasterCharacteristic) -> Bool {
        current || CoasterCharacteristic.required.contains(characteristic)
    }

    func stop() { onEvent?(.state(.idle)) }

    func read(_ characteristic: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) {
        guard state.isConnected else { return completion(.failure(TransportError.notConnected)) }
        switch characteristic {
        case .settings: completion(.success(settings.encoded()))
        case .status: completion(.success(status.encoded()))
        default: completion(.failure(TransportError.notSupported("reading that value")))
        }
    }

    func write(_ characteristic: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        guard state.isConnected else { return completion(TransportError.notConnected) }
        if characteristic.writeNeedsEncryption && holdsEncryptedWrites { return }
        if characteristic == .time, data.count >= 4 {
            status.unixTime = data.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        }
        completion(nil)
    }
}

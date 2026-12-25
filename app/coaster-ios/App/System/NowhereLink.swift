import CoasterKit
import Foundation

final class NowhereLink: CoasterTransport {
    var onEvent: ((TransportEvent) -> Void)?
    let displayName: String
    let isDemo = false
    init(name: String) { displayName = name }
    func supports(_ c: CoasterCharacteristic) -> Bool { false }
    func start() { onEvent?(.state(.scanning)) }
    func stop() { onEvent?(.state(.idle)) }
    func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) { completion(.failure(TransportError.notConnected)) }
    func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) { completion(TransportError.notConnected) }
}

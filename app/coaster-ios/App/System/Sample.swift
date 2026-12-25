import AVFAudio
import CoasterKit
import Foundation

enum Sample {
    private static var player: AVAudioPlayer?
    static func chirp(_ percent: UInt8) {
        guard percent > 0 else { return }
        if player == nil { player = try? AVAudioPlayer(data: wave) }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: .mixWithOthers)
        player?.volume = Float(pow(Double(percent) / 100, 1.5)); player?.currentTime = 0; player?.play()
    }
    static let wave: Data = {
        let rate = 44_100.0, count = Int(rate * 0.12)
        var d = Data("RIFF".utf8)
        func put(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        put(UInt32(36 + count * 2)); d.append(Data("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate) * 2); put(UInt16(2)); put(UInt16(16)); d.append(Data("data".utf8)); put(UInt32(count * 2))
        for i in 0..<count {
            let t = Double(i) / rate, edge = min(1, min(t, 0.12 - t) / 0.006), a = 2 * .pi * 2700 * t
            put(UInt16(bitPattern: Int16((sin(a) + 0.28 * sin(3 * a)) * 0.42 * edge * 32_767)))
        }
        return d
    }()
}

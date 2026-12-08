#if DEBUG
import Foundation

/// Deterministic original PCM fixtures generated only when UI tests explicitly request them.
enum DebugAudioFixtures {
    static func makeSources() throws -> [URL] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhanAnhKhoi-Fixtures-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try [("Test Tone One", 440.0), ("Test Tone Two", 660.0)].map { title, frequency in
            let url = directory.appendingPathComponent(title).appendingPathExtension("wav")
            let sampleRate: UInt32 = 8_000
            let sampleCount = Int(sampleRate) * 60
            let byteCount = UInt32(sampleCount * 2)
            var data = Data()
            func text(_ value: String) { data.append(contentsOf: value.utf8) }
            func u32(_ value: UInt32) {
                var little = value.littleEndian
                withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
            }
            func u16(_ value: UInt16) {
                var little = value.littleEndian
                withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
            }
            text("RIFF"); u32(36 + byteCount); text("WAVEfmt "); u32(16)
            u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
            text("data"); u32(byteCount)
            for sample in 0..<sampleCount {
                let value = Int16((sin(2 * Double.pi * frequency * Double(sample) / Double(sampleRate)) * 1_000).rounded())
                u16(UInt16(bitPattern: value))
            }
            try data.write(to: url, options: .atomic)
            return url
        }
    }
}
#endif

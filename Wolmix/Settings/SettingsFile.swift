import Foundation

/// All disk commits run on one serial queue, including the termination barrier.
nonisolated struct SettingsFile: Sendable {
    let url: URL
    var backup: URL { url.deletingPathExtension().appendingPathExtension("backup.json") }
    enum Failure: Error { case newerSchema(Int) }

    func decode(_ data: Data) throws -> SettingsManager.Settings {
        struct Header: Decodable { let schemaVersion: Int?; let version: Int? }
        let header = try JSONDecoder().decode(Header.self, from: data)
        if let schema = header.schemaVersion, schema > 1 { throw Failure.newerSchema(schema) }
        if let version = header.version, version > 12 { throw Failure.newerSchema(version) }
        return try JSONDecoder().decode(SettingsManager.Settings.self, from: data)
    }

    func load() throws -> SettingsManager.Settings {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let bytes = try Data(contentsOf: url)
            do { return try decode(bytes) }
            catch is DecodingError {
                let damaged = url.deletingPathExtension().appendingPathExtension("corrupt-\(UUID()).json")
                try fm.moveItem(at: url, to: damaged)
            }
        }
        guard fm.fileExists(atPath: backup.path) else { return .init() }
        let bytes = try Data(contentsOf: backup)
        let recovered = try decode(bytes)
        try bytes.write(to: url, options: .atomic)
        return recovered
    }

    func write(_ value: SettingsManager.Settings) throws {
        let data = try JSONEncoder().encode(value)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            let previous = try Data(contentsOf: url)
            _ = try decode(previous)
            if previous == data { return }
            try previous.write(to: backup, options: .atomic)
        }
        try data.write(to: url, options: .atomic)
    }
}

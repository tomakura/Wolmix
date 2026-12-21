import Foundation
import Testing
@testable import Wolmix

@Suite @MainActor struct SettingsFileTests {
    @Test func recoverPreviousCommit() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = SettingsFile(url: dir.appendingPathComponent("settings.json"))
        let store = SettingsManager(directory: dir)
        store.setVolume(for: "chrome", to: 0.7)
        store.flushSync()
        store.setVolume(for: "chrome", to: 0.4)
        store.flushSync()
        try Data("{".utf8).write(to: file.url)
        #expect(try file.load().appVolumes["chrome"] == 0.7)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.contains("corrupt-") })
    }

    @Test func futureVersionIsReadOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        let bytes = Data(#"{"schemaVersion":100,"book":"unknown"}"#.utf8)
        try bytes.write(to: url)
        let store = SettingsManager(directory: dir)
        #expect(store.storageError != nil)
        store.flushSync()
        #expect(try Data(contentsOf: url) == bytes)
    }
}

extension SettingsFileTests {
    @Test func neverPersistTemporaryAppIdentity() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.selectMix("speaker"))
        store.setVolume(for: "session:82:2", to: 0.3)
        store.setMute(for: "name:Unknown", to: true)
        store.setDeviceRouting(for: "session:82:2", deviceUID: "USB")
        store.setVolume(for: "executable:/usr/bin/sample", to: 0.6)
        let archive = try #require(store.currentArchive())
        let copy = try MixArchive.read(archive.encode())
        #expect(copy.mix.volumes == ["executable:/usr/bin/sample": 0.6])
        #expect(copy.mix.mutes.isEmpty)
        store.flushSync()
        #expect(store.getVolume(for: "session:82:2") == 0.3)
        let restored = SettingsManager(directory: dir)
        #expect(restored.liveMix == copy.mix)
        #expect(restored.getDeviceRouting(for: "session:82:2") == nil)
    }
}

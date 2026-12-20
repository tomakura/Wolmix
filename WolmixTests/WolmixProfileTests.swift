import Foundation
import Testing
@testable import Wolmix

@MainActor
struct WolmixProfileTests {
    @Test func restoreAfterRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.selectMix("builtin"))
        store.setVolume(for: "chrome", to: 0.7)
        store.setDeviceRouting(for: "pinned", deviceUID: "usb")
        store.setVolume(for: "pinned", to: 0.3)
        #expect(store.selectMix("usb"))
        #expect(store.getVolume(for: "chrome") == nil)
        #expect(store.getVolume(for: "pinned") == 0.3)
        store.setVolume(for: "chrome", to: 0.4)
        let first = try #require(store.mixBook.selected["usb"])
        let speaker = try #require(store.duplicateMix("Speaker"))
        #expect(store.selectMix("usb", id: speaker))
        store.setVolume(for: "chrome", to: 0.6)
        store.flushSync()
        let restored = SettingsManager(directory: dir)
        #expect(restored.getVolume(for: "chrome") == 0.6)
        #expect(restored.selectMix("builtin"))
        #expect(restored.getVolume(for: "chrome") == 0.7)
        #expect(restored.selectMix("usb", id: first))
        #expect(restored.getVolume(for: "chrome") == 0.4)
    }
}

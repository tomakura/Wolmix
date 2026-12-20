import Foundation
import Testing
@testable import Wolmix

@MainActor
struct MixGraphTests {
    @Test func independentFeedsAndMaster() {
        let left = MixStrip(rate: 48000, master: false)
        let right = MixStrip(rate: 48000, master: false)
        let master = MixStrip(rate: 48000, master: true)
        var profile = AutoEQProfile.manualDefault
        profile.filters = [.init(type: .peaking, frequency: 1000, gainDB: 6, q: 2)]
        left.update(gain: 0.5, bypassed: false, profile: profile, plugins: [])
        right.update(gain: 0.5, bypassed: false, profile: nil, plugins: [])
        master.update(gain: 1, bypassed: false, profile: nil, plugins: [])
        let tone = (0..<8192).map { Float(sin(2 * Double.pi * Double($0 / 2) / 48)) }
        var a = tone, b = tone
        left.render(&a, frames: 4096)
        right.render(&b, frames: 4096)
        #expect(abs(a.suffix(2048).max()! - 0.99763) < 0.001)
        #expect(b.suffix(2048).max() == 0.5)
        var sum = zip(a, b).map(+)
        master.render(&sum, frames: 4096)
        #expect(sum.max()! <= 1 && sum.max()! > 0.95)
        left.update(gain: 0, bypassed: true, profile: profile, plugins: [])
        left.render(&a, frames: 4096)
        #expect(a.allSatisfy { $0 == 0 })
        #expect(right.level == 0.5)
        right.update(gain: 0.25, bypassed: true, profile: profile, plugins: [])
        b = tone
        right.render(&b, frames: 4096)
        #expect(b.suffix(2048).max() == 0.25)
    }

    @Test func compensatedImpulseAcrossBlocks() {
        let strip = MixStrip(rate: 48000, master: false)
        strip.update(gain: 1, bypassed: false, profile: nil, plugins: [])
        strip.compensate(1024)
        var samples = [Float](repeating: 0, count: 1024)
        samples[0] = 0.6
        strip.render(&samples, frames: 512)
        #expect(samples[0] == 0)
        strip.render(&samples, frames: 512)
        #expect(samples[0] == 0)
        strip.render(&samples, frames: 512)
        #expect(samples[0] == 0.6)
    }

    @Test func staleEventAndDeviceOptIn() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.settings.restoredHardwareVolumes.isEmpty)
        #expect(store.selectMix("A"))
        let id = try #require(store.mixBook.selected["A"])
        store.rememberHardwareVolume(0.3, uid: "A")
        store.editMix("A", id: id) {
            $0.outputGainDB = -8
            $0.outputMuted = true
            $0.appManual = ["one": .manualDefault]
            $0.outputEffects = [PluginSlot(format: "AU", identifier: "missing", name: "Plugin", state: Data([1,2]))]
        }
        #expect(store.selectMix("B"))
        store.editMix("A", id: id) { $0.outputGainDB = 20 }
        #expect(store.liveMix.outputGainDB == nil)
        let loaded = SettingsManager(directory: dir)
        #expect(loaded.settings.restoredHardwareVolumes == ["A": 0.3])
        let a = loaded.snapshot(for: "A")
        #expect(a.outputGainDB == -8 && a.outputMuted == true)
        #expect(a.appManual?["one"] == .manualDefault)
        #expect(a.outputEffects?.first?.state == Data([1,2]))
    }
}

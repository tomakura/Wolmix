import Foundation
import Testing
@testable import Wolmix

@MainActor
struct WolmixProfileTests {
    @Test func rapidEditsAndSwitches() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        var times = [UInt64]()
        var expected = [String: Float]()
        for i in 0..<100 {
            let uid = i.isMultiple(of: 2) ? "builtin" : "usb"
            let start = DispatchTime.now().uptimeNanoseconds
            let selected = store.selectMix(uid)
            times.append(DispatchTime.now().uptimeNanoseconds - start)
            #expect(selected)
            for step in 0..<10 {
                let volume = Float(i * 10 + step) / 1000
                store.setVolume(for: "chrome", to: volume)
                expected[uid] = volume
            }
        }
        store.flushSync()
        let restored = SettingsManager(directory: dir)
        for (uid, volume) in expected {
            #expect(restored.snapshot(for: uid).volumes["chrome"] == volume)
        }
        times.sort()
        let stats = "100 switches (ns) median=\(times[49]) p95=\(times[94]) max=\(times[99])"
        Attachment.record(Data(stats.utf8), named: "switches.txt")
    }

    @Test func restoreAfterRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.selectMix("builtin"))
        store.setVolume(for: "chrome", to: 0.7)
        store.setBoost(for: "chrome", to: .x4)
        // Routing to "usb" freezes "usb"'s initial profile with chrome=0.7 (no boost).
        store.setDeviceRouting(for: "pinned", deviceUID: "usb")
        // Editing "pinned" on "builtin" afterwards must NOT bleed into "usb".
        store.setVolume(for: "pinned", to: 0.3)
        store.setMute(for: "pinned", to: true)
        #expect(store.selectMix("usb"))
        #expect(store.getVolume(for: "chrome") == 0.7)
        #expect(store.getVolume(for: "pinned") == nil)
        #expect(store.getMute(for: "pinned") == nil)
        #expect(store.getBoost(for: "chrome") == nil)
        #expect(store.snapshot(for: "builtin").volumes["pinned"] == 0.3)
        #expect(store.snapshot(for: "builtin").mutes["pinned"] == true)
        #expect(store.getDeviceRouting(for: "pinned") == "usb")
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
        #expect(restored.getBoost(for: "chrome") == .x4)
        #expect(restored.selectMix("usb", id: first))
        #expect(restored.getVolume(for: "chrome") == 0.4)
    }

    @Test func firstTimeOutputSafetyBeforeAndAfterSelect() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.selectMix("speaker"))
        let speakerID = try #require(store.mixBook.selected["speaker"])
        store.setVolume(for: "music", to: 0.25)
        store.setMute(for: "call", to: true)
        store.setBoost(for: "music", to: .x3)
        store.setEQSettings(EQSettings(bandGains: [4, 0, 0, 0, 0, 0, 0, 0, 0, 0], isEnabled: true), for: "music")
        store.editMix("speaker", id: speakerID) {
            $0.outputGainDB = -9
            $0.outputMuted = true
            $0.manual = .manualDefault
            $0.manualEnabled = true
        }
        // First routing to an unregistered output freezes its initial snapshot once (safe volume/mute, no boost/EQ/gain).
        store.setDeviceRouting(for: "music", deviceUID: "dac")
        let dacInitial = store.snapshot(for: "dac")
        #expect(dacInitial.volumes["music"] == 0.25)
        #expect(dacInitial.mutes["call"] == true)
        #expect(dacInitial.boosts.isEmpty)
        #expect(dacInitial.curves.isEmpty)
        #expect(dacInitial.outputGainDB == nil)
        #expect(dacInitial.outputMuted == nil)
        #expect(!dacInitial.manualEnabled)

        // Switching to another output and raising music to 100%/unmuted must NOT alter dac's frozen snapshot!
        #expect(store.selectMix("headphones"))
        #expect(store.recentlyInitializedMixUID == "headphones")
        #expect(store.getVolume(for: "music") == 0.25)
        #expect(store.getMute(for: "call") == true)
        #expect(store.getBoost(for: "music") == nil)
        #expect(store.settings.appEQSettings["music"] == nil)
        #expect(store.getEQSettings(for: "music") == EQSettings())
        #expect(store.liveMix.outputGainDB == nil)
        #expect(store.liveMix.outputMuted == nil)

        store.setVolume(for: "music", to: 1.0)
        store.setMute(for: "call", to: false)
        #expect(store.snapshot(for: "dac").volumes["music"] == 0.25)
        #expect(store.snapshot(for: "dac").mutes["call"] == true)

        store.dismissRecentlyInitializedMixNotice()
        #expect(store.recentlyInitializedMixUID == nil)

        // Editing headphones never alters speaker, and returning to existing speaker does not re-notify.
        store.setVolume(for: "music", to: 0.5)
        #expect(store.selectMix("speaker"))
        #expect(store.recentlyInitializedMixUID == nil)
        #expect(store.getVolume(for: "music") == 0.25)
        #expect(store.getBoost(for: "music") == .x3)
        #expect(store.liveMix.outputGainDB == -9)

        // Selecting "dac" (which was initialized earlier via setDeviceRouting) still shows the one-time carry-over notice.
        #expect(store.selectMix("dac"))
        #expect(store.recentlyInitializedMixUID == "dac")
        #expect(store.selectMix("speaker"))
        #expect(store.selectMix("dac"))
        #expect(store.recentlyInitializedMixUID == nil)
    }

    @Test func inactiveAppUsesConfiguredDefaultNewAppVolume() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        store.appSettings.defaultNewAppVolume = VolumeMapping.sliderToGain(0.5)
        let coordinator = AppListCoordinator(settingsManager: store)
        #expect(abs(coordinator.getVolumeForInactive(identifier: "com.example.App") - 0.25) < 1e-6)
    }

    @Test func manageAndTransferProfiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        #expect(store.selectMix("old"))
        let original = try #require(store.mixBook.selected["old"])
        #expect(!store.removeInactiveMix(original))
        store.setVolume(for: "music", to: 0.4)
        let data = try #require(store.currentArchive()).encode()
        let blank = try #require(store.addMix("Blank"))
        #expect(store.selectMix("old", id: blank))
        #expect(store.getVolume(for: "music") == nil)
        #expect(!store.renameMix(blank, to: " default "))
        #expect(store.renameMix(blank, to: " Quiet "))
        #expect(store.mixBook.active("old")?.name == "Quiet")
        #expect(store.selectMix("new"))
        let source = try #require(store.mixBook.devices["old"]?.first)
        let copy = try #require(store.addMix("Copy", snapshot: source.mix))
        #expect(copy != original)
        #expect(store.selectMix("new", id: copy))
        #expect(store.getVolume(for: "music") == 0.4)
        store.setVolume(for: "music", to: 0.9)
        let archive = try MixArchive.read(data)
        let imported = try #require(store.addMix("Imported", snapshot: archive.mix))
        #expect(store.selectMix("new", id: imported))
        #expect(store.removeInactiveMix(copy))
        let restored = SettingsManager(directory: dir)
        #expect(restored.getVolume(for: "music") == 0.4)
        #expect(restored.mixBook.devices["new"]?.contains { $0.id == copy } == false)
        #expect(restored.mixBook.devices["old"]?.first?.mix.volumes["music"] == 0.4)
    }

    @Test func transferExtendedManualEQ() throws {
        let band = AutoEQFilter(type: .peaking, frequency: 1000, gainDB: -1, q: 1)
        let manual = AutoEQProfile(id: "manual", name: "Manual", source: .imported, preampDB: 3,
                                   filters: Array(repeating: band, count: 13))
        let archive = MixArchive(name: "Studio", mix: MixSnapshot(manual: manual, manualEnabled: true))
        let decoded = try MixArchive.read(archive.encode())
        #expect(decoded.mix == archive.mix)
    }

    @Test func rejectInvalidArchive() throws {
        var archive = MixArchive(name: "Test", mix: MixSnapshot())
        archive.version = 2
        #expect(throws: CocoaError.self) { try MixArchive.read(archive.encode()) }
        let loud = MixArchive(name: "Test", mix: MixSnapshot(volumes: ["music": 99]))
        #expect(throws: CocoaError.self) { try MixArchive.read(loud.encode()) }
    }
}

extension WolmixProfileTests {
    @Test func independentPluginEditorsAndTransfer() throws {
        let plugin = PluginSlot(format: "VST3", identifier: "test", name: "Sample", state: Data([42]))
        var mix = MixSnapshot(manual: .manualDefault, manualEnabled: true)
        mix.outputEffects = [plugin]
        mix.appEffects = ["chrome": [plugin]]
        let archive = try MixArchive.read(MixArchive(name: "Test", mix: mix).encode())
        var book = MixBook()
        _ = book.switchTo("A", live: mix, initial: mix)
        let copiedID = book.duplicate("B", live: archive.mix)
        let clone = try #require(copiedID)
        let copy = try #require(book.devices["A"]?.first { $0.id == clone }?.mix)
        let output = try #require(copy.outputEffects?.first)
        let app = try #require(copy.appEffects?["chrome"]?.first)
        #expect(output.id != plugin.id && app.id != output.id)
        #expect(output.state == plugin.state && app.state == plugin.state)
        mix.appManual = ["chrome": AutoEQProfile(id: "x", name: "x", source: .imported, preampDB: 80, filters: [])]
        #expect(throws: CocoaError.self) { try MixArchive.read(MixArchive(name: "Bad", mix: mix).encode()) }
    }
}

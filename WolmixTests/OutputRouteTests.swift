import AppKit
import Testing
@testable import Wolmix

@MainActor
struct OutputRouteTests {
    @MainActor
    private final class Fixture {
        let devices = MockAudioDeviceMonitor()
        let settings = SettingsManager(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let app = AudioApp(id: 4242, processObjectIDs: [], name: "Player", icon: NSImage(), bundleID: "test.player")
        let speakers = AudioDevice(id: 1, uid: "speakers", name: "Speakers", icon: nil, supportsAutoEQ: false)
        let usb = AudioDevice(id: 2, uid: "usb", name: "USB", icon: nil, supportsAutoEQ: false)
        var tap: RecordingProcessTapController?
        var engine: AudioEngine!

        init(connected: Bool) {
            settings.appSettings.showDeviceDisconnectAlerts = false
            settings.setDeviceRouting(for: app.persistenceIdentifier, deviceUID: usb.uid)
            devices.addOutputDevice(speakers)
            if connected { devices.addOutputDevice(usb) }
            let volume = MockDeviceVolumeProviding(deviceMonitor: devices)
            volume.defaultDeviceUID = speakers.uid
            let processes = StubProcessMonitor()
            processes.activeApps = [app]
            let permission = AudioRecordingPermission()
            permission.status = .authorized
            engine = AudioEngine(permission: permission, settingsManager: settings,
                autoEQProfileManager: AutoEQProfileManager(), deviceProvider: devices,
                processMonitor: processes, deviceVolumeMonitor: volume,
                tapFactory: { [weak self] app, outputs, _ in
                    let tap = RecordingProcessTapController(app: app, deviceUIDs: outputs)
                    self?.tap = tap
                    return tap
                }, isAlive: { [weak devices] id in devices?.outputDevices.contains { $0.id == id } == true },
                startMonitorsAutomatically: false)
        }
    }

    @Test func legacySettingsWaitSilently() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.allowsOutputFallback)
        var enabled = old
        enabled.allowsOutputFallback = true
        let saved = try JSONEncoder().encode(enabled)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).allowsOutputFallback)
    }

    @Test func unavailableAtLaunch() throws {
        let f = Fixture(connected: false)
        f.engine.applyPersistedSettings()
        let tap = try #require(f.tap)
        #expect(tap.isMuted)
        f.engine.setMute(for: f.app, to: false)
        #expect(tap.isMuted)
        f.engine.setOutputFallback(true)
        #expect(!tap.isMuted)
        f.engine.setOutputFallback(false)
        #expect(tap.isMuted)
        #expect(f.settings.getDeviceRouting(for: f.app.persistenceIdentifier) == "usb")
        f.engine.setDevice(for: f.app, deviceUID: nil)
        #expect(!tap.isMuted)
    }

    @Test(arguments: [false, true])
    func reconnect(allowFallback: Bool) async throws {
        let f = Fixture(connected: true)
        f.engine.setOutputFallback(allowFallback)
        f.engine.applyPersistedSettings()
        let tap = try #require(f.tap)
        #expect(tap.currentDeviceUID == "usb")
        f.devices.outputDevices = [f.speakers]
        f.devices.onDeviceDisconnected?("usb", "USB")
        for _ in 0..<100 where tap.currentDeviceUID != "speakers" { await Task.yield() }
        #expect(tap.currentDeviceUID == "speakers")
        #expect(tap.isMuted == !allowFallback)
        f.devices.addOutputDevice(f.usb)
        f.devices.onDeviceConnected?("usb", "USB")
        for _ in 0..<100 where tap.currentDeviceUID != "usb" { await Task.yield() }
        #expect(tap.currentDeviceUID == "usb")
        #expect(!tap.isMuted)
        #expect(!f.engine.isFollowingDefault(for: f.app))
    }

    @Test func wakeWithAllFixedOutputsMissingWaitsForTheFirstReturn() async throws {
        let f = Fixture(connected: true)
        let key = f.app.persistenceIdentifier
        f.settings.setDeviceSelectionMode(for: key, to: .multi)
        f.settings.setSelectedDeviceUIDs(for: key, to: ["usb", "other"])
        f.engine.applyPersistedSettings()
        let tap = try #require(f.tap)
        #expect(!tap.isMuted)
        f.devices.outputDevices = [f.speakers]
        f.engine.restoreOutputRoutesAfterWake()
        #expect(tap.isMuted)
        for _ in 0..<100 where tap.currentDeviceUID != "speakers" { await Task.yield() }
        #expect(tap.currentDeviceUID == "speakers")
        #expect(tap.isMuted)
        f.devices.addOutputDevice(f.usb)
        f.engine.restoreOutputRoutesAfterWake()
        for _ in 0..<100 where tap.currentDeviceUID != "usb" { await Task.yield() }
        #expect(tap.currentDeviceUIDs == ["usb"])
        #expect(!tap.isMuted)
        #expect(f.settings.getSelectedDeviceUIDs(for: key) == ["usb", "other"])
    }

    @Test func wakeRestoresMultiOutputWithoutChangingSelectionOrMute() async throws {
        let f = Fixture(connected: false)
        let key = f.app.persistenceIdentifier
        f.settings.setDeviceSelectionMode(for: key, to: .multi)
        f.settings.setSelectedDeviceUIDs(for: key, to: ["usb", "speakers"])
        f.engine.applyPersistedSettings()
        let tap = try #require(f.tap)
        #expect(tap.currentDeviceUIDs == ["speakers"])
        f.engine.setMute(for: f.app, to: true)
        f.devices.addOutputDevice(f.usb)
        f.engine.restoreOutputRoutesAfterWake()
        for _ in 0..<100 where tap.currentDeviceUIDs.count != 2 { await Task.yield() }
        #expect(tap.currentDeviceUIDs == ["speakers", "usb"])
        #expect(tap.isMuted)
        #expect(f.settings.getSelectedDeviceUIDs(for: key) == ["usb", "speakers"])
    }
}

extension OutputRouteTests {
    @Test(arguments: [false, true])
    func emptySelectionStaysSilent(allowFallback: Bool) async throws {
        let f = Fixture(connected: true)
        let key = f.app.persistenceIdentifier
        f.settings.setDeviceSelectionMode(for: key, to: .multi)
        f.settings.setSelectedDeviceUIDs(for: key, to: ["usb"])
        f.engine.setOutputFallback(allowFallback)
        f.engine.applyPersistedSettings()
        let tap = try #require(f.tap)
        #expect(!tap.isMuted)
        f.engine.setSelectedDeviceUIDs(for: f.app, to: [])
        #expect(tap.isMuted)
        #expect(f.engine.shouldSilence(f.app, on: ["usb"]))
        f.engine.restoreOutputRoutesAfterWake()
        await Task.yield()
        #expect(tap.isMuted)
    }
}

import AudioToolbox
import SwiftUI
import Testing
@testable import Wolmix

@MainActor
struct MixControlsTests {
    private nonisolated final class WheelEvent: NSEvent, @unchecked Sendable {
        var position = CGPoint.zero
        var delta: CGFloat = 1
        override var locationInWindow: NSPoint { position }
        override var scrollingDeltaY: CGFloat { delta }
        override var hasPreciseScrollingDeltas: Bool { false }
    }

    @Test func processingOrderAndDisabledStages() {
        var mix = MixSnapshot()
        mix.appManual = ["music": .manualDefault]
        mix.manualEnabled = true
        mix.manual = .manualDefault
        mix.appEffects = ["music": [PluginSlot(format: "AU", identifier: "1", name: "Echo"),
                                    PluginSlot(format: "AU", identifier: "2", name: "Delay", bypassed: true)]]
        mix.outputEffects = [PluginSlot(format: "AU", identifier: "3", name: "Limiter")]
        let output = mix.processingStages(appKey: "", normalize: true, compensate: true)
        #expect(output.count == 2 && output.last == "Limiter")
        let app = mix.processingStages(appKey: "music", normalize: false, compensate: false)
        #expect(app.count == 5 && app[1] == "Echo" && app.suffix(2).elementsEqual(output))
        mix.disabledManualApps = ["music"]
        #expect(mix.processingStages(appKey: "music", normalize: false, compensate: false).first == "Echo")
    }

    @Test func graphPointerEvents() throws {
        let surface = PlotInput.Surface(frame: NSRect(x: 0, y: 0, width: 540, height: 200))
        let window = NSWindow(contentRect: surface.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = surface
        var eq = AutoEQProfile.manualDefault
        eq.filters = [.init(type: .peaking, frequency: 1000, gainDB: 0, q: 1)]
        let plot = EQPlot(profile: eq, rate: 48000)
        var selected: Int?
        var edited: AutoEQFilter?
        var added: AutoEQFilter?
        surface.input = PlotInput(plot: plot, selected: 0, select: { selected = $0 },
                                  update: { _, band in edited = band }, add: { added = $0 })
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: surface.convert(p, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        }
        let center = plot.point(eq.filters[0], surface.bounds.size)
        surface.mouseDown(with: try mouse(.leftMouseDown, center))
        #expect(selected == 0)
        let target = CGPoint(x: 180, y: 50)
        surface.mouseDragged(with: try mouse(.leftMouseDragged, target))
        surface.mouseUp(with: try mouse(.leftMouseUp, target))
        #expect(abs((edited?.frequency ?? 0) - 200) < 0.01)
        #expect(edited?.gainDB == 12)
        surface.mouseDown(with: try mouse(.leftMouseDown, target, clicks: 2))
        #expect(added == edited)
        let wheel = WheelEvent()
        wheel.position = surface.convert(center, to: nil)
        surface.scrollWheel(with: wheel)
        #expect((edited?.q ?? 0) > 1)
        wheel.delta = -100
        surface.scrollWheel(with: wheel)
        #expect(edited?.q == 0.1)
        wheel.delta = 100
        surface.scrollWheel(with: wheel)
        #expect(edited?.q == 20)
    }

    /// Exercise AppKit layout using actual output names. No process monitoring,
    /// record access, visible windows, volume writes or system route changes.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOLMIX_LAYOUT_CHECK"] == "1"))
    func layoutAndIndependentSelection() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let devices = AudioDeviceMonitor()
        devices.refresh()
        defer { devices.stop() }
        let store = SettingsManager(directory: dir)
        let engine = AudioEngine(permission: AudioRecordingPermission(), settingsManager: store,
                                 autoEQProfileManager: AutoEQProfileManager(), deviceProvider: devices,
                                 startMonitorsAutomatically: false)
        let original = try AudioObjectID.readDefaultOutputDevice()
        engine.deviceVolumeMonitor.refreshOutputDeviceStates()
        let outputs = devices.outputDevices
        #expect(!outputs.isEmpty)
        for device in outputs {
            engine.activateMix(device.uid)
            let profile = try #require(store.mixBook.active(device.uid))
            var eq = AutoEQProfile.manualDefault
            eq.preampDB = -3
            eq.filters = [
                .init(type: .peaking, frequency: 420, gainDB: -5, q: 1.4),
                .init(type: .highPass, frequency: 32, gainDB: 0, q: 0.7),
                .init(type: .lowShelf, frequency: 110, gainDB: 6, q: 0.7),
                .init(type: .notch, frequency: 1800, gainDB: 0, q: 6),
                .init(type: .highShelf, frequency: 5600, gainDB: 4, q: 0.7),
                .init(type: .lowPass, frequency: 16000, gainDB: 0, q: 0.7)
            ]
            store.editMix(device.uid, id: profile.id) { mix in
                mix.outputGainDB = -6
                mix.manual = eq
                mix.manualEnabled = true
            }
            for language in ["en", "ja"] {
                let controls = MixControls(engine: engine, device: device, slot: profile)
                    .environment(\.locale, Locale(identifier: language))
                    .padding(12).frame(width: 470)
                    .background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: controls)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 120),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .aqua)
                window.contentView = host
                let size = host.fittingSize
                #expect(size.height > 50 && size.height < 180)
                #expect(size.width == 470)
                window.setContentSize(size)
                host.frame.size = size
                host.layoutSubtreeIfNeeded()
                if device.id == original {
                    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let png = try #require(bitmap.representation(using: .png, properties: [:]))
                    Attachment.record(png, named: "Controls-\(language).png")
                    let editor = NSHostingView(rootView: MixEditor(engine: engine)
                        .environment(\.locale, Locale(identifier: language))
                        .frame(width: 940, height: 760)
                        .background(Color(nsColor: .windowBackgroundColor)))
                    window.contentView = editor
                    window.setContentSize(NSSize(width: 940, height: 760))
                    editor.layoutSubtreeIfNeeded()
                    let view = try #require(editor.bitmapImageRepForCachingDisplay(in: editor.bounds))
                    editor.cacheDisplay(in: editor.bounds, to: view)
                    let image = try #require(view.representation(using: .png, properties: [:]))
                    Attachment.record(image, named: "Editor-\(language).png")
                }
            }
        }
        let acc = AccessibilityPermissionService()
        let status = MediaKeyStatus()
        let visibility = PopupVisibilityService()
        let hud = HUDWindowController(settingsManager: store, mediaKeyStatus: status, popupVisibility: visibility)
        let keys = MediaKeyMonitor(decoder: IOKitMediaKeyDecoder(), audioEngine: engine, settingsManager: store, accessibility: acc, hudController: hud, popupVisibility: visibility, mediaKeyStatus: status)
        let registry = ShortcutsRegistry(settings: store, popupController: MenuBarPopupController(), resolver: TargetAppResolver(ownBundleID: "jp.tomakura.Wolmix"), audioEngine: engine, hud: hud)
        let monitor = try #require(engine.deviceVolumeMonitor as? DeviceVolumeMonitor)
        monitor.refreshDefaultDevice()
        func capture<V: View>(_ view: V, _ name: String, _ w: CGFloat, _ h: CGFloat, light: Bool = false, language: String = "ja") async throws {
            let content = view.environment(\.locale, Locale(identifier: language))
                .environment(\.colorScheme, light ? .light : .dark)
                .frame(width: w, height: h, alignment: .top)
                .background(Color(white: 0.13))
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(160))
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            Attachment.record(data, named: "UI-\(name).png")
        }
        if let device = outputs.first(where: { $0.id == original }) {
            engine.activateMix(device.uid)
            // Presentation-only state. The actual engine never starts capture or observes this instance.
            let displayPermission = AudioRecordingPermission()
            displayPermission.status = .authorized
            let examples = [("com.apple.Music", "Music", 0.4), ("com.apple.QuickTimePlayerX", "QuickTime Player", 0.6),
                            ("com.apple.Safari", "Safari", 0.7)]
            for (id, name, level) in examples {
                store.pinApp(id, info: PinnedAppInfo(persistenceIdentifier: id, displayName: name, bundleID: id))
                store.setVolume(for: id, to: VolumeMapping.sliderToGain(level))
            }
            let rows = VStack(spacing: 0) {
                ForEach(examples.indices, id: \.self) { i in
                    let (id, name, level) = examples[i]
                    let app = AudioApp(id: pid_t(i + 1), processObjectIDs: [], name: name,
                                       icon: DisplayableApp.loadIcon(bundleID: id), bundleID: id)
                    let gain = VolumeMapping.sliderToGain(level)
                    AppRow(app: app, volume: gain, devices: outputs, selectedDeviceUID: device.uid, defaultDeviceUID: device.uid,
                           meter: Self.testSignal(gain: gain, index: i),
                           onVolumeChange: { _ in }, onMuteChange: { _ in }, onDeviceSelected: { _ in })
                }
            }.padding(12)
            try await capture(rows, "meters", 510, 220)
            let welcome = AudioRecordingPermission()
            welcome.status = .unknown
            try await capture(PermissionBannerView(permission: welcome).padding(), "permission", 510, 170)
            for devicesTab in [false, true] {
                let popup = MenuBarPopupView(audioEngine: engine, deviceVolumeMonitor: monitor,
                    permission: displayPermission, accessibility: acc, mediaKeyStatus: status,
                    popupVisibility: visibility, hudController: hud, mediaKeyMonitor: keys, showDevices: devicesTab)
                try await capture(popup, devicesTab ? "devices" : "popup", store.appSettings.popupSize.dimensions.width, devicesTab ? 430 : 490)
            }
            // Capture EarTrumpet-style all-outputs list view
            store.appSettings.popupShowAllOutputs = true
            let allOutputsPopup = MenuBarPopupView(audioEngine: engine, deviceVolumeMonitor: monitor,
                permission: displayPermission, accessibility: acc, mediaKeyStatus: status,
                popupVisibility: visibility, hudController: hud, mediaKeyMonitor: keys)
            try await capture(allOutputsPopup, "popup-all-outputs", store.appSettings.popupSize.dimensions.width, 520)
            store.appSettings.popupShowAllOutputs = false
            let initialSize = store.appSettings.popupSize
            store.appSettings.popupSize = .compact
            let compact = MenuBarPopupView(audioEngine: engine, deviceVolumeMonitor: monitor,
                permission: displayPermission, accessibility: acc, mediaKeyStatus: status,
                popupVisibility: visibility, hudController: hud, mediaKeyMonitor: keys)
            try await capture(compact, "compact", 470, 446, language: "en")
            store.appSettings.popupSize = initialSize
            // Capture warning/active states: Mix Mute ON, EQ active dot, disconnected fixed output, mismatch warning
            if let activeProfile = store.mixBook.active(device.uid) {
                store.rememberDeviceName("USB DAC", for: "offline-usb-dac")
                store.setDeviceRouting(for: "com.apple.Music", deviceUID: "offline-usb-dac")
                if let other = outputs.first(where: { $0.uid != device.uid }) {
                    store.setDeviceRouting(for: "com.apple.Safari", deviceUID: other.uid)
                }
                store.setEQSettings(EQSettings(bandGains: [3, 0, 0, 0, 0, 0, 0, 0, 0, 0], isEnabled: true), for: "com.apple.QuickTimePlayerX")
                store.editMix(device.uid, id: activeProfile.id) { $0.outputMuted = true }
                let statesPopup = MenuBarPopupView(audioEngine: engine, deviceVolumeMonitor: monitor,
                    permission: displayPermission, accessibility: acc, mediaKeyStatus: status,
                    popupVisibility: visibility, hudController: hud, mediaKeyMonitor: keys)
                try await capture(statesPopup, "states", store.appSettings.popupSize.dimensions.width, 520)
                try await capture(statesPopup, "states-light", store.appSettings.popupSize.dimensions.width, 520, light: true)
                // Restore clean state before remaining captures
                store.editMix(device.uid, id: activeProfile.id) { $0.outputMuted = false }
                store.setFollowDefault(for: "com.apple.Music")
                store.setFollowDefault(for: "com.apple.Safari")
                store.setEQSettings(EQSettings(), for: "com.apple.QuickTimePlayerX")
            }
            try await capture(GeneralTab(settings: store, onResetAll: {}), "settings", 720, 660)
            try await capture(ShortcutsTab(settings: store, accessibility: acc, mediaKeyStatus: status,
                                     mediaKeyMonitor: keys, shortcutsRegistry: registry), "keys", 720, 560)
            try await capture(AboutTab(settings: store), "about", 720, 620)
            try await capture(AudioTab(settings: store, audioEngine: engine, deviceVolumeMonitor: monitor), "audio", 720, 790)
            try await capture(MixEditor(engine: engine, effects: true), "fx", 940, 760)
            try await capture(MixEditor(engine: engine), "eq", 940, 760)
            let appSelection = MixWindow.Selection()
            appSelection.key = "com.apple.Music"
            try await capture(MixEditor(engine: engine, selection: appSelection), "eq-app", 940, 760)
            try await capture(MixEditor(engine: engine), "light", 940, 760, light: true)

            if let demoDir = ProcessInfo.processInfo.environment["WOLMIX_DEMO_SHOTS_DIR"], !demoDir.isEmpty {
                let outURL = URL(fileURLWithPath: demoDir, isDirectory: true)
                try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
                func saveDemo<V: View>(_ view: V, _ file: String, _ w: CGFloat, _ h: CGFloat) async throws {
                    let content = view.environment(\.locale, Locale(identifier: "ja"))
                        .environment(\.colorScheme, .dark)
                        .frame(width: w, height: h, alignment: .top)
                        .background(Color(white: 0.13))
                    let host = NSHostingView(rootView: content)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                                          styleMask: .borderless, backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: .darkAqua)
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(160))
                    host.layoutSubtreeIfNeeded()
                    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try #require(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: outURL.appendingPathComponent(file))
                }

                // Configure clean unmuted software-tier levels without touching system hardware volume.
                let levels: [Float] = [0.72, 0.85, 0.60, 0.50]
                for (i, out) in outputs.enumerated() {
                    store.setDeviceVolumeTierOverride(for: out.uid, to: .software)
                    monitor.setMute(for: out.id, to: false)
                    monitor.setVolume(for: out.id, to: out.id == original ? 0.72 : levels[i % levels.count])
                }
                let catalog = PluginDescriptor.catalog
                let preferred = ["AUDynamicsProcessor", "AUDelay", "AULowpass", "AUReverb2"]
                var demoFX: [PluginSlot] = preferred.compactMap { name in
                    catalog.first(where: { $0.name == name })?.slot
                }.prefix(2).map { $0 }
                if demoFX.isEmpty {
                    demoFX = catalog.prefix(2).map(\.slot)
                }
                if let activeProfile = store.mixBook.active(device.uid) {
                    store.editMix(device.uid, id: activeProfile.id) { mix in
                        mix.outputGainDB = 0
                        mix.outputMuted = false
                        mix.bypass = false
                        mix.manual = .midnightBloom
                        mix.manualEnabled = true
                        mix.eqAutoHeadroom = true
                        mix.outputEffects = demoFX
                    }
                }
                store.setVolume(for: "com.apple.Music", to: VolumeMapping.sliderToGain(0.80))
                store.setGainMultiplier(for: "com.apple.Music", to: pow(10, 1.5 / 20))
                store.setEQSettings(EQSettings(bandGains: [2, 1.5, 0, -1, 0, 0.5, 1, 1.5, 2, 1], isEnabled: true), for: "com.apple.Music")
                store.setVolume(for: "com.apple.Safari", to: VolumeMapping.sliderToGain(0.65))
                store.setVolume(for: "com.apple.QuickTimePlayerX", to: VolumeMapping.sliderToGain(0.50))

                store.appSettings.popupShowAllOutputs = false
                let demoMixer = MenuBarPopupView(audioEngine: engine, deviceVolumeMonitor: monitor,
                    permission: displayPermission, accessibility: acc, mediaKeyStatus: status,
                    popupVisibility: visibility, hudController: hud, mediaKeyMonitor: keys)
                try await saveDemo(demoMixer, "mixer.png", store.appSettings.popupSize.dimensions.width, 456)

                store.appSettings.popupShowAllOutputs = true
                let demoAll = MenuBarPopupView(audioEngine: engine, deviceVolumeMonitor: monitor,
                    permission: displayPermission, accessibility: acc, mediaKeyStatus: status,
                    popupVisibility: visibility, hudController: hud, mediaKeyMonitor: keys)
                try await saveDemo(demoAll, "all-outputs.png", store.appSettings.popupSize.dimensions.width, 520)
                store.appSettings.popupShowAllOutputs = false

                try await saveDemo(MixEditor(engine: engine), "parametric-eq.png", 940, 760)
                try await saveDemo(MixEditor(engine: engine, effects: true), "fx-chain.png", 940, 760)
            }
        }
        #expect(try AudioObjectID.readDefaultOutputDevice() == original)
    }

    // Feed deterministic stereo tones through the same strip as a live app.
    private static func testSignal(gain: Float, index: Int) -> MeterSource {
        let strip = MixStrip(rate: 48000, master: false)
        strip.update(gain: gain, bypassed: false, profile: nil, plugins: [])
        let scale: [Float] = [0.75, 0.12, 1.7]
        let tone = (0..<1024).map { i -> Float in
            let sample = sin(Float(i / 2) * .pi / 24)
            return scale[index] * sample * (i.isMultiple(of: 2) ? 1 : 0.5)
        }
        return MeterSource(uid: String(index)) {
            var buffer = tone
            strip.render(&buffer, frames: 512)
            return strip.takePeaks()
        }
    }
}

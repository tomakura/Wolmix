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
    func layoutAndIndependentSelection() throws {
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
            eq.filters = [
                .init(type: .peaking, frequency: 420, gainDB: -5, q: 1.4),
                .init(type: .highPass, frequency: 32, gainDB: 0, q: 0.7),
                .init(type: .lowShelf, frequency: 110, gainDB: 6, q: 0.7),
                .init(type: .notch, frequency: 1800, gainDB: 0, q: 6),
                .init(type: .highShelf, frequency: 5600, gainDB: 4, q: 0.7),
                .init(type: .lowPass, frequency: 16000, gainDB: 0, q: 0.7)
            ]
            store.editMix(device.uid, id: profile.id) { mix in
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
        func capture<V: View>(_ view: V, _ name: String, _ w: CGFloat, _ h: CGFloat) throws {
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
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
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
            for (id, name, level) in [("com.apple.Safari", "Safari", 0.7),
                                      ("com.apple.Music", "Music", 0.4),
                                      ("com.apple.QuickTimePlayerX", "QuickTime Player", 0.6)] {
                store.pinApp(id, info: PinnedAppInfo(persistenceIdentifier: id, displayName: name, bundleID: id))
                store.setVolume(for: id, to: VolumeMapping.sliderToGain(level))
            }
            for devicesTab in [false, true] {
                let popup = MenuBarPopupView(audioEngine: engine, deviceVolumeMonitor: monitor,
                    permission: displayPermission, accessibility: acc, mediaKeyStatus: status,
                    popupVisibility: visibility, hudController: hud, mediaKeyMonitor: keys, showDevices: devicesTab)
                try capture(popup, devicesTab ? "devices" : "popup", store.appSettings.popupSize.dimensions.width, 398)
            }
            try capture(GeneralTab(settings: store, onResetAll: {}), "settings", 720, 610)
            try capture(ShortcutsTab(settings: store, accessibility: acc, mediaKeyStatus: status,
                                     mediaKeyMonitor: keys, shortcutsRegistry: registry), "keys", 720, 560)
            try capture(AboutTab(), "about", 720, 560)
            try capture(AudioTab(settings: store, audioEngine: engine, deviceVolumeMonitor: monitor), "audio", 720, 790)
            try capture(MixEditor(engine: engine, effects: true), "fx", 940, 760)
            try capture(MixEditor(engine: engine), "eq", 940, 760)
        }
        #expect(try AudioObjectID.readDefaultOutputDevice() == original)
    }
}

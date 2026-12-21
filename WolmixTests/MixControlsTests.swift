import AudioToolbox
import SwiftUI
import Testing
@testable import Wolmix

@MainActor
struct MixControlsTests {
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
            eq.filters = AutoEQFilter.FilterType.allCases.map {
                .init(type: $0, frequency: 1000, gainDB: 0, q: 0.7)
            }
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
                        .frame(width: 620, height: 680)
                        .background(Color(nsColor: .windowBackgroundColor)))
                    window.contentView = editor
                    window.setContentSize(NSSize(width: 620, height: 680))
                    editor.layoutSubtreeIfNeeded()
                    let view = try #require(editor.bitmapImageRepForCachingDisplay(in: editor.bounds))
                    editor.cacheDisplay(in: editor.bounds, to: view)
                    let image = try #require(view.representation(using: .png, properties: [:]))
                    Attachment.record(image, named: "Editor-\(language).png")
                }
            }
        }
        #expect(try AudioObjectID.readDefaultOutputDevice() == original)
    }
}

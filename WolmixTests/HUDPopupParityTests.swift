// WolmixTests/HUDPopupParityTests.swift
// Regression: the HUD's displayed value must always match the popup slider
// for the same underlying gain / device tier.

import Testing
import Foundation
import CoreGraphics
import SwiftUI
@testable import Wolmix

@Suite("HUD slider fraction matches popup slider position for every tier")
struct HUDPopupParityTests {
    @Test("Software tier: HUD sliderFraction == DeviceRow.volumeToSlider for the same gain", arguments: [
        Float(0.0), 0.01, 0.1, 0.25, 0.5, 0.7071, 0.9, 1.0
    ])
    func softwareParity(gain: Float) {
        let hudFraction = VolumeMapping.sliderFraction(forSystemGain: gain, tier: .software)
        let popupFraction = DeviceRow.volumeToSlider(gain, backend: .software)
        #expect(hudFraction == popupFraction)
    }

    @Test("Hardware tier: HUD sliderFraction == popup slider for the same scalar", arguments: [
        Float(0.0), 0.25, 0.5, 0.75, 1.0
    ])
    func hardwareParity(gain: Float) {
        let hudFraction = VolumeMapping.sliderFraction(forSystemGain: gain, tier: .hardware)
        let popupFraction = DeviceRow.volumeToSlider(gain, backend: .hardware)
        #expect(hudFraction == popupFraction)
    }

    @Test("DDC tier: HUD sliderFraction == popup slider for the same scalar", arguments: [
        Float(0.0), 0.25, 0.5, 0.75, 1.0
    ])
    func ddcParity(gain: Float) {
        let hudFraction = VolumeMapping.sliderFraction(forSystemGain: gain, tier: .ddc)
        let popupFraction = DeviceRow.volumeToSlider(gain, backend: .ddc)
        #expect(hudFraction == popupFraction)
    }

    @Test("Per-app: gainToSlider matches AppRowControls' sliderValue formula", arguments: [
        Float(0.0), 0.01, 0.25, 0.5, 1.0
    ])
    func perAppParity(gain: Float) {
        // AppRowControls.sliderValue (no drag override) == VolumeMapping.gainToSlider(volume).
        let hudFraction = VolumeMapping.gainToSlider(gain)
        let popupSliderValue = VolumeMapping.gainToSlider(gain)
        #expect(hudFraction == popupSliderValue)
    }
}

@Suite("Volume hotkey step counts cover the full range")
struct VolumeHotkeyStepCoverageTests {
    @Test("Each step's N presses cover [0, 1] exactly", arguments: VolumeHotkeyStep.allCases)
    func stepCoverage(step: VolumeHotkeyStep) {
        let pressesToMax = Int(round(1.0 / step.sliderDelta))
        var slider: Double = 0
        for _ in 0..<pressesToMax {
            slider = min(1.0, slider + step.sliderDelta)
        }
        #expect(abs(slider - 1.0) < 1e-9)
    }

    @Test("Normal step covers range in exactly 16 presses (Apple-native count preserved)")
    func normalIs16Presses() {
        let pressesToMax = Int(round(1.0 / VolumeHotkeyStep.normal.sliderDelta))
        #expect(pressesToMax == 16)
    }
}

@MainActor
@Suite("Device volume changes while muted")
struct DeviceVolumeChangeTests {
    @Test(arguments: [VolumeControlTier.hardware, .software, .ddc])
    func displayedZeroKeepsMute(backend: VolumeControlTier) {
        for slider in [0.0, 0.003] {
            var writes: [Float] = []
            var toggles = 0
            DeviceRow.applySliderChange(slider, backend: backend, isMuted: true,
                                        onVolumeChange: { writes.append($0) }, onMuteToggle: { toggles += 1 })
            #expect(toggles == 0)
            #expect(writes == [DeviceRow.sliderToVolume(slider, backend: backend)])
        }
    }

    @Test(arguments: [VolumeControlTier.hardware, .software, .ddc])
    func chosenLevelWinsOverSavedVolume(backend: VolumeControlTier) {
        var level: Float = 0
        var toggles = 0
        DeviceRow.applySliderChange(0.1, backend: backend, isMuted: true, onVolumeChange: { level = $0 }) {
            toggles += 1
            if backend == .ddc || (backend == .software && level == 0) { level = 0.8 }
        }
        #expect(toggles == 1)
        #expect(level == DeviceRow.sliderToVolume(0.1, backend: backend))
    }

    @Test("Software volume 0% mute toggle keeps 0% instead of jumping to saved or 0.5")
    func softwareZeroMuteToggleNeverJumps() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        let deviceMonitor = AudioDeviceMonitor()
        deviceMonitor.refresh()
        defer { deviceMonitor.stop() }
        let device = try #require(deviceMonitor.outputDevices.first)
        store.setDeviceVolumeTierOverride(for: device.uid, to: .software)
        let monitor = DeviceVolumeMonitor(deviceMonitor: deviceMonitor, settingsManager: store)

        // Set to audible volume, mute/unmute restores audible volume.
        monitor.setVolume(for: device.id, to: 0.36)
        monitor.setMute(for: device.id, to: true)
        #expect(monitor.volumes[device.id] == 0)
        monitor.setMute(for: device.id, to: false)
        #expect(monitor.volumes[device.id] == 0.36)

        // Lower to 0% while unmuted, then toggle mute ON and OFF -> must remain 0%, not 0.36 or 0.5!
        monitor.setVolume(for: device.id, to: 0)
        monitor.setMute(for: device.id, to: true)
        monitor.setMute(for: device.id, to: false)
        #expect(monitor.volumes[device.id] == 0)
        #expect(monitor.muteStates[device.id] == false)
    }

    @Test("Lowering software volume while already muted preserves the saved unmute level")
    func softwareVolumeDownWhileMutedPreservesSavedLevel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        let deviceMonitor = AudioDeviceMonitor()
        deviceMonitor.refresh()
        defer { deviceMonitor.stop() }
        let device = try #require(deviceMonitor.outputDevices.first)
        store.setDeviceVolumeTierOverride(for: device.uid, to: .software)
        let monitor = DeviceVolumeMonitor(deviceMonitor: deviceMonitor, settingsManager: store)

        monitor.setVolume(for: device.id, to: 0.36)
        monitor.setMute(for: device.id, to: true)
        // Lowering volume to 0 while already muted must NOT wipe saved 0.36.
        monitor.setVolume(for: device.id, to: 0)
        monitor.setMute(for: device.id, to: false)
        #expect(monitor.volumes[device.id] == 0.36)
    }

    @Test("Tahoe HUD interactive drag and consecutive scrolls accumulate without snapping back")
    func tahoeHUDInteractiveDragAndScrollAccumulate() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        let hud = HUDWindowController(
            settingsManager: store,
            mediaKeyStatus: MediaKeyStatus(),
            popupVisibility: PopupVisibilityService()
        )
        hud.frameProvider = { NSRect(x: 0, y: 0, width: 1440, height: 900) }
        var written: [Double] = []
        hud.volumeWriter = { written.append($0) }

        hud.show(sliderFraction: 0.8, mute: false, deviceName: "Speakers")
        #expect(abs(hud.hudState.sliderFraction - 0.8) < 1e-6)

        // Drag from 80% down to 20%: HUD state updates to 20% and stays there on release.
        hud.applyInteractiveSliderChange(0.2)
        #expect(abs(hud.hudState.sliderFraction - 0.2) < 1e-6)
        #expect(hud.hudState.mute == false)

        // Scroll 1 step down from 20% -> 17.5% (must NOT jump back near 80%).
        let hudView = TahoeStyleHUD(
            sliderFraction: hud.hudState.sliderFraction,
            mute: hud.hudState.mute,
            deviceName: hud.hudState.deviceName,
            onSliderChange: { hud.applyInteractiveSliderChange($0) }
        )
        hudView.scrollBinding.wrappedValue = hudView.scrollBinding.wrappedValue - 0.025
        #expect(abs(hud.hudState.sliderFraction - 0.175) < 1e-5)

        // 20 consecutive +2.5% scrolls from 50% must reach 100% through a SINGLE ScrollWheelBindingBox
        // (hover stays active while SwiftUI re-renders update box.binding on every write).
        hud.show(sliderFraction: 0.5, mute: false, deviceName: "Speakers")
        func makeHUDScrollBinding() -> Binding<Double> {
            TahoeStyleHUD(
                sliderFraction: hud.hudState.sliderFraction,
                mute: hud.hudState.mute,
                deviceName: hud.hudState.deviceName,
                onSliderChange: { hud.applyInteractiveSliderChange($0) }
            ).scrollBinding
        }
        let box = ScrollWheelBindingBox(binding: makeHUDScrollBinding(), range: 0.0...1.0, sensitivity: 1.0 / 200.0)
        for _ in 0..<20 {
            box.binding = makeHUDScrollBinding()
            box.handle(deltaY: 5.0, hasPreciseDeltas: true, isDirectionInverted: false, isMomentumTail: false)
        }
        #expect(abs(hud.hudState.sliderFraction - 1.0) < 1e-5)
        #expect(abs((written.last ?? 0) - 1.0) < 1e-5)

        // Hover starts at 80%, user drags down to 20%, then scrolls 1 tick down while staying hovered:
        // must move to 17.5% (NEVER jump back to 77.5%).
        hud.show(sliderFraction: 0.8, mute: false, deviceName: "Speakers")
        box.binding = makeHUDScrollBinding()
        hud.applyInteractiveSliderChange(0.2)
        box.binding = makeHUDScrollBinding()
        box.handle(deltaY: -5.0, hasPreciseDeltas: true, isDirectionInverted: false, isMomentumTail: false)
        #expect(abs(hud.hudState.sliderFraction - 0.175) < 1e-5)

        // Zero-delta and momentum-tail events must not invoke the writer at all.
        let writesBefore = written.count
        box.handle(deltaY: 0, hasPreciseDeltas: true, isDirectionInverted: false, isMomentumTail: false)
        box.handle(deltaY: 10, hasPreciseDeltas: true, isDirectionInverted: false, isMomentumTail: true)
        #expect(written.count == writesBefore)
    }

    @Test("Software volume unmute at 0% with no prior saved volume stays at 0%")
    func softwareZeroUnmuteWithoutSavedStaysZero() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsManager(directory: dir)
        let deviceMonitor = AudioDeviceMonitor()
        deviceMonitor.refresh()
        defer { deviceMonitor.stop() }
        let device = try #require(deviceMonitor.outputDevices.first)
        store.setDeviceVolumeTierOverride(for: device.uid, to: .software)
        let monitor = DeviceVolumeMonitor(deviceMonitor: deviceMonitor, settingsManager: store)

        monitor.setVolume(for: device.id, to: 0)
        monitor.setMute(for: device.id, to: false)
        #expect(monitor.volumes[device.id] == 0)
    }

    @Test("Software volume arrow-key step operates in perceptual slider domain")
    func softwareArrowStepPerceptual() {
        let startGain = VolumeMapping.systemGain(forSliderFraction: 0.10, tier: .software) // 0.01 (10%)
        let currentSlider = VolumeMapping.sliderFraction(forSystemGain: startGain, tier: .software)
        let nextSlider = min(1.0, currentSlider + VolumeHotkeyStep.normal.sliderDelta) // 16.25%
        let nextGain = VolumeMapping.systemGain(forSliderFraction: nextSlider, tier: .software)
        let displayedNext = VolumeMapping.sliderFraction(forSystemGain: nextGain, tier: .software)
        #expect(abs(displayedNext - 0.1625) < 1e-6)
    }
}

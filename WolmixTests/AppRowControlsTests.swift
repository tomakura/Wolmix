import SwiftUI
import Testing
@testable import Wolmix

@Suite("アプリ行の音量と出力先")
@MainActor
struct AppRowControlsTests {
    @Test("0%と丸めで0%になる音量でも消音操作はゲインを変更しない",
          arguments: [Float(0), 0.000009, 0.25], [false, true])
    func mutePreservesGain(volume: Float, muted: Bool) {
        var changes: [Bool] = []
        let row = controls(volume: volume, muted: muted, onMuteChange: { changes.append($0) })
        row.muteButton.action()
        #expect(changes == [!muted])
    }

    @Test("既定の機器と固定した機器を区別して表示する")
    func singleOutput() {
        #expect(controls().outputName == "内蔵")
        #expect(controls(follows: false).outputName == "外部")
    }

    @Test("複数出力は未選択時の消音と切断中の機器を明示し、他の選択を保持する")
    func multipleOutputs() {
        #expect(controls(mode: .multi).outputName == String(localized: "未選択（消音）"))
        var result: Set<String> = []
        let row = controls(mode: .multi, selected: ["a", "offline"], onDevicesSelected: { result = $0 })
        #expect(row.outputName.contains("内蔵"))
        #expect(row.outputName.contains(String(localized: "未接続 \(1)台")))
        row.selection(for: "b").wrappedValue = true
        #expect(result == ["a", "b", "offline"])
        row.selection(for: "a").wrappedValue = false
        #expect(result == ["offline"])
    }

    @Test("スクロールと数値入力は外部変更を覆い隠さず、正の値で消音を解除する")
    func scrollAndNumericInputSemantics() {
        var gains: [Float] = []
        var mutes: [Bool] = []
        let row = controls(
            volume: VolumeMapping.sliderToGain(0.4),
            muted: true,
            onVolumeChange: { gains.append($0) },
            onMuteChange: { mutes.append($0) }
        )
        #expect(abs(row.scrollBinding.wrappedValue - 0.4) < 1e-6)
        row.scrollBinding.wrappedValue = 0.0
        #expect(gains.last == 0)
        #expect(mutes.isEmpty)

        row.scrollBinding.wrappedValue = 0.5
        #expect(abs((gains.last ?? 0) - VolumeMapping.sliderToGain(0.5)) < 1e-6)
        #expect(mutes == [false])

        mutes.removeAll()
        row.percentageBinding.wrappedValue = 0
        #expect(gains.last == 0)
        #expect(mutes.isEmpty)

        row.percentageBinding.wrappedValue = 60
        #expect(abs((gains.last ?? 0) - VolumeMapping.sliderToGain(0.6)) < 1e-6)
        #expect(mutes == [false])
    }

    @Test("未接続の固定出力は記憶した機器名を表示する")
    func disconnectedFixedOutputShowsRememberedName() {
        let single = controls(follows: false, selectedUID: "offline-dac", knownNames: ["offline-dac": "USB DAC"])
        #expect(single.outputName == String(localized: "USB DAC（未接続）"))
        let multi = controls(mode: .multi, selected: ["a", "offline-dac"], knownNames: ["offline-dac": "USB DAC"])
        #expect(multi.outputName.contains("内蔵"))
        #expect(multi.outputName.contains(String(localized: "USB DAC（未接続）")))
    }

    @Test("非表示の接続済み機器は未接続と誤表示しない")
    func hiddenConnectedDeviceIsNotMislabeledDisconnected() {
        let hidden = AudioDevice(id: 3, uid: "hidden-dac", name: "Hidden DAC", icon: nil, supportsAutoEQ: false)
        let row = controls(
            follows: false,
            selectedUID: "hidden-dac",
            extraConnected: [hidden]
        )
        #expect(row.outputName == "Hidden DAC")
    }

    @Test("移動量0や慣性スクロールでは値が変化せず、消音解除などの副作用を起こさない")
    func zeroDeltaAndMomentumScrollProduceNoChange() {
        var next = 0.4
        ScrollWheelStep.apply(deltaY: 0, hasPreciseDeltas: true, isDirectionInverted: false,
                              isMomentumTail: false, value: &next, sensitivity: 0.005, in: 0...1)
        #expect(next == 0.4)
        ScrollWheelStep.apply(deltaY: 12, hasPreciseDeltas: true, isDirectionInverted: false,
                              isMomentumTail: true, value: &next, sensitivity: 0.005, in: 0...1)
        #expect(next == 0.4)
    }

    private func controls(
        volume: Float = 0, muted: Bool = false, follows: Bool = true,
        selectedUID: String = "b",
        mode: DeviceSelectionMode = .single, selected: Set<String> = [],
        knownNames: [String: String] = [:],
        extraConnected: [AudioDevice] = [],
        onVolumeChange: @escaping (Float) -> Void = { _ in Issue.record("音量の変更を検出") },
        onMuteChange: @escaping (Bool) -> Void = { _ in },
        onDevicesSelected: @escaping (Set<String>) -> Void = { _ in }
    ) -> AppRowControls {
        let visible = [
            AudioDevice(id: 1, uid: "a", name: "内蔵", icon: nil, supportsAutoEQ: false),
            AudioDevice(id: 2, uid: "b", name: "外部", icon: nil, supportsAutoEQ: false)
        ]
        return AppRowControls(
            appName: "Music", isInactive: false, volume: volume, isMuted: muted,
            devices: visible,
            allConnectedDevices: visible + extraConnected,
            knownDeviceNames: knownNames,
            selectedDeviceUID: selectedUID, selectedDeviceUIDs: selected, isFollowingDefault: follows,
            defaultDeviceUID: "a", deviceSelectionMode: mode, boost: .x1, isEQExpanded: false,
            onVolumeChange: onVolumeChange,
            onMuteChange: onMuteChange, onBoostChange: { _ in }, onDeviceSelected: { _ in },
            onDevicesSelected: onDevicesSelected, onDeviceModeChange: { _ in },
            onSelectFollowDefault: {}, onEQToggle: {}, onOpenParametricEQ: {}
        )
    }
}

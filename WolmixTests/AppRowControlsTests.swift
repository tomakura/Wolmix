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

    private func controls(
        volume: Float = 0, muted: Bool = false, follows: Bool = true,
        mode: DeviceSelectionMode = .single, selected: Set<String> = [],
        onMuteChange: @escaping (Bool) -> Void = { _ in },
        onDevicesSelected: @escaping (Set<String>) -> Void = { _ in }
    ) -> AppRowControls {
        AppRowControls(
            appName: "Music", isInactive: false, volume: volume, isMuted: muted,
            devices: [
                AudioDevice(id: 1, uid: "a", name: "内蔵", icon: nil, supportsAutoEQ: false),
                AudioDevice(id: 2, uid: "b", name: "外部", icon: nil, supportsAutoEQ: false)
            ],
            selectedDeviceUID: "b", selectedDeviceUIDs: selected, isFollowingDefault: follows,
            defaultDeviceUID: "a", deviceSelectionMode: mode, boost: .x1, isEQExpanded: false,
            onVolumeChange: { _ in Issue.record("音量の変更を検出") },
            onMuteChange: onMuteChange, onBoostChange: { _ in }, onDeviceSelected: { _ in },
            onDevicesSelected: onDevicesSelected, onDeviceModeChange: { _ in },
            onSelectFollowDefault: {}, onEQToggle: {}, onOpenParametricEQ: {}
        )
    }
}

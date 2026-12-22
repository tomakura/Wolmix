// Wolmix/Views/Rows/AppRowControls.swift
import SwiftUI

/// Shared controls for app rows: mute button, volume slider, percentage, VU meter, device picker, EQ button.
/// Used by both AppRow (active apps) and InactiveAppRow (pinned inactive apps).
struct AppRowControls: View {
    let appName: String
    let isInactive: Bool
    let volume: Float
    let isMuted: Bool
    let devices: [AudioDevice]
    /// Full list of currently connected output devices (including hidden devices) used for
    /// connection-status checks so hidden connected devices are never mislabeled as disconnected.
    var allConnectedDevices: [AudioDevice] = []
    var deviceIconOverrides: [String: String] = [:]
    var knownDeviceNames: [String: String] = [:]
    let selectedDeviceUID: String
    let selectedDeviceUIDs: Set<String>
    let isFollowingDefault: Bool
    let defaultDeviceUID: String?
    let deviceSelectionMode: DeviceSelectionMode
    let boost: BoostLevel
    let isEQExpanded: Bool
    var is10BandEQActive: Bool = false
    var isParametricEQActive: Bool = false
    let onVolumeChange: (Float) -> Void
    let onMuteChange: (Bool) -> Void
    let onBoostChange: (BoostLevel) -> Void
    let onDeviceSelected: (String) -> Void
    let onDevicesSelected: (Set<String>) -> Void
    let onDeviceModeChange: (DeviceSelectionMode) -> Void
    let onSelectFollowDefault: () -> Void
    let onEQToggle: () -> Void
    let onOpenParametricEQ: () -> Void
    var isRowFocused: Bool = false
    var meter: MeterSource? = nil

    @State private var dragOverrideValue: Double?

    private var sliderValue: Double {
        dragOverrideValue ?? VolumeMapping.gainToSlider(volume)
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { sliderValue },
            set: { newValue in
                dragOverrideValue = newValue
                let gain = VolumeMapping.sliderToGain(newValue)
                onVolumeChange(gain)
                if isMuted && !DeviceRow.displaysZero(newValue) {
                    onMuteChange(false)
                }
            }
        )
    }

    /// Direct binding for scroll-wheel input: never sets `dragOverrideValue`,
    /// which is cleared only on pointer drag end.
    var scrollBinding: Binding<Double> {
        Binding(
            get: { VolumeMapping.gainToSlider(volume) },
            set: { newValue in
                dragOverrideValue = nil
                let gain = VolumeMapping.sliderToGain(newValue)
                onVolumeChange(gain)
                if isMuted && !DeviceRow.displaysZero(newValue) {
                    onMuteChange(false)
                }
            }
        )
    }

    /// Direct binding for numeric percentage input: clears any stale drag snapshot
    /// and unmutes consistently when the user enters a positive level.
    var percentageBinding: Binding<Int> {
        Binding(
            get: { displayedPercentage },
            set: { newPercentage in
                dragOverrideValue = nil
                let sliderPos = Double(newPercentage) / 100.0
                let gain = VolumeMapping.sliderToGain(sliderPos)
                onVolumeChange(gain)
                if isMuted && newPercentage > 0 {
                    onMuteChange(false)
                }
            }
        )
    }

    private var isEQActive: Bool {
        is10BandEQActive || isParametricEQActive
    }

    private var connectedDevices: [AudioDevice] {
        allConnectedDevices.isEmpty ? devices : allConnectedDevices
    }

    private var isDisconnectedFixed: Bool {
        let connected = connectedDevices
        switch deviceSelectionMode {
        case .single:
            return !isFollowingDefault && !selectedDeviceUID.isEmpty && !connected.contains { $0.uid == selectedDeviceUID }
        case .multi:
            return selectedDeviceUIDs.isEmpty || selectedDeviceUIDs.contains { uid in !connected.contains { $0.uid == uid } }
        }
    }

    /// The displayed percentage value, matching EditablePercentage's formula.
    private var displayedPercentage: Int { Int(round(sliderValue * 100)) }

    // A silent slider and an explicit mute are independent states.
    var muteButton: MuteButton {
        MuteButton(isMuted: isMuted, levelFraction: sliderValue) {
            onMuteChange(!isMuted)
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(appName)
                        .font(DesignTokens.Typography.rowName)
                        .help(appName)
                    if isInactive {
                        Text("停止中")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .help("停止中も設定を変更できます")
                    }
                }
                .lineLimit(1)
                outputMenu
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            muteButton
                .accessibilityLabel(isMuted ? "\(appName)の消音を解除" : "\(appName)を消音")

            VStack(spacing: 2) {
                LiquidGlassSlider(value: sliderBinding) { editing in
                    if !editing { dragOverrideValue = nil }
                }
                .accessibilityLabel("\(appName)の音量")
                .opacity(isMuted ? 0.5 : 1.0)
                .scrollWheelStep(scrollBinding, in: 0.0...1.0)
                StereoMeter(source: isMuted || displayedPercentage == 0 ? nil : meter)
            }
            .frame(width: DesignTokens.Dimensions.sliderWidth)

            // Editable volume percentage (shows slider position, not raw gain)
            EditablePercentage(
                percentage: percentageBinding,
                range: 0...100,
                isRowFocused: isRowFocused
            )
            .accessibilityLabel("\(appName)の音量をパーセントで編集")
            .accessibilityValue("\(displayedPercentage)%")

            Menu {
                Picker("ブースト", selection: Binding(get: { boost }, set: onBoostChange)) {
                    ForEach(BoostLevel.allCases, id: \.self) { level in
                        Text(level.isBoosted ? "\(Int(level.rawValue))倍" : "1倍（オフ）")
                            .tag(level)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                menuLabel("\(Int(boost.rawValue))×", highlighted: boost.isBoosted, width: 36)
            }
            .accessibilityLabel("\(appName)の音量ブースト")
            .accessibilityValue("\(Int(boost.rawValue))倍")
            .help("音量ブーストを選択（1〜4倍）")

            Menu {
                Button(action: onEQToggle) {
                    if is10BandEQActive {
                        Label(isEQExpanded ? "グラフィックEQを閉じる" : "グラフィックEQ（10バンド・有効）",
                              systemImage: "checkmark")
                    } else {
                        Text(isEQExpanded ? "グラフィックEQを閉じる" : "グラフィックEQ（10バンド）")
                    }
                }
                Button(action: onOpenParametricEQ) {
                    if isParametricEQActive {
                        Label("パラメトリックEQを開く…（有効）", systemImage: "checkmark")
                    } else {
                        Text("パラメトリックEQを開く…")
                    }
                }
            } label: {
                menuLabel("EQ", highlighted: isEQExpanded || isEQActive, showDot: isEQActive, width: 48)
            }
            .accessibilityLabel("\(appName)のイコライザー")
            .accessibilityValue(isEQActive ? "有効" : "オフ")
            .help(isEQActive ? "イコライザー（有効）— グラフィックEQ・パラメトリックEQ" : "グラフィックEQ・パラメトリックEQ")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
    }

    private func menuLabel(_ title: String, highlighted: Bool, showDot: Bool = false, width: CGFloat = 36) -> some View {
        HStack(spacing: 2.5) {
            if showDot {
                Circle()
                    .fill(DesignTokens.Colors.accentPrimary)
                    .frame(width: 5.5, height: 5.5)
            }
            Text(title).font(.system(size: 11, weight: highlighted ? .semibold : .medium)).fixedSize()
            Image(systemName: "chevron.down").font(.system(size: 8))
        }
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .padding(.horizontal, 4)
        .frame(width: width, height: 22, alignment: .trailing)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(highlighted ? DesignTokens.Colors.accentPrimary.opacity(0.22) : .clear)
        )
        .contentShape(Rectangle())
    }

    var outputName: String {
        let connected = connectedDevices
        switch deviceSelectionMode {
        case .single:
            if isFollowingDefault {
                return connected.first { $0.uid == defaultDeviceUID }?.name ?? String(localized: "未接続")
            }
            if let device = connected.first(where: { $0.uid == selectedDeviceUID }) {
                return device.name
            }
            if let remembered = knownDeviceNames[selectedDeviceUID] {
                return String(localized: "\(remembered)（未接続）")
            }
            return String(localized: "未接続")
        case .multi:
            guard !selectedDeviceUIDs.isEmpty else { return String(localized: "未選択（消音）") }
            var names = connected.filter { selectedDeviceUIDs.contains($0.uid) }.map(\.name)
            let connectedUIDs = Set(connected.map(\.uid))
            let missingUIDs = selectedDeviceUIDs.subtracting(connectedUIDs).sorted()
            var unnamedMissing = 0
            for uid in missingUIDs {
                if let remembered = knownDeviceNames[uid] {
                    names.append(String(localized: "\(remembered)（未接続）"))
                } else {
                    unnamedMissing += 1
                }
            }
            if unnamedMissing > 0 { names.append(String(localized: "未接続 \(unnamedMissing)台")) }
            return names.joined(separator: Locale.current.language.languageCode == "ja" ? "、" : ", ")
        }
    }

    private var outputMenu: some View {
        let name = outputName
        let follows = deviceSelectionMode == .single && isFollowingDefault
        let detail = follows ? String(localized: "システム既定（\(name)）") : name
        let connected = connectedDevices
        let connectedUIDs = Set(connected.map(\.uid))
        let visibleUIDs = Set(devices.map(\.uid))
        return Menu {
            Picker("出力モード", selection: Binding(get: { deviceSelectionMode }, set: onDeviceModeChange)) {
                Text("単一出力").tag(DeviceSelectionMode.single)
                Text("複数出力").tag(DeviceSelectionMode.multi)
            }
            .pickerStyle(.inline)
            Divider()
            if deviceSelectionMode == .single {
                let systemName = connected.first { $0.uid == defaultDeviceUID }?.name ?? String(localized: "未接続")
                Toggle("システム既定（\(systemName)）", isOn: Binding(
                    get: { follows }, set: { _ in onSelectFollowDefault() }
                ))
                if !follows && !selectedDeviceUID.isEmpty && !visibleUIDs.contains(selectedDeviceUID) {
                    if let hiddenConnected = connected.first(where: { $0.uid == selectedDeviceUID }) {
                        Toggle(hiddenConnected.name, isOn: selection(for: hiddenConnected.uid))
                    } else {
                        let missingLabel = knownDeviceNames[selectedDeviceUID].map { String(localized: "\($0)（未接続）") }
                            ?? String(localized: "未接続の機器")
                        Toggle(missingLabel, isOn: .constant(true))
                            .disabled(true)
                    }
                }
            }
            ForEach(devices, id: \.uid) { device in
                Toggle(isOn: selection(for: device.uid)) {
                    Label {
                        Text(device.name)
                    } icon: {
                        if let icon = DeviceIconResolver.displayIcon(
                            overrideSymbol: deviceIconOverrides[device.uid],
                            automatic: device.icon,
                            deviceName: device.name
                        ) {
                            Image(nsImage: icon)
                        } else {
                            Image(systemName: "speaker.wave.2")
                        }
                    }
                }
            }
            if deviceSelectionMode == .multi {
                let hiddenConnectedSelected = connected.filter {
                    selectedDeviceUIDs.contains($0.uid) && !visibleUIDs.contains($0.uid)
                }
                ForEach(hiddenConnectedSelected, id: \.uid) { device in
                    Toggle(device.name, isOn: selection(for: device.uid))
                }
                let missingUIDs = selectedDeviceUIDs.subtracting(connectedUIDs).sorted()
                ForEach(missingUIDs, id: \.self) { uid in
                    let missingLabel = knownDeviceNames[uid].map { String(localized: "\($0)（未接続）") }
                        ?? String(localized: "未接続の機器")
                    Toggle(missingLabel, isOn: selection(for: uid))
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 8.5, weight: .medium))
                Text(name).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.system(size: 8))
            }
            .font(.system(size: 11))
            .foregroundStyle(isDisconnectedFixed ? AnyShapeStyle(DesignTokens.Colors.warningText) : AnyShapeStyle(.secondary))
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(appName)の出力先")
        .accessibilityValue(detail)
        .help("出力先　\(detail)")
    }

    func selection(for uid: String) -> Binding<Bool> {
        Binding {
            deviceSelectionMode == .multi
                ? selectedDeviceUIDs.contains(uid)
                : !isFollowingDefault && selectedDeviceUID == uid
        } set: { selected in
            if deviceSelectionMode == .single {
                onDeviceSelected(uid)
            } else {
                var updated = selectedDeviceUIDs
                if selected { updated.insert(uid) } else { updated.remove(uid) }
                onDevicesSelected(updated)
            }
        }
    }
}

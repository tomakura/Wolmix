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
    var deviceIconOverrides: [String: String] = [:]
    let selectedDeviceUID: String
    let selectedDeviceUIDs: Set<String>
    let isFollowingDefault: Bool
    let defaultDeviceUID: String?
    let deviceSelectionMode: DeviceSelectionMode
    let boost: BoostLevel
    let isEQExpanded: Bool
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
                if isMuted {
                    onMuteChange(false)
                }
            }
        )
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
        HStack(spacing: DesignTokens.Spacing.sm) {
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
                .scrollWheelStep(sliderBinding, in: 0.0...1.0)
                StereoMeter(source: isMuted || displayedPercentage == 0 ? nil : meter)
            }
            .frame(width: DesignTokens.Dimensions.sliderWidth)

            // Editable volume percentage (shows slider position, not raw gain)
            EditablePercentage(
                percentage: Binding(
                    get: { displayedPercentage },
                    set: { newPercentage in
                        let sliderPos = Double(newPercentage) / 100.0
                        let gain = VolumeMapping.sliderToGain(sliderPos)
                        onVolumeChange(gain)
                    }
                ),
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
                menuLabel("\(Int(boost.rawValue))×", highlighted: boost.isBoosted)
            }
            .accessibilityLabel("\(appName)の音量ブースト")
            .accessibilityValue("\(Int(boost.rawValue))倍")
            .help("音量ブーストを選択（1〜4倍）")

            Menu {
                Button(isEQExpanded ? "グラフィックEQを閉じる" : "グラフィックEQ（10バンド）", action: onEQToggle)
                Button("パラメトリックEQを開く…", action: onOpenParametricEQ)
            } label: {
                menuLabel("EQ", highlighted: isEQExpanded)
            }
            .accessibilityLabel("\(appName)のイコライザー")
            .help("グラフィックEQ・パラメトリックEQ")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
    }

    private func menuLabel(_ title: String, highlighted: Bool) -> some View {
        HStack(spacing: 2) {
            Text(title).font(.system(size: 11, weight: .medium))
            Image(systemName: "chevron.down").font(.system(size: 8))
        }
        .foregroundStyle(highlighted ? DesignTokens.Colors.accentPrimary : DesignTokens.Colors.textPrimary)
        .frame(minWidth: 30, minHeight: 22)
        .contentShape(Rectangle())
        .fixedSize()
    }

    var outputName: String {
        switch deviceSelectionMode {
        case .single:
            let uid = isFollowingDefault ? defaultDeviceUID : selectedDeviceUID
            return devices.first { $0.uid == uid }?.name ?? String(localized: "未接続")
        case .multi:
            guard !selectedDeviceUIDs.isEmpty else { return String(localized: "未選択（消音）") }
            var names = devices.filter { selectedDeviceUIDs.contains($0.uid) }.map(\.name)
            let missing = selectedDeviceUIDs.count - names.count
            if missing > 0 { names.append(String(localized: "未接続 \(missing)台")) }
            return names.joined(separator: Locale.current.language.languageCode == "ja" ? "、" : ", ")
        }
    }

    private var outputMenu: some View {
        let name = outputName
        let follows = deviceSelectionMode == .single && isFollowingDefault
        let detail = follows ? String(localized: "システム既定（\(name)）") : name
        return Menu {
            Picker("出力モード", selection: Binding(get: { deviceSelectionMode }, set: onDeviceModeChange)) {
                Text("単一出力").tag(DeviceSelectionMode.single)
                Text("複数出力").tag(DeviceSelectionMode.multi)
            }
            .pickerStyle(.inline)
            Divider()
            if deviceSelectionMode == .single {
                let systemName = devices.first { $0.uid == defaultDeviceUID }?.name ?? String(localized: "未接続")
                Toggle("システム既定（\(systemName)）", isOn: Binding(
                    get: { follows }, set: { _ in onSelectFollowDefault() }
                ))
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
        } label: {
            HStack(spacing: 2) {
                Text("出力").fixedSize()
                Text(name).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 8))
            }
            .font(.system(size: 10))
            .foregroundStyle(DesignTokens.Colors.accentPrimary)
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

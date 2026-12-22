import AppKit
import SwiftUI

private struct MixSelectors: View {
    let engine: AudioEngine
    let uid: String
    let slot: MixSlot
    var compactProfile = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("編集中の出力").font(.caption).foregroundStyle(.secondary)
                Picker("編集中の出力", selection: Binding(get: { uid }, set: { engine.activateMix($0) })) {
                    ForEach(engine.outputDevices) { output in Text(output.name).tag(output.uid) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: compactProfile ? 230 : .infinity, alignment: .leading)
                .help("音量・EQを編集する出力を選びます。Macの既定出力は変わりません。")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("プロファイル").font(.caption).foregroundStyle(.secondary)
                Picker("プロファイル", selection: Binding(get: { slot.id }, set: { engine.activateMix(uid, id: $0) })) {
                    ForEach(engine.settingsManager.mixBook.devices[uid] ?? []) { item in
                        Text(item.name).tag(item.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: compactProfile ? nil : .infinity, alignment: .leading)
                .frame(maxWidth: compactProfile ? 180 : nil, alignment: .leading)
                .fixedSize(horizontal: compactProfile, vertical: false)
            }
        }.lineLimit(1).truncationMode(.tail)
    }
}

struct MixControls: View {
    let engine: AudioEngine
    let device: AudioDevice
    let slot: MixSlot
    var isVisible = true
    private var uid: String { device.uid }
    private var store: SettingsManager { engine.settingsManager }

    private func binding<T>(_ key: WritableKeyPath<MixSnapshot, T?>, _ initial: T) -> Binding<T> {
        Binding(get: { store.snapshot(for: uid)[keyPath: key] ?? initial }, set: { value in
            store.editMix(uid, id: slot.id) { $0[keyPath: key] = value }
            engine.refreshMixGraph()
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom) {
                MixSelectors(engine: engine, uid: uid, slot: slot)
                Button("EQ / FX") { MixWindow.show(engine) }.keyboardShortcut("e", modifiers: .command)
                    .fixedSize()
            }.lineLimit(1).truncationMode(.tail)
            if let current = engine.outputDevices.first(where: { $0.uid == engine.deviceVolumeMonitor.defaultDeviceUID }),
               current.uid != uid {
                Text("Macの既定出力：\(current.name)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if store.recentlyInitializedMixUID == uid {
                HStack(spacing: 6) {
                    LucideIcon(name: .info, size: 13).foregroundStyle(.secondary)
                    Text("初回のため各アプリの音量と消音を引き継ぎました")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button {
                        store.dismissRecentlyInitializedMixNotice()
                    } label: {
                        LucideIcon(name: .x, size: 11, strokeWidth: 2.2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("通知を閉じる")
                }
            }
            let tier = engine.outputVolumeBackend(for: device.id)
            let software = tier == .software
            let volume = engine.deviceVolumeMonitor.volumes[device.id].map { VolumeMapping.sliderFraction(forSystemGain: $0, tier: tier) }
            let deviceMuted = engine.deviceVolumeMonitor.muteStates[device.id] == true
            let isSilent = volume.map(DeviceRow.displaysZero) ?? false
            let sliderFraction = Binding<Double>(
                get: { volume ?? 1 },
                set: { next in
                    DeviceRow.applySliderChange(
                        next,
                        backend: tier,
                        isMuted: deviceMuted,
                        onVolumeChange: { engine.deviceVolumeMonitor.setVolume(for: device.id, to: $0) },
                        onMuteToggle: {
                            engine.deviceVolumeMonitor.setMute(for: device.id, to: false)
                            engine.refreshMixGraph()
                        }
                    )
                }
            )
            let gain = binding(\.outputGainDB, Float.zero)
            let mixMuted = binding(\.outputMuted, false)
            HStack(spacing: 8) {
                MuteButton(isMuted: deviceMuted || isSilent, levelFraction: volume ?? 1) {
                    engine.deviceVolumeMonitor.setMute(for: device.id, to: !deviceMuted)
                    engine.refreshMixGraph()
                }
                .disabled((!software && volume == nil) || (!deviceMuted && isSilent))
                .accessibilityLabel(deviceMuted ? "\(device.name)の消音を解除" : "\(device.name)を消音")
                .help(!deviceMuted && isSilent ? Text("スライダで音量を上げてください") : (deviceMuted ? Text("デバイスの消音を解除") : Text("デバイスを消音")))

                Text(software ? LocalizedStringKey("ソフトウェア音量") : LocalizedStringKey("デバイス音量"))
                    .fixedSize()
                VStack(spacing: 4) {
                    LiquidGlassSlider(value: sliderFraction)
                        .accessibilityLabel(software ? Text("ソフトウェア音量") : Text("デバイス音量"))
                        .opacity(deviceMuted || isSilent ? 0.5 : 1.0)
                        .disabled(!software && volume == nil)
                        .scrollWheelStep(sliderFraction, in: 0.0...1.0)
                    StereoMeter(source: isVisible && !deviceMuted && !isSilent ? MeterSource(uid: uid) {
                        engine.strip(uid: uid, appKey: nil)?.takePeaks() ?? .zero
                    } : nil)
                }
                Text(volume.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                    .monospacedDigit().frame(width: 40, alignment: .trailing)
                if engine.deviceVolumeMonitor.defaultDeviceUID != uid {
                    Button("既定にする") { engine.setDefaultOutputDevice(device.id) }
                }
            }.padding(.vertical, 3)
            if deviceMuted {
                HStack(spacing: 6) {
                    LucideIcon(name: .volumeX, size: 13).foregroundStyle(DesignTokens.Colors.warningText)
                    Text("デバイス全体が消音中").foregroundStyle(DesignTokens.Colors.warningText)
                    Spacer()
                    Button("デバイスの消音を解除") {
                        engine.deviceVolumeMonitor.setMute(for: device.id, to: false)
                        engine.refreshMixGraph()
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                GainControl(title: "プロファイルのゲイン", value: gain, limits: -60...24)
                    .help("プロファイルごとに保存される音量補正です。デバイスの音量は変わりません。")
                Spacer()
                Toggle("ミックス消音", isOn: mixMuted)
                    .help("この出力に送られるアプリ音声のみ消音します。デバイス本体の消音とは別です。")
                ProcessingToggle(bypass: binding(\.bypass, false))
            }.toggleStyle(.switch).padding(.vertical, 2)
            if mixMuted.wrappedValue {
                HStack(spacing: 6) {
                    LucideIcon(name: .volumeX, size: 13).foregroundStyle(DesignTokens.Colors.warningText)
                    Text("この出力のアプリ音声を消音中（システム音は別）")
                        .foregroundStyle(DesignTokens.Colors.warningText)
                        .lineLimit(1)
                    Spacer()
                    Button("ミックス消音を解除") {
                        mixMuted.wrappedValue = false
                    }
                }
            }
            if let error = store.storageError ?? engine.graphError {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
        }.font(.system(size: 12)).controlSize(.small)
    }
}

@MainActor
enum MixWindow {
    @Observable final class Selection {
        var key = ""
        var lastAppKey = ""
        var effects = false
    }
    private final class Delegate: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            if let closed = notification.object as? NSWindow {
                MixWindow.lastFrame = closed.frame
                closed.contentViewController = nil
            }
            MixWindow.window = nil
        }
    }
    private static let selection = Selection()
    private static let delegate = Delegate()
    private static var lastFrame: NSRect?
    static var window: NSWindow?
    static func show(_ engine: AudioEngine, appKey: String = "") {
        selection.key = appKey
        if !appKey.isEmpty { selection.lastAppKey = appKey }
        selection.effects = false
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: MixEditor(engine: engine, selection: selection)))
            panel.title = "Wolmix · EQ & FX"
            panel.isReleasedWhenClosed = false
            panel.delegate = delegate
            if let lastFrame {
                panel.setFrame(lastFrame, display: false)
            } else {
                panel.setContentSize(NSSize(width: 960, height: 760))
                panel.center()
            }
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // Prevent AppKit from auto-focusing the Preamp TextField and hijacking ⌘Z / ⇧⌘Z / Delete.
        DispatchQueue.main.async {
            window?.makeFirstResponder(nil)
        }
    }
}

struct MixEditor: View {
    let engine: AudioEngine
    @State private var selection: MixWindow.Selection

    init(engine: AudioEngine, effects: Bool = false, selection: MixWindow.Selection? = nil) {
        self.engine = engine
        let initial = selection ?? MixWindow.Selection()
        if selection == nil { initial.effects = effects }
        _selection = State(initialValue: initial)
    }

    private struct TargetEntry: Identifiable {
        let id: String
        let name: String
        let icon: NSImage
    }

    private var targetEntries: [TargetEntry] {
        var map: [String: TargetEntry] = [:]
        for item in store.getPinnedAppInfo() {
            let icon = Self.sizedIcon(DisplayableApp.loadIcon(bundleID: item.bundleID))
            map[item.persistenceIdentifier] = TargetEntry(id: item.persistenceIdentifier, name: item.displayName, icon: icon)
        }
        for app in engine.apps {
            let icon = Self.sizedIcon(app.icon)
            map[app.persistenceIdentifier] = TargetEntry(id: app.persistenceIdentifier, name: app.name, icon: icon)
        }
        if !selection.key.isEmpty && map[selection.key] == nil {
            let fallback = Self.sizedIcon(DisplayableApp.loadIcon(bundleID: selection.key))
            map[selection.key] = TargetEntry(id: selection.key, name: selection.key, icon: fallback)
        }
        return map.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func sizedIcon(_ source: NSImage) -> NSImage {
        let copy = source.copy() as? NSImage ?? source
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

    private var store: SettingsManager { engine.settingsManager }
    var body: some View {
        let book = store.mixBook
        let entries = targetEntries
        let key = selection.key
        let effects = selection.effects
        if let uid = book.current, let slot = book.active(uid) {
            let device = engine.outputDevices.first { $0.uid == uid }
            let name = device?.name ?? uid
            let isAppMode = !key.isEmpty
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 12) {
                    // 1. Output + Profile + Profile Management grouped tightly together
                    MixSelectors(engine: engine, uid: uid, slot: slot, compactProfile: true)
                    MixProfileControls(engine: engine, uid: uid, output: name, slot: slot).id(slot.id)

                    Divider().frame(height: 24)

                    // 2. Scope switcher: clearly distinguishes Master (output-wide) vs Per-App EQ/FX
                    VStack(alignment: .leading, spacing: 3) {
                        Text("適用範囲").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Picker("適用範囲", selection: Binding(
                                get: { isAppMode },
                                set: { wantApp in
                                    if wantApp {
                                        if !selection.lastAppKey.isEmpty,
                                           entries.contains(where: { $0.id == selection.lastAppKey }) {
                                            selection.key = selection.lastAppKey
                                        } else if let first = entries.first {
                                            selection.key = first.id
                                            selection.lastAppKey = first.id
                                        }
                                    } else {
                                        if !selection.key.isEmpty { selection.lastAppKey = selection.key }
                                        selection.key = ""
                                    }
                                }
                            )) {
                                Text("出力全体").tag(false)
                                Text("アプリ別").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            .disabled(!isAppMode && entries.isEmpty)
                            .help("出力全体（マスター）とアプリ個別のEQ・FXは別々に設定できます。")

                            if isAppMode {
                                IconPopUpButton(
                                    items: entries.map { entry in
                                        IconPopUpButton.Item(
                                            id: entry.id,
                                            title: entry.name,
                                            image: entry.icon
                                        )
                                    },
                                    selection: Binding(
                                        get: { selection.key },
                                        set: { next in
                                            selection.key = next
                                            if !next.isEmpty { selection.lastAppKey = next }
                                        }
                                    ),
                                    controlSize: .small,
                                    accessibilityLabelText: String(localized: "対象アプリ")
                                )
                                .frame(width: 164, height: 22)
                            }
                        }
                    }

                    Spacer(minLength: 8)
                    ProcessingToggle(bypass: Binding(
                        get: { store.snapshot(for: uid).bypass == true },
                        set: { bypass in
                            store.editMix(uid, id: slot.id) { $0.bypass = bypass }
                            engine.refreshMixGraph()
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    Divider().frame(height: 24)

                    // 3. EQ / FX mode switch
                    Picker("EQ / FX", selection: $selection.effects) {
                        Text("EQ").tag(false)
                        Text("FX").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }.padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                if store.snapshot(for: uid).bypass == true {
                    HStack(spacing: 6) {
                        LucideIcon(name: .alertTriangle, size: 13)
                        Text("すべてのエフェクトをバイパス中")
                        Spacer()
                    }
                    .font(.caption)
                    .foregroundStyle(DesignTokens.Colors.warningText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 5)
                    .background(DesignTokens.Colors.warningText.opacity(0.08))
                    Divider()
                }
                GeometryReader { space in
                    ScrollView {
                        StripEditor(
                            engine: engine,
                            uid: uid,
                            id: slot.id,
                            key: key,
                            effects: effects,
                            graphHeight: max(290, space.size.height - 196),
                            onOpenEQ: { selection.effects = false }
                        )
                        .id("\(uid):\(slot.id):\(key)")
                    }
                }
            }.frame(minWidth: 860, minHeight: 560)
            .background(Color(nsColor: .windowBackgroundColor))
            .background(WindowAppearanceBridge(appearance: store.appSettings.appearance.nsAppearance))
            .preferredColorScheme(store.appSettings.appearance.swiftUIColorScheme)
        }
    }
}

private struct StripEditor: View {
    let engine: AudioEngine
    let uid: String
    let id: UUID
    let key: String
    let effects: Bool
    let graphHeight: CGFloat
    var onOpenEQ: () -> Void = {}
    private var store: SettingsManager { engine.settingsManager }
    private var mix: MixSnapshot { store.snapshot(for: uid) }
    private func edit(_ change: (inout MixSnapshot) -> Void) {
        store.editMix(uid, id: id, change: change)
        engine.refreshMixGraph()
    }

    private var activeBuiltInEQStages: [String] {
        var list: [String] = []
        if key.isEmpty {
            if mix.correction?.isEnabled == true { list.append("AutoEQ") }
            if mix.manualEnabled, let manual = mix.manual {
                let count = manual.filters.filter { $0.disabled != true }.count
                list.append(count > 0 ? "パラメトリックEQ（\(count)バンド）" : "パラメトリックEQ")
            }
        } else {
            if let eq = mix.curves[key], eq.isEnabled && eq.bandGains.contains(where: { $0 != 0 }) {
                list.append("10バンドEQ")
            }
            if mix.disabledManualApps?.contains(key) != true, let manual = mix.appManual?[key] {
                let count = manual.filters.filter { $0.disabled != true }.count
                list.append(count > 0 ? "パラメトリックEQ（\(count)バンド）" : "パラメトリックEQ")
            }
        }
        return list
    }

    var body: some View {
        let manual = Binding<AutoEQProfile?>(get: {
            if key.isEmpty { return mix.manualEnabled ? mix.manual : nil }
            return mix.disabledManualApps?.contains(key) == true ? nil : mix.appManual?[key]
        }, set: { value in
            edit { snapshot in
                if key.isEmpty {
                    if let value { snapshot.manual = value }
                    snapshot.manualEnabled = value != nil
                } else {
                    var disabled = snapshot.disabledManualApps ?? []
                    if let value {
                        disabled.remove(key)
                        var curves = snapshot.appManual ?? [:]
                        curves[key] = value
                        snapshot.appManual = curves
                    } else { disabled.insert(key) }
                    snapshot.disabledManualApps = disabled
                }
            }
        })
        let autoHeadroom = Binding<Bool>(
            get: { mix.isEQAutoHeadroomEnabled },
            set: { enabled in edit { $0.eqAutoHeadroom = enabled } }
        )
        let scope = MixEditorSession.Scope(uid: uid, profileID: id, appKey: key)
        ManualEQEditor(
            profile: manual,
            saved: key.isEmpty ? mix.manual : mix.appManual?[key],
            processor: effects ? nil : engine.strip(uid: uid, appKey: key.isEmpty ? nil : key)?.manual,
            graphHeight: graphHeight,
            bypassed: store.editorSession.bypassedBinding(for: scope),
            isActive: !effects,
            history: store.editorSession.eqHistoryBinding(for: scope),
            autoHeadroom: autoHeadroom
        )
        .frame(height: effects ? 0 : nil).clipped()
        .allowsHitTesting(!effects).accessibilityHidden(effects)
        if effects {
            PluginChainView(
                slots: Binding(get: {
                    (key.isEmpty ? mix.outputEffects : mix.appEffects?[key]) ?? []
                }, set: { slots in
                    edit { snapshot in
                        if key.isEmpty { snapshot.outputEffects = slots }
                        else {
                            var effects = snapshot.appEffects ?? [:]
                            effects[key] = slots
                            snapshot.appEffects = effects
                        }
                    }
                }),
                history: store.editorSession.pluginHistoryBinding(for: scope),
                isActive: effects,
                builtInEQStages: activeBuiltInEQStages,
                onOpenEQ: onOpenEQ
            ).padding(16)
        }
    }
}

private struct ProcessingToggle: View {
    @Binding var bypass: Bool
    var body: some View {
        Toggle("音声処理", isOn: Binding(get: { !bypass }, set: { bypass = !$0 }))
            .help("この出力の全アプリと出力全体のEQ、自動補正、ラウドネス、FXを切り替えます。")
    }
}

extension MixSnapshot {
    func processingStages(appKey: String, normalize: Bool, compensate: Bool) -> [String] {
        var stages: [String] = []
        if !appKey.isEmpty {
            if normalize { stages.append("音量均一化") }
            if let eq = curves[appKey], eq.isEnabled && eq.bandGains.contains(where: { $0 != 0 }) {
                stages.append("10バンドEQ")
            }
            if compensate { stages.append("ラウドネス補正") }
            if appManual?[appKey] != nil && disabledManualApps?.contains(appKey) != true {
                stages.append("パラメトリックEQ")
            }
            stages += (appEffects?[appKey] ?? []).filter { !$0.bypassed }.map(\.name)
            stages.append("出力全体")
        }
        if correction?.isEnabled == true { stages.append("AutoEQ") }
        if manualEnabled && manual != nil { stages.append("パラメトリックEQ") }
        stages += (outputEffects ?? []).filter { !$0.bypassed }.map(\.name)
        return stages
    }
}

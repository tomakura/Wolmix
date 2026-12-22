import SwiftUI

private struct MixSelectors: View {
    let engine: AudioEngine
    let uid: String
    let slot: MixSlot

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("設定の編集先").font(.caption).foregroundStyle(.secondary)
                Picker("設定の編集先", selection: Binding(get: { uid }, set: { engine.activateMix($0) })) {
                    ForEach(engine.outputDevices) { output in Text(output.name).tag(output.uid) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("プロファイル").font(.caption).foregroundStyle(.secondary)
                Picker("プロファイル", selection: Binding(get: { slot.id }, set: { engine.activateMix(uid, id: $0) })) {
                    ForEach(engine.settingsManager.mixBook.devices[uid] ?? []) { item in
                        Text(item.name).tag(item.id)
                    }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.lineLimit(1).truncationMode(.middle)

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
            }.lineLimit(1).truncationMode(.middle)
            if let current = engine.outputDevices.first(where: { $0.uid == engine.deviceVolumeMonitor.defaultDeviceUID }),
               current.uid != uid {
                Text("Macの既定出力：\(current.name)").font(.caption).lineLimit(1)
            }
            let tier = engine.outputVolumeBackend(for: device.id)
            let software = tier == .software
            let volume = engine.deviceVolumeMonitor.volumes[device.id].map { VolumeMapping.sliderFraction(forSystemGain: $0, tier: tier) }
            let gain = binding(\.outputGainDB, Float.zero)
            HStack(spacing: 10) {
                Label(software ? LocalizedStringKey("ソフトウェア音量") : LocalizedStringKey("デバイス音量"),
                      systemImage: "speaker.wave.2.fill").fixedSize()
                VStack(spacing: 4) {
                    LiquidGlassSlider(value: Binding(get: { volume ?? 1 }, set: {
                        engine.deviceVolumeMonitor.setVolume(for: device.id,
                            to: VolumeMapping.systemGain(forSliderFraction: $0, tier: tier))
                    }))
                    .accessibilityLabel(software ? Text("ソフトウェア音量") : Text("デバイス音量"))
                    .disabled(!software && volume == nil)
                    StereoMeter(source: isVisible ? MeterSource(uid: uid) {
                        engine.strip(uid: uid, appKey: nil)?.takePeaks() ?? .zero
                    } : nil)
                }
                Text(volume.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
                if engine.deviceVolumeMonitor.defaultDeviceUID != uid {
                    Button("既定にする") { engine.setDefaultOutputDevice(device.id) }
                } else {
                    Label("既定出力", systemImage: "checkmark").foregroundStyle(.secondary)
                }
            }.padding(.vertical, 3)
            if engine.deviceVolumeMonitor.muteStates[device.id] == true {
                HStack {
                    Label("デバイス全体が消音中", systemImage: "speaker.slash.fill").foregroundStyle(.orange)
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
                Toggle("ミックス消音", isOn: binding(\.outputMuted, false))
                ProcessingToggle(bypass: binding(\.bypass, false))
            }.toggleStyle(.switch).padding(.vertical, 2)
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
        var effects = false
    }
    private static let selection = Selection()
    static var window: NSWindow?
    static func show(_ engine: AudioEngine, appKey: String = "") {
        selection.key = appKey
        selection.effects = false
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: MixEditor(engine: engine, selection: selection)))
            panel.title = "Wolmix · EQ & FX"
            panel.isReleasedWhenClosed = false
            panel.setContentSize(NSSize(width: 940, height: 760))
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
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

    private var targets: [String: String] {
        var names: [String: String] = [:]
        for item in store.getPinnedAppInfo() { names[item.persistenceIdentifier] = item.displayName }
        for app in engine.apps { names[app.persistenceIdentifier] = app.name }
        if !selection.key.isEmpty && names[selection.key] == nil { names[selection.key] = selection.key }
        return names
    }
    private var store: SettingsManager { engine.settingsManager }
    var body: some View {
        let book = store.mixBook
        let names = targets
        let key = selection.key
        let effects = selection.effects
        if let uid = book.current, let slot = book.active(uid) {
            let name = engine.outputDevices.first { $0.uid == uid }?.name ?? uid
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 16) {
                    MixSelectors(engine: engine, uid: uid, slot: slot)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("処理対象").font(.caption).foregroundStyle(.secondary)
                        Picker("処理対象", selection: $selection.key) {
                            Text("出力全体").tag("")
                            ForEach(names.keys.sorted(), id: \.self) { id in
                                Text(names[id] ?? id).tag(id)
                            }
                        }.labelsHidden()
                    }.frame(width: 170)
                    MixProfileControls(engine: engine, uid: uid, output: name, slot: slot).id(slot.id)
                    Divider().frame(height: 24)
                    Picker("EQ / FX", selection: $selection.effects) {
                        Text("EQ").tag(false)
                        Text("FX").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }.padding(16)
                Divider()
                ProcessingStatus(engine: engine, uid: uid, slot: slot, key: key)
                GeometryReader { space in
                    ScrollView {
                        StripEditor(engine: engine, uid: uid, id: slot.id, key: key, effects: effects,
                                    graphHeight: max(270, space.size.height - 198))
                            .id("\(uid):\(slot.id):\(key)")
                    }

                }
            }.frame(minWidth: 840, minHeight: 560)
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
    private var store: SettingsManager { engine.settingsManager }
    private var mix: MixSnapshot { store.snapshot(for: uid) }
    private func edit(_ change: (inout MixSnapshot) -> Void) {
        store.editMix(uid, id: id, change: change)
        engine.refreshMixGraph()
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
        // Keep the comparison buffers alive across tab changes, but stop the FFT.
        ManualEQEditor(profile: manual, saved: key.isEmpty ? mix.manual : mix.appManual?[key],
                       processor: effects ? nil : engine.strip(uid: uid, appKey: key.isEmpty ? nil : key)?.manual,
                       graphHeight: graphHeight, isActive: !effects)
            .frame(height: effects ? 0 : nil).clipped()
            .allowsHitTesting(!effects).accessibilityHidden(effects)
        if effects {
            PluginChainView(slots: Binding(get: {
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
            })).padding(16)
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
            if normalize { stages.append(String(localized: "音量均一化")) }
            if let eq = curves[appKey], eq.isEnabled && eq.bandGains.contains(where: { $0 != 0 }) {
                stages.append(String(localized: "10バンドEQ"))
            }
            if compensate { stages.append(String(localized: "ラウドネス補正")) }
            if appManual?[appKey] != nil && disabledManualApps?.contains(appKey) != true {
                stages.append(String(localized: "パラメトリックEQ"))
            }
            stages += (appEffects?[appKey] ?? []).filter { !$0.bypassed }.map(\.name)
            stages.append(String(localized: "出力全体"))
        }
        if correction?.isEnabled == true { stages.append("AutoEQ") }
        if manualEnabled && manual != nil { stages.append(String(localized: "出力EQ")) }
        stages += (outputEffects ?? []).filter { !$0.bypassed }.map(\.name)
        return stages
    }
}

private struct ProcessingStatus: View {
    let engine: AudioEngine
    let uid: String
    let slot: MixSlot
    let key: String

    var body: some View {
        let store = engine.settingsManager
        let mix = store.snapshot(for: uid)
        let stages = mix.processingStages(appKey: key, normalize: store.appSettings.loudnessEqualizationEnabled,
                                          compensate: store.appSettings.loudnessCompensationEnabled)
        HStack {
            ProcessingToggle(bypass: Binding(get: { mix.bypass == true }, set: { bypass in
                store.editMix(uid, id: slot.id) { $0.bypass = bypass }
                engine.refreshMixGraph()
            })).toggleStyle(.switch).controlSize(.small)
            Divider().frame(height: 14)
            if mix.bypass == true {
                Text("全アプリと出力全体の音声処理がオフです").foregroundStyle(.orange)
            } else if stages.isEmpty {
                Text("処理なし").foregroundStyle(.secondary)
            } else {
                let path = stages.joined(separator: "  →  ")
                Text(path).lineLimit(2).help(path)
            }
            Spacer()
        }.font(.callout).padding(.horizontal, 16).padding(.vertical, 6)
    }
}

import SwiftUI

private struct MixSelectors: View {
    let engine: AudioEngine
    let uid: String
    let slot: MixSlot

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("編集中の出力").font(.caption).foregroundStyle(.secondary)
                Picker("編集中の出力", selection: Binding(get: { uid }, set: { engine.activateMix($0) })) {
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
                Button("詳細…") { MixWindow.show(engine) }.keyboardShortcut("e", modifiers: .command)
                    .fixedSize()
            }.lineLimit(1).truncationMode(.middle)
            let software = engine.outputVolumeBackend(for: device.id) == .software
            let volume = engine.deviceVolumeMonitor.volumes[device.id]
            let gain = binding(\.outputGainDB, Float.zero)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                GridRow {
                    Text(software ? LocalizedStringKey("ソフトウェア") : LocalizedStringKey("機器音量"))
                    Slider(value: Binding(get: { volume ?? 1 },
                        set: { engine.deviceVolumeMonitor.setVolume(for: device.id, to: $0) }), in: 0...1)
                        .accessibilityLabel(software ? Text("ソフトウェア音量") : Text("機器音量"))
                        .disabled(!software && volume == nil)
                    Text(volume.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                        .gridColumnAlignment(.trailing)
                }
                GridRow {
                    Text("出力ゲイン")
                    Slider(value: Binding(get: { gain.wrappedValue }, set: {
                        gain.wrappedValue = ($0 * 2).rounded() / 2
                    }), in: -60...24).accessibilityLabel("出力ゲイン")
                    HStack(spacing: 4) {
                        TextField("dB", value: Binding(get: { gain.wrappedValue }, set: {
                            if $0.isFinite { gain.wrappedValue = min(24, max(-60, $0)) }
                        }), format: .number.precision(.fractionLength(1)))
                        .multilineTextAlignment(.trailing).frame(width: 50).accessibilityLabel("出力ゲイン")
                        Text("dB").foregroundStyle(.secondary)
                    }
                }
            }.monospacedDigit()
            HStack(spacing: 14) {
                if engine.deviceVolumeMonitor.defaultDeviceUID != uid {
                    Button("既定にする") { engine.setDefaultOutputDevice(device.id) }
                } else { Text("既定出力").foregroundStyle(.secondary) }
                TimelineView(.periodic(from: .now, by: 1.0/20)) { _ in
                    let level = min(1, max(0, engine.strip(uid: uid, appKey: nil)?.level ?? 0))
                    Gauge(value: level) { EmptyView() }
                        .gaugeStyle(.linearCapacity).frame(width: 88)
                        .accessibilityLabel("出力レベル")
                }
                Spacer()
                Toggle("ミュート", isOn: binding(\.outputMuted, false))
                Toggle("全FX無効", isOn: binding(\.bypass, false))
            }
            if let error = store.storageError ?? engine.graphError {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
        }.font(.system(size: 12)).controlSize(.small)
    }
}

@MainActor
private enum MixWindow {
    static var window: NSWindow?
    static func show(_ engine: AudioEngine) {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: MixEditor(engine: engine)))
            panel.title = "Wolmix · EQ & FX"
            panel.appearance = NSAppearance(named: .darkAqua)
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
    @State private var key = ""
    private var store: SettingsManager { engine.settingsManager }
    var body: some View {
        let book = store.mixBook
        if let uid = book.current, let slot = book.active(uid) {
            let name = engine.outputDevices.first { $0.uid == uid }?.name ?? uid
            VStack(spacing: 0) {
                HStack(alignment: .bottom) {
                    MixSelectors(engine: engine, uid: uid, slot: slot)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("処理対象").font(.caption).foregroundStyle(.secondary)
                        Picker("処理対象", selection: $key) {
                            Text("出力全体").tag("")
                            ForEach(engine.apps) { app in
                                Text(app.name).tag(app.persistenceIdentifier)
                            }
                        }.labelsHidden()
                    }.frame(width: 170)
                    MixProfileControls(engine: engine, uid: uid, output: name, slot: slot).id(slot.id)
                }.padding(16)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        StripEditor(engine: engine, uid: uid, id: slot.id, key: key)
                            .id("\(slot.id):\(key)")
                        if let device = engine.outputDevices.first(where: { $0.uid == uid }),
                           engine.outputVolumeBackend(for: device.id) == .hardware,
                           engine.deviceVolumeMonitor.autoDetectedOutputVolumeBackend(for: device.id) == .hardware,
                           let level = engine.deviceVolumeMonitor.volumes[device.id] {
                            Toggle("起動・再接続時に機器の音量を復元", isOn: Binding(
                                get: { store.settings.restoredHardwareVolumes[uid] != nil },
                                set: { store.rememberHardwareVolume($0 ? level : nil, uid: uid) })).padding(.horizontal, 20)
                        }
                    }.padding(.bottom, 16)
                }
            }.frame(minWidth: 840, minHeight: 560)
            .background(Color(red: 0.105, green: 0.118, blue: 0.135))
            .environment(\.colorScheme, .dark)
        }
    }
}

private struct StripEditor: View {
    let engine: AudioEngine
    let uid: String
    let id: UUID
    let key: String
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
        ManualEQEditor(profile: manual, saved: key.isEmpty ? mix.manual : mix.appManual?[key], processor: engine.strip(uid: uid, appKey: key.isEmpty ? nil : key)?.manual)
        Divider()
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
        })).padding(.horizontal, 16)
    }
}

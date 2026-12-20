import SwiftUI

struct MixControls: View {
    let engine: AudioEngine
    let uid: String
    let output: String
    @State private var editing = false

    var body: some View {
        let book = engine.settingsManager.mixBook
        HStack {
            Text(output).lineLimit(1).truncationMode(.middle)
            Spacer()
            Menu(book.active(uid)?.name ?? "Default") {
                ForEach(book.devices[uid] ?? []) { slot in
                    Button(slot.name) { engine.activateMix(uid, id: slot.id) }
                }
            }.fixedSize()
            Button("Mix / EQ") { editing = true }
                .popover(isPresented: $editing) {
                    MixEditor(engine: engine, uid: uid, output: output)
                        .id(book.selected[uid])
                }
        }
        .font(.system(size: 12, weight: .medium))
        .disabled(book.current != uid)
    }
}

private struct MixEditor: View {
    let engine: AudioEngine
    let uid: String
    let output: String
    @State private var label = ""
    @State private var invalid = false
    @State private var bands: [AutoEQFilter] = []
    @State private var preamp = 0.0
    @State private var enabled = false
    @Environment(\.dismiss) private var dismiss

    private func commit() {
        let profile = AutoEQProfile(id: "wolmix-manual", name: "Wolmix PEQ", source: .imported,
                                    preampDB: Float(preamp), filters: bands)
        engine.updateManualCurve(profile, enabled: enabled, uid: uid)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(output).font(.headline).lineLimit(1)
                Spacer()
                Button("完了") { dismiss() }
            }
            HStack {
                TextField("新しいプロファイル名", text: $label)
                Button("現在の設定を複製") {
                    guard let id = engine.settingsManager.duplicateMix(label) else { invalid = true; return }
                    engine.activateMix(uid, id: id)
                    dismiss()
                }
            }
            if invalid { Text("重複しない名前を1〜64文字で入力してください。").foregroundStyle(.red) }
            Divider()
            Toggle("手動パラメトリックEQ", isOn: $enabled)
                .disabled(bands.isEmpty)
            Text("有効時はAutoEQに代わって適用。プリアンプの有効設定はAutoEQと共通です。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Preamp")
                Slider(value: $preamp, in: -24...0, step: 0.5)
                Text(String(format: "%.1f dB", preamp)).monospacedDigit()
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(bands.indices, id: \.self) { index in
                        let band = bands[index]
                        HStack {
                            Menu(band.type == .peaking ? "Peak" : band.type == .lowShelf ? "Low" : "High") {
                                Button("Peak") { replace(index, type: .peaking) }
                                Button("Low Shelf") { replace(index, type: .lowShelf) }
                                Button("High Shelf") { replace(index, type: .highShelf) }
                            }.frame(width: 74)
                            number("Hz", band.frequency, 20...20000) { replace(index, frequency: $0) }
                            number("dB", Double(band.gainDB), -24...24) { replace(index, gain: Float($0)) }
                            number("Q", band.q, 0.1...20) { replace(index, q: $0) }
                            Button {
                                bands.remove(at: index)
                                if bands.isEmpty { enabled = false }
                            } label: { Image(systemName: "trash") }.accessibilityLabel("バンドを削除")
                        }
                    }
                }
            }.frame(height: 180)
            Button("＋ バンドを追加") {
                bands.append(AutoEQFilter(type: .peaking, frequency: 1000, gainDB: 0, q: 1))
            }.disabled(bands.count >= AutoEQProfile.maxFilters)
        }
        .padding(18).frame(width: 470)
        .onAppear {
            let curve = engine.settingsManager.editableCurve
            bands = curve?.filters ?? []
            preamp = Double(curve?.preampDB ?? 0)
            enabled = engine.settingsManager.manualCurve(uid) != nil
        }
        .onChange(of: bands) { commit() }
        .onChange(of: enabled) { commit() }
        .onChange(of: preamp) { commit() }
    }

    private func number(_ unit: String, _ value: Double, _ range: ClosedRange<Double>,
                        _ action: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 3) {
            TextField(unit, value: Binding(get: { value }, set: { v in
                if v.isFinite { action(min(range.upperBound, max(range.lowerBound, v))) }
            }), format: .number.grouping(.never)).frame(width: 58)
            Text(unit).font(.caption)
        }
    }

    private func replace(_ i: Int, type: AutoEQFilter.FilterType? = nil,
                         frequency: Double? = nil, gain: Float? = nil, q: Double? = nil) {
        guard bands.indices.contains(i) else { return }
        let b = bands[i]
        bands[i] = AutoEQFilter(type: type ?? b.type, frequency: frequency ?? b.frequency,
                                gainDB: gain ?? b.gainDB, q: q ?? b.q)
    }
}

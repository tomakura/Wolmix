import SwiftUI

struct PluginChainView: View {
    @Binding var slots: [PluginSlot]
    @State private var history = DeletionHistory<PluginSlot>()
    @State private var catalog = PluginDescriptor.catalog
    @State private var query = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("エフェクト一覧").font(.headline)
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    if !catalog.isEmpty { Button("スキャン") { scan() }.disabled(busy) }
                }
                if UserDefaults.standard.stringArray(forKey: PluginHost.quarantineKey)?.isEmpty == false {
                    Button("隔離を解除して再試行") { scan(retry: true) }.disabled(busy)
                }
                if !message.isEmpty {
                    Text(message).font(.caption).textSelection(.enabled)
                }
                if catalog.isEmpty {
                    Button("エフェクトをスキャン", systemImage: "magnifyingglass") { scan() }
                        .buttonStyle(.borderedProminent).disabled(busy)
                    Text("スキャンして利用可能なエフェクトを探します。")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    TextField("エフェクトを検索", text: $query)
                    let matches = catalog.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                    if matches.isEmpty { Text("一致するエフェクトがありません").foregroundStyle(.secondary) }
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(matches) { item in
                                Button { slots.append(item.slot) } label: {
                                    HStack {
                                        Text(item.name).lineLimit(1).help(item.name)
                                        Spacer()
                                        Text(item.format).font(.caption).foregroundStyle(.secondary)
                                        Image(systemName: "plus").foregroundStyle(Color.accentColor)
                                    }.padding(.vertical, 8).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(busy).help("エフェクトを追加")
                                Divider()
                            }
                        }
                    }.frame(height: 360)
                }
            }.frame(width: 258, alignment: .leading)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("処理順").font(.headline)
                    Spacer()
                    if history.canUndo {
                        Button("削除を取り消す", systemImage: "arrow.uturn.backward") {
                            history.undo(in: &slots)
                        }.keyboardShortcut("z", modifiers: .command).disabled(busy)
                    }
                }.frame(height: 24)
                Divider()
                if slots.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform.path").font(.largeTitle)
                        if catalog.isEmpty {
                            Text("スキャン後、一覧からエフェクトを追加できます。")
                        } else {
                            Text("左の一覧からエフェクトを追加してください。")
                        }
                        Text("追加したエフェクトは上から順に処理されます。").font(.caption)
                    }.foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 240)
                }
                ForEach(slots) { slot in
                    if let index = slots.firstIndex(where: { $0.id == slot.id }) {
                        HStack {
                            Text(String(index + 1)).monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 22)
                            row(slot, index)
                        }
                        Divider()
                    }
                }
                if !slots.isEmpty {
                    Text("設定画面を閉じると変更が保存されます。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(6)
    }

    private func row(_ slot: PluginSlot, _ index: Int) -> some View {
        let descriptor = catalog.first { $0.id == slot.identifier && $0.format == slot.format }
        return HStack {
            VStack(alignment: .leading) {
                Text("\(slot.name) (\(slot.format))")
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(descriptor == nil ? String(localized: "欠損・バイパス") : slot.bypassed ? String(localized: "バイパス") :
                         PluginChain.status(slot.id) ?? String(localized: "未起動"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(slot.bypassed ? String(localized: "有効にする") : String(localized: "バイパス")) { slots[index].bypassed.toggle() }
            Button("設定") { if let descriptor { edit(slot, descriptor) } }.disabled(descriptor == nil)
            Button("上へ", systemImage: "arrow.up") { slots.swapAt(index, index - 1) }
                .labelStyle(.iconOnly).disabled(index == 0)
            Button("下へ", systemImage: "arrow.down") { slots.swapAt(index, index + 1) }
                .labelStyle(.iconOnly).disabled(index + 1 == slots.count)
            Button("削除", systemImage: "trash", role: .destructive) {
                history.delete(at: index, from: &slots)
            }
                .labelStyle(.iconOnly)
        }.disabled(busy)
    }

    private func scan(retry: Bool = false) {
        busy = true
        message = String(localized: "スキャン中…")
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached { try PluginHost.scan(retry: retry) }.value
                catalog = result.0
                message = ([String(localized: "\(catalog.count) 件のエフェクト")] + result.1).joined(separator: "\n")
            } catch { message = error.localizedDescription }
        }
    }

    private func edit(_ slot: PluginSlot, _ descriptor: PluginDescriptor) {
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached {
                    try PluginChain.edit(slot, descriptor: descriptor)
                }.value
                guard let index = slots.firstIndex(of: slot) else {
                    throw PluginFailure(String(localized: "編集中に対象が変わったため、変更を保存できませんでした。"))
                }
                slots[index].state = data
            } catch { message = error.localizedDescription }
        }
    }
}

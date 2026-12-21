import SwiftUI

struct PluginChainView: View {
    @Binding var slots: [PluginSlot]
    @State private var catalog = PluginDescriptor.catalog
    @State private var query = ""
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        GroupBox("AU / VST3") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("エフェクトを検索", text: $query)
                    Menu("追加") {
                        ForEach(catalog.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { item in
                            Button("\(item.name) (\(item.format))") { slots.append(item.slot) }
                        }
                    }.disabled(catalog.isEmpty || busy)
                    Button("スキャン") { scan() }.disabled(busy)
                    if UserDefaults.standard.stringArray(forKey: PluginHost.quarantineKey)?.isEmpty == false {
                        Button("隔離を解除して再試行") { scan(retry: true) }.disabled(busy)
                    }
                    if busy { ProgressView().controlSize(.small) }
                }
                if slots.isEmpty && !busy && message.isEmpty {
                    Text(catalog.isEmpty ? LocalizedStringKey("スキャンして利用可能なエフェクトを探します。") :
                        LocalizedStringKey("追加したエフェクトは上から順に処理されます。"))
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 32)
                }
                if !message.isEmpty {
                    Text(message).font(.caption).textSelection(.enabled)
                }
                ForEach(slots) { slot in
                    if let index = slots.firstIndex(where: { $0.id == slot.id }) {
                        row(slot, index)
                    }
                }
                if !slots.isEmpty {
                    Text("設定画面を閉じると変更が保存されます。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(4)
        }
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
            Button("削除", systemImage: "trash", role: .destructive) { slots.remove(at: index) }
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

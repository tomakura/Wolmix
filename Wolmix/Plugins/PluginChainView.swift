import SwiftUI

struct PluginChainView: View {
    private enum FormatFilter: String, CaseIterable, Identifiable {
        case all = "すべて"
        case vst3 = "VST3"
        case au = "AU"
        var id: String { rawValue }
        var formatCode: String? {
            switch self {
            case .all: return nil
            case .vst3: return "VST3"
            case .au: return "AU"
            }
        }
    }

    @Binding var slots: [PluginSlot]
    @Binding var history: EditHistory<[PluginSlot]>
    var isActive: Bool = true
    var builtInEQStages: [String] = []
    var onOpenEQ: (() -> Void)? = nil

    @State private var catalog = PluginDescriptor.catalog
    @State private var quarantined = PluginHost.quarantinedCandidates
    @State private var query = ""
    @State private var formatFilter: FormatFilter = .all
    @State private var collapsedCategories: Set<PluginCategory> = []
    @State private var showFailedPopover = false
    @State private var busy = false
    @State private var statusMessage = ""

    private var groupedCatalog: [PluginGroup] {
        let all = PluginGroup.group(catalog, formatFilter: formatFilter.formatCode)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter { group in
            group.name.localizedCaseInsensitiveContains(q)
                || (group.manufacturer?.localizedCaseInsensitiveContains(q) == true)
                || group.category.localizedTitle.localizedCaseInsensitiveContains(q)
        }
    }

    private var categorizedGroups: [(category: PluginCategory, groups: [PluginGroup])] {
        let byCategory = Dictionary(grouping: groupedCatalog, by: \.category)
        return PluginCategory.allCases.compactMap { cat in
            guard let items = byCategory[cat], !items.isEmpty else { return nil }
            return (cat, items)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            // Left: Categorized & deduplicated plugin browser
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("エフェクト一覧").font(.headline)
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    if !catalog.isEmpty {
                        Button {
                            scan()
                        } label: {
                            HStack(spacing: 4) {
                                LucideIcon(name: .refreshCw, size: 12)
                                Text("スキャン")
                            }
                        }
                        .disabled(busy)
                    }
                }

                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if catalog.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            scan()
                        } label: {
                            HStack(spacing: 6) {
                                LucideIcon(name: .search, size: 13)
                                Text("エフェクトをスキャン")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                        Text("スキャンして利用可能なAU・VST3エフェクトを探します。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 8)
                } else {
                    HStack(spacing: 6) {
                        LucideIcon(name: .search, size: 13)
                            .foregroundStyle(.secondary)
                        TextField("名前・メーカー・カテゴリで検索", text: $query)
                            .textFieldStyle(.plain)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                LucideIcon(name: .x, size: 11)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

                    Picker("形式", selection: $formatFilter) {
                        ForEach(FormatFilter.allCases) { option in
                            Text(LocalizedStringKey(option.rawValue)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)

                    let sections = categorizedGroups
                    if sections.isEmpty {
                        Text("一致するエフェクトがありません")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 12)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(sections, id: \.category) { section in
                                    let isCollapsed = collapsedCategories.contains(section.category) && query.isEmpty
                                    Button {
                                        if isCollapsed {
                                            collapsedCategories.remove(section.category)
                                        } else {
                                            collapsedCategories.insert(section.category)
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            LucideIcon(name: isCollapsed ? .chevronRight : .chevronDown, size: 11)
                                                .foregroundStyle(.secondary)
                                            Text(section.category.localizedTitle)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Spacer()
                                            Text("\(section.groups.count)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                        }
                                        .padding(.vertical, 6)
                                        .padding(.horizontal, 4)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if !isCollapsed {
                                        ForEach(section.groups) { group in
                                            pluginGroupRow(group)
                                            Divider().opacity(0.5)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(height: 360)
                    }
                }

                // Subtle, understandable failed/skipped plugin popover trigger (no exit-code wall)
                if !quarantined.isEmpty {
                    Divider()
                    Button {
                        showFailedPopover.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            LucideIcon(name: .alertTriangle, size: 12)
                                .foregroundStyle(DesignTokens.Colors.warningText)
                            Text("読み込み失敗（\(quarantined.count)件）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            LucideIcon(name: .chevronRight, size: 11)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showFailedPopover, arrowEdge: .trailing) {
                        failedPluginsPopover
                    }
                }
            }
            .frame(width: 280, alignment: .leading)

            Divider()

            // Right: Active FX Chain
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("エフェクトチェーン").font(.headline)
                    Spacer()
                    if !slots.isEmpty {
                        Text("\(slots.count)件")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }.frame(height: 24)
                Divider()

                // Built-in EQ stages run before FX plugins in the DSP pipeline
                builtInEQRow
                Divider()

                if slots.isEmpty {
                    VStack(spacing: 10) {
                        LucideIcon(name: .audioWaveform, size: 28, strokeWidth: 1.6)
                        if catalog.isEmpty {
                            Text("スキャン後、一覧からエフェクトを追加できます。")
                        } else {
                            Text("左の一覧からエフェクトを追加してください。")
                        }
                        Text("追加したエフェクトは上から順に処理されます（⌘Z / ⇧⌘Z で元に戻す・やり直し）。")
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 240)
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
                    Text("プラグイン設定画面を閉じると変更が保存されます。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(6)
        .background(
            EditorKeyboardMonitor(
                isActive: isActive && !busy,
                onUndo: performUndo,
                onRedo: performRedo
            )
        )
    }

    @ViewBuilder
    private func pluginGroupRow(_ group: PluginGroup) -> some View {
        HStack(spacing: 6) {
            Button {
                addPlugin(group.preferred)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let manufacturer = group.manufacturer, !manufacturer.isEmpty {
                        Text(manufacturer)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .help("\(group.name) を追加（\(group.preferred.format)）")

            if group.variants.count > 1 {
                // Single deduplicated row with compact format buttons (VST3 / AU)
                HStack(spacing: 4) {
                    ForEach(group.variants) { variant in
                        Button {
                            addPlugin(variant)
                        } label: {
                            Text(variant.format)
                                .font(.system(size: 9, weight: .medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .help("\(group.name)（\(variant.format)）を追加")
                    }
                }
            } else {
                Text(group.preferred.format)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Button {
                    addPlugin(group.preferred)
                } label: {
                    LucideIcon(name: .plus, size: 13)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .help("\(group.name) を追加")
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
    }

    private var failedPluginsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                LucideIcon(name: .alertTriangle, size: 14)
                    .foregroundStyle(DesignTokens.Colors.warningText)
                Text("読み込めなかったプラグイン")
                    .font(.headline)
            }
            Text("スキャン中に応答しなかったか、認証待ち・クラッシュ等で失敗したプラグインです。次回以降のスキャンを高速化するため一時的にスキップしています。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(quarantined, id: \.self) { raw in
                        Text(PluginHost.friendlyCandidateName(raw))
                            .font(.caption.monospaced())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
            .padding(8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))

            HStack {
                Spacer()
                Button {
                    showFailedPopover = false
                    scan(retry: true)
                } label: {
                    HStack(spacing: 5) {
                        LucideIcon(name: .refreshCw, size: 12)
                        Text("失敗したプラグインを再スキャン")
                    }
                }
                .disabled(busy)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private var builtInEQRow: some View {
        HStack(spacing: 8) {
            LucideIcon(name: .slidersHorizontal, size: 13)
                .foregroundStyle(builtInEQStages.isEmpty ? Color.secondary : Color.accentColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("内蔵EQ")
                        .font(.callout.weight(.medium))
                    Text("前段固定")
                        .font(.system(size: 10))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.secondary)
                }
                if builtInEQStages.isEmpty {
                    Text("オフ")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    HStack(spacing: 5) {
                        ForEach(Array(builtInEQStages.enumerated()), id: \.offset) { idx, stage in
                            if idx > 0 {
                                LucideIcon(name: .chevronRight, size: 9)
                                    .foregroundStyle(.tertiary)
                            }
                            Text(LocalizedStringKey(stage))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Spacer()

            if let onOpenEQ {
                Button("EQを開く", action: onOpenEQ)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
    }

    private func row(_ slot: PluginSlot, _ index: Int) -> some View {
        let descriptor = catalog.first { $0.identifier == slot.identifier && $0.format == slot.format }
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(slot.name)
                    Text(slot.format)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.secondary)
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(descriptor == nil ? String(localized: "欠損・バイパス") : slot.bypassed ? String(localized: "バイパス") :
                         PluginChain.status(slot.id) ?? String(localized: "待機中"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(slot.bypassed ? String(localized: "有効にする") : String(localized: "バイパス")) {
                mutateSlots { $0[index].bypassed.toggle() }
            }
            Button("設定") { if let descriptor { edit(slot, descriptor) } }.disabled(descriptor == nil)
            Button {
                mutateSlots { $0.swapAt(index, index - 1) }
            } label: {
                LucideIcon(name: .arrowUp, size: 13)
            }
            .disabled(index == 0)
            .accessibilityLabel("上へ")

            Button {
                mutateSlots { $0.swapAt(index, index + 1) }
            } label: {
                LucideIcon(name: .arrowDown, size: 13)
            }
            .disabled(index + 1 == slots.count)
            .accessibilityLabel("下へ")

            Button(role: .destructive) {
                mutateSlots { $0.remove(at: index) }
            } label: {
                LucideIcon(name: .trash2, size: 13)
            }
            .accessibilityLabel("削除")
        }.disabled(busy)
    }

    private func addPlugin(_ descriptor: PluginDescriptor) {
        mutateSlots { $0.append(descriptor.slot) }
    }

    private func mutateSlots(_ change: (inout [PluginSlot]) -> Void) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        let before = slots
        var next = slots
        change(&next)
        guard next != before else { return }
        history.record(before, replacing: next)
        slots = next
    }

    private func performUndo() -> Bool {
        guard let previous = history.undo(current: slots) else { return false }
        slots = previous
        return true
    }

    private func performRedo() -> Bool {
        guard let next = history.redo(current: slots) else { return false }
        slots = next
        return true
    }

    private func scan(retry: Bool = false) {
        busy = true
        statusMessage = String(localized: "スキャン中…")
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached { try PluginHost.scan(retry: retry) }.value
                catalog = result.0
                quarantined = PluginHost.quarantinedCandidates
                let groupCount = PluginGroup.group(catalog).count
                statusMessage = String(localized: "\(groupCount) 件のエフェクトを検出しました")
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func edit(_ slot: PluginSlot, _ descriptor: PluginDescriptor) {
        busy = true
        statusMessage = ""
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached {
                    try PluginChain.edit(slot, descriptor: descriptor)
                }.value
                guard let index = slots.firstIndex(of: slot) else {
                    throw PluginFailure(String(localized: "編集中に対象が変わったため、変更を保存できませんでした。"))
                }
                mutateSlots { $0[index].state = data }
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }
}

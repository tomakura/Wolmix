import SwiftUI
import UniformTypeIdentifiers

struct MixProfileControls: View {
    let engine: AudioEngine
    let uid: String
    let output: String
    let slot: MixSlot
    private enum Action: String, Identifiable {
        case create = "新規", duplicate = "複製", rename = "改名"
        var id: String { rawValue }
    }
    @State private var action: Action?
    @State private var label = ""
    @State private var deleteFailed = false
    @State private var confirmingDelete = false
    @State private var message: String?

    private var store: SettingsManager { engine.settingsManager }
    private var isCurrent: Bool {
        store.mixBook.current == uid && store.mixBook.selected[uid] == slot.id
    }

    var body: some View {
        let book = store.mixBook
        let otherDevices = book.devices.keys.filter { $0 != uid }.sorted()
        let replacement = book.devices[uid]?.first { $0.id != slot.id }
        Menu {
                Button("新規") { label = ""; action = .create }
                Menu("プリセットから作成") {
                    ForEach(AutoEQProfile.ManualPreset.all.filter { $0.id != "flat" }) { preset in
                        Button(preset.displayName) {
                            var mix = MixSnapshot()
                            mix.manual = preset.profile
                            mix.manualEnabled = true
                            prepare(MixArchive(name: preset.displayName, mix: mix))
                        }
                    }
                }
                Button("複製") { label = slot.name; action = .duplicate }
                Button("改名") { label = slot.name; action = .rename }
                Divider()
                Button("書き出し…") { exportProfile() }
                Button("読み込み…") { importProfile() }
                Button("FineTuneの設定をコピー…") { importFineTune() }
                Menu("旧UIDからコピー") {
                    ForEach(otherDevices, id: \.self) { source in
                        Menu(source) {
                            ForEach(book.devices[source] ?? []) { profile in
                                Button(profile.name) {
                                    prepare(MixArchive(name: profile.name, mix: profile.mix))
                                }
                            }
                        }
                    }
                }.disabled(otherDevices.isEmpty)
                Divider()
                Button("削除…", role: .destructive) { confirmingDelete = true }
                    .disabled(replacement == nil)
        } label: {
            Image(nsImage: LucideIcon.nsImage(for: .ellipsis, size: 14))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("プロファイル管理")
        .accessibilityLabel("プロファイル管理")
        .disabled(!isCurrent)
        .alert("削除できませんでした。", isPresented: $deleteFailed) {}
        .sheet(item: $action, onDismiss: { message = nil }) { operation in
            VStack(alignment: .leading, spacing: 14) {
                Text(LocalizedStringKey(operation.rawValue)).font(.headline)
                TextField("プロファイル名", text: $label)
                if let message { Text(message).foregroundStyle(.red).font(.caption) }
                HStack {
                    Spacer()
                    Button("キャンセル") { action = nil; message = nil }.keyboardShortcut(.cancelAction)
                    Button(LocalizedStringKey(operation.rawValue)) {
                        guard isCurrent else { action = nil; return }
                        switch operation {
                        case .create: activate(store.addMix(label))
                        case .duplicate: activate(store.duplicateMix(label))
                        case .rename:
                            guard store.renameMix(slot.id, to: label) else { invalidName(); return }
                            message = nil
                            action = nil
                        }
                    }.keyboardShortcut(.defaultAction)
                    .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || label.count > 64)
                }
            }.padding(20).frame(width: 340)
        }
        .alert("「\(output)」の「\(slot.name)」を削除しますか？", isPresented: $confirmingDelete) {
            Button("削除", role: .destructive) {
                guard isCurrent, let replacement else { return }
                engine.activateMix(uid, id: replacement.id)
                if !store.removeInactiveMix(slot.id) { deleteFailed = true }
            }
            Button("キャンセル", role: .cancel) {}
        }
    }

    private func invalidName() {
        message = String(localized: "重複しない名前を1〜64文字で入力してください。")
    }

    private func activate(_ id: UUID?) {
        guard let id else { invalidName(); return }
        action = nil
        engine.activateMix(uid, id: id)
    }

    private func prepare(_ archive: MixArchive) {
        // A file panel can dismiss the menu-bar popup. Finish the import independently.
        let alert = NSAlert()
        alert.messageText = String(localized: "「\(output)」に追加して切り替えますか？")
        alert.informativeText = String(localized: "プロファイル名を入力してください。")
        let field = NSTextField(string: archive.name)
        field.frame.size = NSSize(width: 300, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: String(localized: "追加"))
        alert.addButton(withTitle: String(localized: "キャンセル"))
        while alert.runModal() == .alertFirstButtonReturn {
            guard isCurrent else {
                let warning = NSAlert()
                warning.messageText = String(localized: "出力またはプロファイルが変わったため、読み込みを中止しました。")
                warning.runModal()
                return
            }
            if let id = store.addMix(field.stringValue, snapshot: archive.mix) {
                engine.activateMix(uid, id: id)
                return
            }
            alert.informativeText = String(localized: "重複しない名前を1〜64文字で入力してください。")
        }
    }

    private func importFineTune() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.directoryURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("FineTune")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["appVolumes"] != nil else { throw CocoaError(.fileReadCorruptFile) }
            let source = try SettingsFile(url: url).decode(data)
            let mix = MixSnapshot(volumes: source.appVolumes, mutes: source.appMutes,
                                  boosts: source.appBoosts, curves: source.appEQSettings,
                                  correction: source.deviceAutoEQ[uid])
            prepare(try MixArchive.read(MixArchive(name: "FineTune", mix: mix).encode()))
        } catch { NSAlert(error: error).runModal() }
    }

    private func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let archive = try MixArchive.read(Data(contentsOf: url))
            prepare(archive)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func exportProfile() {
        guard let archive = store.currentArchive() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = archive.name + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try archive.encode().write(to: url, options: .atomic)
            message = nil
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

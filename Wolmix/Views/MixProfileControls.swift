import SwiftUI
import UniformTypeIdentifiers

struct MixProfileControls: View {
    let engine: AudioEngine
    let uid: String
    let output: String
    let slot: MixSlot
    @State private var label = ""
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
        HStack {
            TextField("プロファイル名", text: $label)
            Button("新規") { activate(store.addMix(label)) }
            Button("複製") { activate(store.duplicateMix(label)) }
            Button("改名") {
                if store.renameMix(slot.id, to: label) {
                    label = ""
                    message = nil
                } else { invalidName() }
            }
            Menu("その他") {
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
            }.fixedSize()
        }
        .disabled(!isCurrent)
        .alert("「\(output)」の「\(slot.name)」を削除しますか？", isPresented: $confirmingDelete) {
            Button("削除", role: .destructive) {
                guard isCurrent, let replacement else { return }
                engine.activateMix(uid, id: replacement.id)
                if !store.removeInactiveMix(slot.id) { message = String(localized: "削除できませんでした。") }
            }
            Button("キャンセル", role: .cancel) {}
        }
        if let message { Text(message).foregroundStyle(.red).font(.caption) }
    }

    private func invalidName() {
        message = String(localized: "重複しない名前を1〜64文字で入力してください。")
    }

    private func activate(_ id: UUID?) {
        guard let id else { invalidName(); return }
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

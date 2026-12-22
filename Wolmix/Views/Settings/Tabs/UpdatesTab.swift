import SwiftUI

@MainActor
struct UpdatesTab: View {
    var settings: SettingsManager?
    @State private var checker = UpdateChecker.shared

    var body: some View {
        VStack(spacing: 10) {
            Text("Software Updates").font(.headline)

            if let settings {
                Toggle("アップデートを自動的に確認", isOn: Binding(
                    get: { settings.appSettings.autoCheckUpdates },
                    set: { settings.appSettings.autoCheckUpdates = $0 }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await checker.checkNow() }
                } label: {
                    HStack(spacing: 5) {
                        LucideIcon(name: .refreshCw, size: 12)
                        Text("アップデートを確認")
                    }
                }
                .controlSize(.small)
                .disabled(checker.state == .checking)

                Link(destination: URL(string: "https://github.com/tomakura/Wolmix/releases")!) {
                    HStack(spacing: 4) {
                        Text("GitHub Releases")
                        LucideIcon(name: .externalLink, size: 11)
                    }
                }
            }

            statusView
                .font(.caption)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .font(.callout)
    }

    @ViewBuilder
    private var statusView: some View {
        switch checker.state {
        case .idle:
            if let last = checker.lastChecked {
                Text("最終確認：\(last.formatted(date: .abbreviated, time: .shortened))")
                    .foregroundStyle(.secondary)
            } else {
                Text("GitHub Releases から最新バージョンを確認できます。")
                    .foregroundStyle(.secondary)
            }
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("確認中…").foregroundStyle(.secondary)
            }
        case .upToDate(let current):
            HStack(spacing: 4) {
                LucideIcon(name: .check, size: 12).foregroundStyle(.green)
                Text("最新バージョンです（v\(current)）").foregroundStyle(.secondary)
            }
        case .available(let info):
            VStack(spacing: 6) {
                Text("新しいバージョン v\(info.version) が利用可能です")
                    .fontWeight(.medium)
                HStack(spacing: 8) {
                    Button {
                        Task { await checker.downloadAndReveal(info) }
                    } label: {
                        HStack(spacing: 4) {
                            LucideIcon(name: .download, size: 12)
                            Text("ダウンロード")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Link("リリースノートを見る", destination: info.htmlURL)
                }
            }
        case .downloading(let name):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("\(name) をダウンロード中…").foregroundStyle(.secondary)
            }
        case .downloaded(let fileURL):
            Text("\(fileURL.lastPathComponent) をダウンロードしました（Finderで表示済み）")
                .foregroundStyle(.secondary)
        case .failed(let message):
            Text(message)
                .foregroundStyle(DesignTokens.Colors.warningText)
        }
    }
}

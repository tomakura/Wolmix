import UserNotifications
// Wolmix/Views/Settings/Tabs/GeneralTab.swift
import SwiftUI

@MainActor
struct GeneralTab: View {
    @Bindable var settings: SettingsManager
    let onResetAll: () -> Void

    @State private var showResetConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                generalSection
                menuBarSection
                dataSection
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.visible)
        .scrollIndicatorsFlash(onAppear: true)
        .confirmationDialog(
            "Reset all settings?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) { onResetAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("すべてのプロファイルと自作のEQプリセットを削除し、アプリごとの音量・消音・出力先、アプリの固定・非表示、デバイスの優先順位、ショートカットなどを初期化します。この操作は取り消せません。\n\n残したいプロファイルは、キャンセルして「プロファイル管理」から1つずつ書き出してください。")
        }
    }

    // MARK: - General

    private var generalSection: some View {
        SettingsSection("General") {
            SettingsRow(
                "Launch at Login",
                description: "Start Wolmix when you log in"
            ) {
                Toggle("", isOn: $settings.appSettings.launchAtLogin)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            SettingsRowDivider()
            SettingsRow(
                "Theme",
                description: "Match macOS, or lock to Light or Dark"
            ) {
                ThemeTilePicker(selection: $settings.appSettings.appearance)
            }
            SettingsRowDivider()
            SettingsRow(
                "Device Disconnect Alerts",
                description: "Show notification when an audio device disconnects"
            ) {
                Toggle("", isOn: $settings.appSettings.showDeviceDisconnectAlerts)
                    .onChange(of: settings.appSettings.showDeviceDisconnectAlerts) { _, enabled in
                        guard enabled else { return }
                        Task {
                            do {
                                settings.appSettings.showDeviceDisconnectAlerts = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                            } catch {
                                settings.appSettings.showDeviceDisconnectAlerts = false
                                NSApp.presentError(error)
                            }
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
        }
    }

    // MARK: - Menu Bar

    private var menuBarSection: some View {
        SettingsSection("Menu Bar") {
            SettingsRow(
                "Icon Style",
                description: "How Wolmix appears in your menu bar"
            ) {
                IconStyleSegmentedControl(selection: $settings.appSettings.menuBarIconStyle)
            }
            SettingsRowDivider()
            SettingsRow(
                "Popup Size",
                description: "Adjust the width and spacing of the mixer."
            ) {
                PopupSizeTilePicker(selection: $settings.appSettings.popupSize)
            }
        }
    }

    // MARK: - Data

    private var dataSection: some View {
        SettingsSection("Data") {
            SettingsRow(
                "Reset All Settings",
                description: "プロファイルも削除されます。必要なものは「プロファイル管理」から事前に書き出してください。"
            ) {
                Button(role: .destructive) {
                    showResetConfirmation = true
                } label: {
                    Text("Reset")
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.small)
            }
            SettingsRowDivider()
            SettingsRow(
                "Wolmixを終了",
                description: "アプリを完全に終了します（⌘Q）"
            ) {
                Button {
                    NSApp.terminate(nil)
                } label: {
                    HStack(spacing: 5) {
                        LucideIcon(name: .power, size: 12)
                        Text("終了")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
}

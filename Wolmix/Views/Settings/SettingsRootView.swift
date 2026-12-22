// Wolmix/Views/Settings/SettingsRootView.swift
import SwiftUI

@MainActor
struct SettingsRootView: View {
    @Bindable var settings: SettingsManager
    @Bindable var audioEngine: AudioEngine
    @Bindable var deviceVolumeMonitor: DeviceVolumeMonitor
    @Bindable var accessibility: AccessibilityPermissionService
    @Bindable var mediaKeyStatus: MediaKeyStatus
    let mediaKeyMonitor: MediaKeyMonitor
    let shortcutsRegistry: ShortcutsRegistry

    enum Section: String, Hashable, CaseIterable, Identifiable {
        case general, audio, shortcuts, about
        var id: Self { self }
    }

    @State private var selection: Section = .general

    var body: some View {
        TabView(selection: $selection) {
            GeneralTab(
                settings: settings,
                onResetAll: {
                    audioEngine.handleSettingsReset()
                    deviceVolumeMonitor.setSystemFollowDefault()
                }
            )
            .tabItem {
                Label { Text("General") } icon: { Image(nsImage: LucideIcon.nsImage(for: .settings, size: 15)) }
            }
            .tag(Section.general)

            AudioTab(
                settings: settings,
                audioEngine: audioEngine,
                deviceVolumeMonitor: deviceVolumeMonitor
            )
            .tabItem {
                Label { Text("Audio") } icon: { Image(nsImage: LucideIcon.nsImage(for: .volume2, size: 15)) }
            }
            .tag(Section.audio)

            ShortcutsTab(
                settings: settings,
                accessibility: accessibility,
                mediaKeyStatus: mediaKeyStatus,
                mediaKeyMonitor: mediaKeyMonitor,
                shortcutsRegistry: shortcutsRegistry
            )
            .tabItem {
                Label { Text("Shortcuts") } icon: { Image(nsImage: LucideIcon.nsImage(for: .command, size: 15)) }
            }
            .tag(Section.shortcuts)

            AboutTab(settings: settings)
                .tabItem {
                    Label { Text("About") } icon: { Image(nsImage: LucideIcon.nsImage(for: .info, size: 15)) }
                }
                .tag(Section.about)
        }
        .frame(width: 720, height: 560)
        .preferredColorScheme(settings.appSettings.appearance.swiftUIColorScheme)
        .background(WindowAppearanceBridge(appearance: settings.appSettings.appearance.nsAppearance))
        .background(WindowTitleBridge(title: "Wolmix Settings"))
    }
}

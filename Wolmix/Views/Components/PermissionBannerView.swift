// Wolmix/Views/Components/PermissionBannerView.swift
import SwiftUI

struct PermissionBannerView: View {
    let permission: AudioRecordingPermission

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "waveform").font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("アプリごとに音量を調整").font(.headline)
                Text("アプリの音量調整とレベル表示には、システム音声の収録許可が必要です。")
                    .fixedSize(horizontal: false, vertical: true)
                Text("画面の映像やマイクの音は取得しません。")
                    .font(.caption).foregroundStyle(.secondary)
                if permission.status == .denied {
                    Text("Enable in System Settings \u{2192} Privacy & Security \u{2192} Screen & System Audio Recording")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actionButton.padding(.top, 4)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 12).padding(.horizontal, 6)
    }

    @ViewBuilder
    private var actionButton: some View {
        if permission.status == .denied {
            Button("Open System Settings") {
                openSystemAudioSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        } else {
            Button("Grant Access") {
                permission.request()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func openSystemAudioSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

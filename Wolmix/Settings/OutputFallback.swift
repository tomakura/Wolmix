import SwiftUI

extension SettingsManager {
    var allowsOutputFallback: Bool {
        get { appSettings.allowsOutputFallback }
        set { appSettings.allowsOutputFallback = newValue }
    }
}

struct OutputFallbackToggle: View {
    let engine: AudioEngine

    var body: some View {
        Toggle("固定出力の切断時に既定出力で再生", isOn: Binding(
            get: { engine.settingsManager.allowsOutputFallback },
            set: { engine.setOutputFallback($0) }
        ))
        .help("オフの場合は無音で待機し、固定出力の再接続時に再生を再開します。")
    }
}

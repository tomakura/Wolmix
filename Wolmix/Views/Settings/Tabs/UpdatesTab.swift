import SwiftUI

struct UpdatesTab: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Software Updates").font(.headline)
            Text("Wolmixは自動更新を行いません。公開済みのバージョンはGitHubで確認できます。")
                .foregroundStyle(.secondary)
            Link("GitHub Releasesを開く", destination: URL(string: "https://github.com/tomakura/Wolmix/releases")!)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

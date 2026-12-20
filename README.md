# Wolmix

macOS 15+ 向けのメニューバー音声ミキサー。開発版 0.1.0。1.0.0 未リリース。

## Macで開発を引き継ぐ

ChatGPT デスクトップの Codex でこのフォルダを Local / This computer として開く。Xcode 26 以降のフル版を選択。最初に以下を実行する。

    xcodebuild -version
    gh auth status
    bash Tools/mac-check.sh

mac-check.sh は単体テスト、Releaseビルド、ローカル署名の検証、アプリのZIP作成を行う。出力は build/Wolmix-local.zip。Developer ID署名・公証は行わない。初回起動時はmacOSで音声キャプチャを許可する。

GitHubで tomakura として gh にログイン後、リモート未設定の新規作業フォルダで bash Tools/create-private.sh を実行すると tomakura/Wolmix を非公開作成し、可視性を確認してから main を送信する。既存リポジトリを上書きしない。アカウントに応じたGitのコミット名・メールは事前に設定する。タグとReleaseは作成しない。

## 実装済みの変更と確認範囲

- Wolmix専用の識別子、設定フォルダ、URLスキーム、アプリアイコン、メニューバー画像。上流の更新チェックは停止。
- 既定出力に追従するアプリの音量、ミュート、ブースト、10バンドEQを機器UID別に保存。Mix / EQ で複製し、同じ機器で用途別に切り替える。固定ルートと複数出力はアプリ設定を共有する。
- 手動EQはPeak、Low Shelf、High Shelfを最大10段。既存のAutoEQ処理枠を使うため同時使用不可。複数出力時は先頭機器基準。
- Linux Swift 6.2で Tools/check.sh を実行。保存モデルの往復と連続切替、Swiftの構文検査を確認。macOS用の型検査、アプリ起動、音声、UI、署名の確認は未実施。

## 次の開発作業

1. XcodeでビルドとWolmixTestsを通し、ポップアップの高さ、再起動時の選択、ミュート復元時の瞬間的な音漏れ、USB抜き差しと出力切替を実機で検証。保存の同期書き込みによるUI停止も計測する。
2. Docs/Wolmix-Spec.md の出力別ミックスバス、個別音量、スリープ復帰、固定先切断時の無音待機、用途別ゲイン、プロファイル管理と入出力を実装する。
3. 手動EQをAutoEQから分離し、可変段数、FFT、AU、VST3、障害隔離、日本語・英語UIを完成させる。
4. 仕様書の受入試験を実行して記録。対応ソース、ライセンス、署名・公証状況を確認。検証済みコミットでバージョンを1.0.0に更新し再ビルド。GitHubの可視性がPRIVATEであることを再確認してから v1.0.0 のタグとReleaseを作成する。テストが失敗した状態で安定版を発行しない。

## 上流

[FineTune](https://github.com/ronitsingh10/FineTune/tree/2285279d36d3f8115c1c2d4aecd904f1bdf96a51) を基に2026-12-21に改変。GPL-3.0、原著作権とライセンスは LICENSE および各ソース参照。Docs/Upstream.md は上流の説明であり、本開発版の機能保証ではない。

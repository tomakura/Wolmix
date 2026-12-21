# Wolmix

macOS 15+ 向けのメニューバー音声ミキサー。開発版 0.1.0。1.0.0 未リリース。

## 使い方

メニューバーで出力機器と用途別プロファイルを選び、アプリごとの音量・ミュート・EQを調整する。編集対象を切り替えても、Macの既定出力は変わらない。同じ機器をヘッドホンとスピーカーで使い分ける場合はプロファイルを複製して名前を付ける。

- アプリの出力先は既定出力への追従、固定、複数出力から選べる。固定先が切断された場合は無音で待機する。設定で既定出力への退避も選べる。
- 出力別にアプリの音声を合成し、AutoEQ、手動EQ、エフェクト、出力ゲイン、リミッターを適用する。詳細画面では6種類のフィルター、A/B比較、処理前後のスペクトルを利用できる。
- AUとVST3のステレオエフェクトは別プロセスで処理する。読み込めないプラグインは保存した設定を残してバイパスする。
- 音声の取り込みにはmacOSの許可が必要。機器本体の音量復元は初期状態でオフ。FineTuneからの設定取り込みはコピーとして行う。

## Macでのビルドと検証

Xcode 26以降のフル版、CMake 3.22以上、Python 3を用意する。初回はSwift Package Managerの依存パッケージとJUCE 7.0.12の取得にネットワーク接続が必要。

    bash Tools/mac-check.sh

単体テストとReleaseビルドを実行し、アドホック署名を検証して `build/Wolmix-local.zip` を作る。Developer ID署名と公証は行わない。

    TEST_RUNNER_WOLMIX_LAYOUT_CHECK=1 bash Tools/mac-check.sh
    bash Tools/hal-check.sh 1800
    bash Tools/source-archive.sh

順に、画面描画を含む検証、内蔵出力の30分試験、対応ソースの作成を行う。ソース作成にはビルド済みで変更のない作業ツリーが必要。配布時は同じコミットの `build/Wolmix-source-*.tar.gz` をアプリに添付する。依存ライブラリの表示は [Notices.txt](Wolmix/Notices.txt) を参照。

[開発仕様書](Docs/Wolmix-Spec.md) と [受入試験の記録](Docs/Acceptance.md) を参照。全項目の確認が済むまで安定版は発行しない。

## 上流

[FineTune](https://github.com/ronitsingh10/FineTune/tree/2285279d36d3f8115c1c2d4aecd904f1bdf96a51) を基に2026-12-21に改変。GPL-3.0、原著作権とライセンスは LICENSE および各ソース参照。Docs/Upstream.md は上流の説明であり、本開発版の機能保証ではない。

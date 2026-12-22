<p align="center">
  <img src="Docs/Wolmix.svg" alt="Wolmix" width="84" />
</p>

<h1 align="center">Wolmix</h1>

<p align="center">
  macOS 15 以降向けのメニューバー常駐アプリ別オーディオミキサー・パラメトリック EQ・AU / VST3 エフェクトホスト
</p>

<p align="center">
  <a href="https://github.com/tomakura/Wolmix/releases/latest">最新リリース (v1.0.0)</a> ·
  <a href="LICENSE">GPL-3.0</a> ·
  <a href="https://ko-fi.com/tomakura">Ko-fi で支援</a>
</p>

## デモ画面

<table>
  <tr>
    <td align="center" width="50%">
      <img src="Docs/screenshots/mixer.png" alt="メニューバーミキサー" /><br />
      <sub>メニューバーミキサー（標準表示）</sub>
    </td>
    <td align="center" width="50%">
      <img src="Docs/screenshots/all-outputs.png" alt="全出力一覧モード" /><br />
      <sub>全出力一覧モード</sub>
    </td>
  </tr>
</table>

<p align="center">
  <img src="Docs/screenshots/parametric-eq.png" alt="パラメトリックEQ（Midnight Bloom プリセット適用時）" width="100%" /><br />
  <sub>パラメトリック EQ（内蔵プリセット <code>Midnight Bloom</code>・音割れ防止オン）</sub>
</p>

<p align="center">
  <img src="Docs/screenshots/fx-chain.png" alt="AU / VST3 エフェクトチェーン" width="100%" /><br />
  <sub>AU / VST3 エフェクトチェーン</sub>
</p>

## 主な機能

- **アプリ別ミキサーと出力ルーティング**: アプリごとの独立音量、ステレオレベルメーター（−60〜0 dBFS・ピーク保持）、0.0〜+12.0 dB の連続ゲインノブ、単一／複数出力ルーティングを提供する。メニューバー上部から全出力デバイスを並べて管理する一覧モードにも切り替えられる。
- **出力別プロファイル管理**: 出力デバイスごとに複数のプロファイルを保存し、切り替えて使用できる。編集対象を切り替えても macOS の既定出力は変わらない。プロファイルの書き出し・読み込み、FineTune からの設定コピーにも対応する。
- **10バンド グラフィック EQ**: 各アプリ行から展開して調整できる。ダブルクリックで 0 dB に戻り、20 種類の日本語プリセットとカスタムプリセットの保存を利用できる。
- **パラメトリック EQ**: 20 Hz〜20 kHz の対数グラフ上で最大 10 バンドの 6 種類フィルタ（Peak / Low Shelf / High Shelf / High Pass / Low Pass / Notch）を直接編集できる。内蔵プリセット（`Midnight Bloom` / `フラット`）、ダブルクリック位置に応じたフィルタ形状の自動選択、音割れ防止の自動ヘッドルーム補正、処理前／比較／処理後のリアルタイム FFT 表示を備える。出力全体とアプリ個別で別々に設定できる。
- **AU / VST3 プラグインホスト**: サードパーティ製のステレオ AU / VST3 エフェクトを別プロセス（`WolmixPluginHost`）で隔離実行する。AU / VST3 の重複統合、カテゴリ別ブラウズ、欠損・読み込み失敗時の安全なバイパスに対応する。
- **ショートカット・自動更新**: 音量調整やミュートのグローバルショートカット、メディアキー連動、GitHub Releases を参照する自動アップデート確認、日英 UI とライト／ダーク外観に対応する。

## 動作環境とインストール

- **動作環境**: macOS 15.0 以降（配布バイナリは Apple Silicon 向け）

1. [GitHub Releases](https://github.com/tomakura/Wolmix/releases/latest) から `Wolmix-v1.0.0.dmg` をダウンロードする。
2. DMG を開き、`Wolmix.app` を `Applications` フォルダへコピーして起動する。
3. 初回起動時の案内に従い、システム設定で「システムオーディオの録音」を許可する。メディアキー連動を使用する場合は「アクセシビリティ」の許可も必要。

## 基本操作

| 操作 | 動作 |
|---|---|
| ノブの上下ドラッグ / スクロール | ゲイン・プリアンプ・周波数・Q 値を調整（`Shift` を押しながら微調整） |
| ノブ / グラフィック EQ スライダーをダブルクリック | `0 dB` にリセット |
| パラメトリック EQ グラフをダブルクリック | クリック位置に応じた形状のバンドを追加 |
| パラメトリック EQ の点上でスクロール | 帯域幅（Q）を調整 |
| `Delete`（Backspace） | 選択中の EQ バンドを削除 |
| `⌘Z` / `⇧⌘Z` | パラメトリック EQ・FX チェーンの操作を元に戻す／やり直す |

## ソースからのビルドと検証

ビルドには Xcode 26 以降、CMake 3.22 以上、Python 3 が必要。初回のみ Swift Package Manager の依存パッケージと JUCE 7.0.12 の取得にネットワーク接続を使用する。

```bash
# 単体テストと Release ビルド
bash Tools/mac-check.sh

# 画面描画チェックを含む検証
TEST_RUNNER_WOLMIX_LAYOUT_CHECK=1 bash Tools/mac-check.sh

# 内蔵出力の 30 分連続処理試験
bash Tools/hal-check.sh 1800

# 署名済み DMG の作成（ログインキーチェーンに署名証明書が必要）
bash Tools/release.sh

# 対応ソースアーカイブの作成
bash Tools/source-archive.sh
```

仕様と検証記録は [Docs/Wolmix-Spec.md](Docs/Wolmix-Spec.md) および [Docs/Acceptance.md](Docs/Acceptance.md) を参照。

## ライセンス・クレジット

- **ライセンス**: [GNU General Public License v3.0](LICENSE)
- **上流**: [FineTune](https://github.com/ronitsingh10/FineTune/tree/2285279d36d3f8115c1c2d4aecd904f1bdf96a51)（GPL-3.0）を基に改変
- **サードパーティ**: プラグインホストに JUCE 7.0.12（GPL-3.0）および Steinberg VST3 SDK（GPL-3.0）を使用。依存ライブラリの一覧とライセンス全文は [Wolmix/Notices.txt](Wolmix/Notices.txt) を参照。

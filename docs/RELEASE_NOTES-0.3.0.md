# NotchCompressor 0.3.0

## 日本語

ノッチ表示と設定画面を使いやすくしました。

- ノッチのない画面では、時計・音楽の常時表示を幅180ptに抑えます。
- ホバーで展開したノッチが、カーソルを移した別モニターへ飛ぶ問題を修正しました。
- アルバム画像・曲名・再生操作を横一列にまとめました。再生中はボタン内に波形を表示し、ホバーすると一時停止アイコンになります。
- ノッチ内の操作ボタンで指差しカーソルを表示します。
- 単一選択の設定をLiquid Glassのプルダウンに統一し、診断やライセンスなどを開く操作も整理しました。Liquid GlassはmacOS 26以降で使用します。
- 通知がオンの場合、初回の完了・失敗通知時にmacOSの許可確認を出します。専用の許可ボタンは削除しました。
- Apple Musicの接続状態は自動更新し、不要な手動確認ボタンを削除しました。初回の接続許可と、拒否時の設定案内は残しています。

Apple Silicon・macOS 14以降に対応。日英DMGはインストール案内の言語だけが異なり、アプリはmacOSの言語設定に従います。

## English

This release improves the notch controls and settings layout.

- Always-visible clock and music widgets now use a compact 180pt width on displays without a camera notch.
- An expanded hover panel no longer jumps to another monitor when the pointer leaves its display.
- Artwork, track information, and playback controls share one row. The playback button shows an animated indicator while playing and a pause icon on hover.
- Interactive notch buttons now use a pointing-hand cursor.
- Single-choice settings use Liquid Glass dropdown menus, and diagnostics, licenses, and related actions use consistent rows. Liquid Glass is used on macOS 26 and later.
- When notifications are enabled, macOS permission is requested before the first completion or failure alert. The separate permission button has been removed.
- Apple Music connection status updates automatically. The redundant status-check button has been removed; initial permission and denied-access recovery remain available.

Requires Apple Silicon and macOS 14 or later. The Japanese and English DMGs contain the same app; only their installation guidance differs.

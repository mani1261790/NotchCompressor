# NotchCompressor 0.3.0 配布記録

2026-12-03（日本時間）、0.3.0 / build 30を正式公開。

## 変更

変更内容は [リリースノート](RELEASE_NOTES-0.3.0.md) を参照。

## 検証範囲

- `NOTCH_MEDIA_TESTS=1 bash scripts/test.sh`: 実動画・音声・画像処理を含む120件成功、失敗・スキップなし。
- Swiftの書式検査と日英の翻訳参照検査に成功。
- ノッチ関連テスト18件に成功。ノッチなしの常時表示180pt、実ノッチ回避、画面オフセット、展開・折りたたみの座標を含む。
- 実際のSwiftUIビューをNSHostingViewで描画。日本語・英語、ノッチ高さ0/32/38/48pt、時計・音楽・曲なし・各種ドロップ先・受付完了の72パターンを確認。
- 左右の常時表示から開閉する576フレームも確認。想定カメラ幅220pt、左右余白8pt。カメラ領域への文字・アイコンの重なりはなかった。
- 再生ボタンと波形の統合後にも、時計＋音楽の描画とアプリビルドを確認。

現在の検証機に接続されているのは物理ノッチなしの外部モニター2台。上記は現行ビューの描画検証であり、物理ノッチ搭載機の実機確認を意味しない。macOSの新規通知許可ダイアログ、既存インストールへのSparkle更新・再起動は、この候補では未確認。

## 配布結果

- ソースコミット: `f3d5abbfc782024a31b45343a73db0133b6bbf61`。タグ `v0.3.0`。PR #46をmainへマージ。
- CI: https://github.com/mani1261790/NotchCompressor/actions/runs/46924221766 — 書式、翻訳、テスト、配布リハーサル成功。リリース検証を明示実行できるようworkflow_dispatchも追加。
- ローカルの配布リハーサル成功。日英DMGのApplicationsリンク、配置、内包アプリの署名、チェックサムを検査。
- Developer ID署名、アプリと日英DMGの公証、staple、Gatekeeper検査成功。
- 公証ID: アプリ `fe24d42e-10b1-4305-a110-9feac5b6f205`、日本語DMG `8cec8e14-3773-44d5-a477-83efa6c8ba61`、英語DMG `a3d2e044-fbe6-4279-90ac-3e3b210366ca`。
- 公証済み配布アプリ内のFFmpeg・ffprobe・NotchImageWorkerを指定し、実メディア関連25テストに追加で成功。
- GitHub Releaseの下書きから7成果物を再取得し、チェックサムファイル自体を含めローカル原本とバイト一致。正式公開後も全7成果物を認証なしで取得し、同じ照合に成功。
- 公開ZIPを確認した後、署名済みappcastをバイト変更せずupdates/appcast.xmlへコピー。日英READMEとLPのDMGリンクも0.3.0へ変更。

公開先: https://github.com/mani1261790/NotchCompressor/releases/tag/v0.3.0

公開後確認: 公開Sparkleフィードは署名済み候補とバイト一致し、署名検証に成功。GitHub Pagesの配信（https://github.com/mani1261790/NotchCompressor/actions/runs/46925627033）も成功し、公開LPの日英それぞれのリンクが照合済み0.3.0 DMGを指すことを確認した。インストール済みアプリへの更新・再起動の実施とは区別する。

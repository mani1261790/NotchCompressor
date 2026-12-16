# NotchCompressor 0.4.0 配布記録

2026年12月16日（日本時間）に [0.4.0 / build 40](https://github.com/mani1261790/NotchCompressor/releases/tag/v0.4.0) を公開。[変更内容](RELEASE_NOTES-0.4.0.md)と[PR #47](https://github.com/mani1261790/NotchCompressor/pull/47)を参照。

- タグ `v0.4.0` とビルド情報のソースは `38fc24a163f4d35982e97c03a3c4dbd763e53a40`。
- [CI](https://github.com/mani1261790/NotchCompressor/actions/runs/49796821492)で書式、翻訳、単体テスト、配布リハーサルに成功。ローカルでは実メディアを含む125件と、署名・公証済みZIP内の実行ファイルを使った追加25件に成功。
- アプリと日英DMGのDeveloper ID署名、Apple公証、チケット添付、Gatekeeper検査に成功。
- 下書きと公開後の両方で7ファイルを再取得し、原本と一致。公開後は認証なしで取得。Sparkleのフィードと更新ZIPの署名、0.3.0との公開鍵の一致、更新先のURL、サイズ、ビルド番号を確認。
- 実際の利用環境での自動更新による置換と再起動、物理ノッチと内蔵バッテリーのあるMacでの表示、別端末へのAirDrop送信は今回の配布検証に含まない。

# NotchCompressor 0.5.0 配布記録

[0.5.0 / build 50](https://github.com/mani1261790/NotchCompressor/releases/tag/v0.5.0) の[変更内容](RELEASE_NOTES-0.5.0.md)と[PR #49](https://github.com/mani1261790/NotchCompressor/pull/49)。

- タグと配布物に含まれるビルド情報のソースは `3bd301f0cd127d51ee84033f92800c8d27730106`。
- [CI](https://github.com/mani1261790/NotchCompressor/actions/runs/52483489435) で書式・翻訳・単体テストと日英DMG作成を含む配布リハーサルに成功。ローカルでは実メディアを含む137件のテストを実施。公証済みZIPから展開したFFmpeg、ffprobe、NotchImageWorkerを指定して同じ137件を再実行し、いずれも成功した。
- テスト用のドラッグ情報と公証済みの圧縮ヘルパーを使った17件の確認で、11形式の12件は別名保存し、容量が減らない5件は新規ファイルを保存しなかった。すべての入力で原本のバイト列が一致した。[形式別の検証と制限](design/FORMAT_EXPANSION.md)および[待機時負荷の計測条件](IDLE_CPU.md)を参照。
- アプリと日英DMGのDeveloper ID署名、Apple公証、チケット、Gatekeeperを検査。GitHub Releaseの下書きと公開後の両方で全7ファイルを再取得して照合した。公開後は認証なしでダウンロードした。
- アプリ識別子の変更に伴い、ビルド41未満にはDMGによる手動更新を案内する。Sparkleの公開鍵は0.4.0と同じ。署名済みの更新フィードとZIPを検証し、ローカルのテストアプリからビルド30・40ではリリースページへの案内、41では通常更新になることを確認した。
- 利用者の環境での旧版からの移行全体、Microsoft Officeでの再編集、物理ノッチと内蔵バッテリーのあるMacでの表示、別端末へのAirDrop送信は今回の配布検証に含まない。

# NotchCompressor 0.5.0

## 日本語

**0.4.0以前からの更新には、今回のみDMGを使ってください。** アプリの識別子が変わりました。圧縮を終えて旧版を終了し、下の `NotchCompressor-0.5.0-arm64-ja.dmg` を開き、アプリケーションフォルダの旧版を置き換えてください。更新後はログイン時の起動設定を確認し、必要に応じてMusicの操作や通知を再度許可してください。

- PDF、Word・PowerPoint・Excel（DOCX・PPTX・XLSX）、OpenDocument（ODT・ODP・ODS）、静止画（HEIC・AVIF・JP2・TIFF）の11形式を追加しました。ノッチへのドロップと⌘Oで追加できます。
- 追加した11形式は原本を残します。検証に通り、容量が減った場合だけ、同じフォルダに `資料-compressed.pdf` のような別ファイルを保存します。これまでの動画・JPEG・PNG・AAC音声のM4Aは、検証に通り小さくなった場合に原本を置き換えます。
- 設定画面やノッチを閉じた後の描画を減らし、待機中のCPU負荷を軽減しました。
- Apple Musicのランダム再生が1曲で止まる問題と、再開時にシャッフルがオフのままになる問題を修正しました。ライブラリの曲を再開すると、今の曲の続きから再生し、その後の曲をシャッフルします。アルバムはMusicウィジェットが有効な間、ディスク番号と曲番号の順に再生します。

PDFの軽量版は閲覧用です。画質、文字間隔、注釈の外観などが変わる場合があります。署名・暗号化付き文書、フォーム付きPDF、マクロ付きOffice文書などは対象外です。画像の書き出し対応はmacOSによって異なります。

追加11形式では、空き容量不足の通知に外付けディスクの案内が表示されても、この方法では再試行できません。原本のあるディスクに空きを確保し、キューから再試行してください。ファイル名が非常に長い場合は、軽量版の名前が長さの上限に収まるよう、原本の名前を短くしてから追加してください。

Apple Silicon搭載のMac、macOS 14以降に対応します。日英のDMGには同じアプリが入っています。ノッチのボタンにポインタを置くと、別のアプリからキーボードフォーカスが一時的に移る場合があります。

## English

**Upgrading from 0.4.0 or earlier requires a one-time manual installation.** The app identifier has changed. Finish compression jobs, quit the old version, open `NotchCompressor-0.5.0-arm64-en.dmg` below and replace the app in Applications. Check your login item setting and grant Music or notification permissions again if prompted.

- Drop PDFs, Office documents (DOCX, PPTX, XLSX), OpenDocument files (ODT, ODP, ODS) and still images (HEIC, AVIF, JP2, TIFF) onto the notch or add them with ⌘O.
- All 11 new formats keep the original. A smaller, verified copy such as `Report-compressed.pdf` is saved alongside it. Supported videos, JPEG, PNG and AAC audio in M4A still replace the original after validation and a reduction in size.
- Reduced idle CPU usage by stopping unnecessary updates after closing Settings or collapsing the notch.
- Fixed Shuffle Library stopping after one song and resuming with shuffle off. Paused library tracks resume in place and upcoming songs are shuffled. Albums advance in disc and track order while the Music widget is enabled.

Smaller PDFs are intended for viewing. Image quality, text spacing and annotation appearance may change. Signed or encrypted documents, PDF forms and macro-enabled Office files are unsupported. Image export depends on macOS.

For the 11 new formats, the low-space notification may suggest using an external workspace. This option is unavailable for copies. Free space on the original drive and retry from the queue. Very long filenames may also need shortening to leave room for the copy suffix.

Requires Apple Silicon and macOS 14 or later. Both DMGs contain the same app. Hovering over a notch button can temporarily move keyboard focus away from another app.

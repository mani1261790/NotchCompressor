# PDF・Office文書・静止画の圧縮試験

2026-12-28。自作した13形式・20入力に対して23通りの出力を比較した。すべてローカルで生成し、原本と候補を分けた。アプリの対応範囲は変更していない。[対応候補と実装順の案](../../design/FORMAT_EXPANSION.md) ／ [測定値と比較結果](results.json)

**最も広く使い回せたのは、文書内のJPEGだけを小さくする処理だった。** 同じ画像を持つOfficeとOpenDocumentの6形式で7.6〜9.0%減った。一方で、画像のないOffice文書3例では削減がなかった。試験は各条件1件。以下の数値は実際の写真や配布資料全般の予測値ではない。

## 文書内の画像だけを更新

1,800 × 1,200 pxの合成模様を品質95のJPEGとして格納。NotchImageWorkerの品質85で作った画像に差し替え、同じ拡張子で出力した。OpenDocumentの原本はLibreOfficeで作成した。表の容量はバイト単位。

| 入力 | 元 | 候補 | 削減率 |
| --- | ---: | ---: | ---: |
| Word DOCX | 342,740 | 314,808 | 8.1% |
| PowerPoint PPTX | 338,742 | 310,810 | 8.2% |
| Excel XLSX | 311,640 | 283,708 | 9.0% |
| Writer ODT | 350,812 | 320,155 | 8.7% |
| Impress ODP | 405,808 | 375,167 | 7.6% |
| Calc ODS | 390,364 | 359,707 | 7.9% |
| 画像なし DOCX・PPTX・XLSX | 各種 | 元と同容量 | 0% |

- パッケージの項目名と順序、CRC、差し替えた画像以外のすべての展開後バイト列を照合した。DOCXの見出し、PPTXの発表者ノート、XLSXの数式も個別に再読込した。
- 圧縮前後をLibreOfficeでPDFに書き出した。ページ数・寸法・抽出文字・画像の位置と解像度が一致した。画像領域の周囲1 pxまでを除き、72 dpi相当の描画差はゼロだった。フォント設定を調整した最終試験では、日本語見出しとExcelの計算結果「29」も表示された。
- Microsoft Officeでの再編集、実際の複雑な資料、変更履歴、電子署名、マクロ、外部リンク、暗号化は未検証。

## PDFの2方式

PDFKitの画像最適化オプションを有効にして保存した結果と、既知の画像1枚だけを同じ画素数のJPEGに差し替えた結果を比較した。後者ではPyMuPDFを試験用に使った。ページの画像化は行っていない。

| PDFの内容 | 元（B） | PDFKit（B） | 画像差し替え（B） | 画像差し替えの結果 |
| --- | ---: | ---: | ---: | --- |
| 可逆圧縮のRGB画像 | 5,444,955 | 5,445,309 | 264,584 | 95.1%減。JPEG化で非可逆になる |
| 品質95のJPEG | 312,452 | 312,803 | 282,009 | 9.7%減 |
| 品質75のJPEG | 83,087 | 83,438 | 154,270 | 85.7%増。採用しない |
| 画像なし | 2,369 | 2,699 | 対象なし | 原本を保持 |

PDFKitでの保存は全例で増加した。両方式の試験出力でページ数・寸法、抽出文字、しおり、リンク先と範囲、注釈種別と内容、画像の位置と画素数、画像領域外の描画を照合して差はなかった。画像の画質保持は別の評価を要する。複数ページ、フォーム、OCR、透過マスク、印刷用色、PDF/Aの適合性は未確認。

## 静止画

| 入力 | 元（B） | 候補（B） | 結果 |
| --- | ---: | ---: | --- |
| JPEG 品質95 | 309,735 | 279,174 | 9.9%減 |
| JPEG 品質75 | 80,372 | 151,435 | 88.4%増。採用しない |
| 透過PNG | 3,527 | 3,131 | 11.2%減。RGBA一致 |
| HEIC | 854,894 | 160,318 | 81.2%減 |
| AVIF | 305,216 | 86,531 | 71.6%減 |
| JPEG 2000（JP2） | 1,368,452 | 1,015,911 | 25.8%減 |
| 非圧縮TIFF | 6,480,140 | 5,464,220 | 15.7%減。Deflate後のRGB一致 |

JPEG・PNGは既存の画像ワーカーを使った。透過PNGは900 × 600 pxの棒グラフ。HEIC・AVIF・JP2はImage I/Oの品質指定を0.95から0.85に変えて再圧縮した。TIFFを含めて再デコードと寸法・ビット深度を確認した。画質指定値の意味は形式ごとに異なる。削減率から形式間の画質の優劣は判断できない。実写・HDR・深度・EXIF・ICCプロファイルの往復保持はこの試験の対象外。

## 再現方法

macOS 27.4、Apple Silicon、LibreOffice 26.8.1.1、Python 3.11.18で実行。試験に使うPythonパッケージとLibreOfficeはアプリに同梱しない。フォント・OS・ZIPの時刻等で再測定時の数値は変わり得る。

プロジェクトのルートで以下を実行する。初回は試験用のPythonパッケージを取得する。出力先は未作成のディレクトリを指定する。

```bash
source scripts/select-xcode.sh
xcrun swift build --product NotchImageWorker
export FONTCONFIG_FILE=/opt/homebrew/etc/fonts/fonts.conf
export FONTCONFIG_PATH=/opt/homebrew/etc/fonts
uv run --no-project --python 3.11 \
  --with python-docx==1.2.0 --with python-pptx==1.0.2 --with openpyxl==3.1.5 \
  --with Pillow==13.0.0 --with numpy==2.2.6 --with PyMuPDF==1.25.5 \
  scripts/compare-file-formats.py --output .build/format-test/repeat
```

フォント設定はこのMacの例。別の環境では日本語の表示を確認できる設定に合わせる。[試験スクリプト](../../../scripts/compare-file-formats.py)が[Swiftの補助処理](../../../scripts/measure-format-candidates.swift)を呼ぶ。結果は出力先の results.json に記録する。candidate は画像・文書・PDFKitの出力、targeted は画像差し替えPDF、render はLibreOfficeで書き出した比較用PDF。容量が増えた候補も検証用に残している。

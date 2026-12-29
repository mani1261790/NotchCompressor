#!/usr/bin/env python3
"""Local format experiment. Only ever generates and reads its own fixtures."""

import argparse
import json
import os
from pathlib import Path
from subprocess import run
from zipfile import ZipFile

import docx
import fitz
import numpy as np
import openpyxl as xl
import pptx
from PIL import Image

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--output", required=True, type=Path, help="New directory for generated test cases")
parser.add_argument("--worker", type=Path, default=Path(".build/debug/NotchImageWorker"))
parser.add_argument(
    "--soffice", type=Path, default=Path("/Applications/LibreOffice.app/Contents/MacOS/soffice")
)
args = parser.parse_args()
worker = args.worker.resolve(strict=True)
lo = args.soffice.resolve(strict=True)
swift = Path(__file__).resolve().with_name("measure-format-candidates.swift")
if not __debug__:
    raise RuntimeError("Run with assertions enabled")
args.output.mkdir(parents=True, exist_ok=False)
os.chdir(args.output)
out = Path("candidate")
out.mkdir()
Path("render").mkdir()
Path("candidate/render").mkdir()


def office(files, fmt, target):
    run(
        [
            lo,
            "-env:UserInstallation=" + (Path.cwd() / "profile").as_uri(),
            "--headless",
            "--convert-to",
            fmt,
            "--outdir",
            str(target),
            *map(str, files),
        ],
        check=True,
        timeout=45,
    )


def measure(src, folder=out, label=None, **info):
    dst = folder / src
    key = label or src.name
    before = src.stat().st_size
    after = dst.stat().st_size
    results[key] = dict(
        original=before, candidate=after, reduction=round(100 * (1 - after / before), 1), **info
    )
    print(key, before, after, results[key]["reduction"], info)


results = {}
# Reproducible synthetic texture at full resolution, plus a lossless diagram.
y, x = np.mgrid[:1200, :1800]
seed = np.random.default_rng(20261228)
z = (
    40 * np.sin(x / 80 + np.sin(y / 90))
    + 22 * np.cos(y / 50)
    + 9 * np.cos((x + y) / 9)
    + seed.normal(0, 7, x.shape)
)
texture = np.stack(
    [110 + z + 30 * np.cos(y / 130), 130 - z / 2 + 38 * np.sin(x / 60), 155 + z * 0.72], axis=2
)
img = Image.fromarray(np.clip(texture, 0, 255).astype("uint8"))
img.save("texture.jpg", quality=95)
img.save("texture.tif", compression="raw")
img.save("compact.jpg", quality=75)
diagram = np.zeros((600, 900, 4), dtype="uint8")
diagram[50:551, 50:851] = [245, 247, 250, 255]
for i in range(12):
    diagram[450 - 25 * i : 500, 100 + 60 * i : 140 + 60 * i] = [10, 90 + i * 5, 160, 255]
diagram[80:501, 80:84] = [20, 30, 70, 255]
diagram[500:504, 80:820] = [20, 30, 70, 255]
Image.fromarray(diagram).save("diagram.png")
for name in ["texture.jpg", "compact.jpg", "diagram.png"]:
    src = Path(name)
    run([worker, src, out / src, "0.85"], check=True, capture_output=True)
    with Image.open(src) as original_image, Image.open(out / src) as image:
        image.load()
        assert image.size == original_image.size
        if name.endswith(".png"):
            assert image.tobytes() == diagram.tobytes()
    measure(src)

title = "圧縮試験 01 / Field notes"
for kind in ["photo", "text"]:
    photo = kind == "photo"
    d = docx.Document()
    d.add_heading(title, 0)
    d.add_paragraph("観測地点 A   12.5 m   /   2026-12-28")
    d.add_table(rows=1, cols=2).cell(0, 0).text = "No. 01"
    if photo:
        d.add_picture("texture.jpg", width=docx.shared.Inches(5))
    d.save(kind + ".docx")
    p = pptx.Presentation()
    slide = p.slides.add_slide(p.slide_layouts[6])
    inches = pptx.util.Inches
    slide.shapes.add_textbox(inches(0.75), inches(0.4), inches(8), inches(0.8)).text = title
    if photo:
        slide.shapes.add_picture("texture.jpg", inches(0.75), inches(1.4), width=inches(8.5))
    slide.notes_slide.notes_text_frame.text = "Speaker note 01"
    p.save(kind + ".pptx")
    b = xl.Workbook()
    ws = b.active
    ws["A1"] = title
    ws["A3"] = 12
    ws["B3"] = 17
    ws["C3"] = "=SUM(A3:B3)"
    if photo:
        im = xl.drawing.image.Image("texture.jpg")
        im.width = 480
        im.height = 320
        ws.add_image(im, "A5")
    b.save(kind + ".xlsx")
for kind in ["photo", "text", "lossless", "compact"]:
    pdf = fitz.open()
    pg = pdf.new_page()
    pg.insert_text((60, 75), title, fontname="japan", fontsize=19)
    pg.insert_text((60, 105), "Observation 01 - Reference", fontsize=11)
    pg.insert_link(
        {"kind": fitz.LINK_URI, "from": fitz.Rect(60, 90, 220, 110), "uri": "https://example.org/"}
    )
    if kind != "text":
        original = {"photo": "texture.jpg", "lossless": "texture.tif", "compact": "compact.jpg"}[kind]
        pg.insert_image(fitz.Rect(60, 130, 540, 450), filename=original)
    annot = pg.add_text_annot((62, 492), "Review sample")
    annot.update()
    pdf.set_toc([[1, "Observation 01", 1]])
    pdf.save(kind + ".pdf", deflate=True)
    pdf.close()
run(["xcrun", "swift", swift, "--generated-fixtures"], check=True)
for ext in ["heic", "avif", "jp2", "tif"]:
    sample = Path("texture." + ext)
    if (out / sample).is_file():
        if ext == "tif":
            with Image.open(out / sample) as tif:
                assert tif.tobytes() == img.tobytes()
        measure(sample)
    else:
        results[sample.name] = {"skipped": True}


def describe(pdf):
    with fitz.open(pdf) as doc:
        return dict(
            pages=len(doc),
            toc=doc.get_toc(),
            text=[p.get_text().strip() for p in doc],
            links=[[(link.get("uri"), tuple(link["from"])) for link in p.get_links()] for p in doc],
            notes=[[(a.type[0], a.info["content"]) for a in p.annots()] for p in doc],
            dimensions=[tuple(p.rect) for p in doc],
            images=[[(i["width"], i["height"], tuple(i["bbox"])) for i in p.get_image_info()] for p in doc],
        )


def compare(a, b):
    src, dst = describe(a), describe(b)
    diff = [k for k in src if src[k] != dst[k]]
    if not diff:
        # Outside the image areas, even small shifts in text or table lines should be visible.
        with fitz.open(a) as left, fitz.open(b) as right:
            for page, other in zip(left, right):

                def rendered(p):
                    px = p.get_pixmap(alpha=False)
                    return np.frombuffer(px.samples, dtype=np.uint8).reshape(px.height, px.width, 3)

                delta = np.any(rendered(page) != rendered(other), axis=2)
                for i in page.get_image_info():
                    x0, y0, x1, y1 = fitz.Rect(i["bbox"]).irect
                    delta[max(0, y0 - 1) : y1 + 1, max(0, x0 - 1) : x1 + 1] = False
                if delta.any():
                    diff.append("outsideImagePixels")
                    break
    return dict(differences=diff, imagesBefore=src["images"], imagesAfter=dst["images"])


targeted = Path("targeted")
targeted.mkdir()
for pdf in sorted(Path().glob("*.pdf")):
    measure(pdf, **compare(pdf, out / pdf))
    if pdf.stem == "text":
        continue
    with fitz.open(pdf) as doc:
        pg = doc[0]
        xref, mask, width, height, *_ = pg.get_images()[0]
        assert not mask and (width, height) == (1800, 1200)
        # These exact test streams are known. No user-provided PDF enters this experiment.
        replacement = out / ("compact.jpg" if pdf.stem == "compact" else "texture.jpg")
        if pdf.stem == "lossless":
            replacement = out / "from-raw.jpg"
        pg.replace_image(xref, filename=str(replacement))
        doc.save(targeted / pdf, garbage=4, deflate=True)
    measure(pdf, folder=targeted, label="targeted/" + pdf.name, **compare(pdf, targeted / pdf))
for original, fmt in [("docx", "odt"), ("pptx", "odp"), ("xlsx", "ods")]:
    office([f"photo.{original}"], fmt, ".")
docs = sorted(p for p in Path().iterdir() if p.suffix[1:] in ["docx", "pptx", "xlsx", "odt", "odp", "ods"])
for path in docs:
    changed = []
    with ZipFile(path) as source, ZipFile(out / path, "x") as dest:
        for member in source.infolist():
            data = source.read(member)
            if (
                member.filename.startswith(("word/media/", "ppt/media/", "xl/media/", "Pictures/"))
                and data == Path("texture.jpg").read_bytes()
            ):
                data = (out / "texture.jpg").read_bytes()
                changed.append(member.filename)
            dest.writestr(member, data)
    with ZipFile(path) as source, ZipFile(out / path) as dest:
        assert dest.testzip() is None and dest.namelist() == source.namelist()
        assert all(source.read(k) == dest.read(k) for k in source.namelist() if k not in changed)
    assert len(changed) == int(path.stem == "photo")
    if path.suffix == ".docx":
        assert docx.Document(out / path).paragraphs[0].text == title
    if path.suffix == ".pptx":
        assert pptx.Presentation(out / path).slides[0].notes_slide.notes_text_frame.text == "Speaker note 01"
    if path.suffix == ".xlsx":
        assert xl.load_workbook(out / path).active["C3"].value == "=SUM(A3:B3)"
    measure(path, changed=changed)
for parent in [Path("."), out]:
    # File stems overlap, so render each type into its own directory.
    for ext in sorted({p.suffix for p in docs}):
        d = parent / "render" / ext[1:]
        d.mkdir()
        office([parent / path for path in docs if path.suffix == ext], "pdf", d)
for path in docs:
    target = Path("render") / path.suffix[1:] / path.with_suffix(".pdf")
    with fitz.open(target) as rendered_doc:
        assert "圧縮試験" in rendered_doc[0].get_text()
        assert bool(rendered_doc[0].get_image_info()) == (path.stem == "photo")
    results[path.name]["render"] = compare(target, out / target)
Path("results.json").write_text(json.dumps(results, indent=2, ensure_ascii=False) + "\n")
for name, result in results.items():
    if result.get("differences") or result.get("render", {}).get("differences"):
        print("Review changes:", name)

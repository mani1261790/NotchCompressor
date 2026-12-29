import XCTest
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import ZIPFoundation
@testable import NotchCompressorCore

final class FormatExpansionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func picture() throws -> CGImage {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 2048,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for row in 0..<512 {
            context.setFillColor(red: CGFloat((row * 17) % 101) / 100, green: 0.5, blue: CGFloat(row) / 512, alpha: 1)
            context.fill(CGRect(x: 0, y: row, width: 512, height: 1))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func encode(_ url: URL, count: Int = 1) throws {
        let type = try XCTUnwrap(UTType(filenameExtension: url.pathExtension))
        let output = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, count, nil))
        for _ in 0..<count {
            CGImageDestinationAddImage(
                output, try picture(), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(output))
    }

    func testStillImageFormatsAndMultiplePageRejection() async throws {
        let types = CGImageDestinationCopyTypeIdentifiers() as! [String]
        for ext in MediaInputInspector.copyImageExtensions {
            let type = try XCTUnwrap(UTType(filenameExtension: ext))
            guard types.contains(type.identifier) else { continue }
            let input = folder.appendingPathComponent("sample." + ext)
            try encode(input)
            let bytes = try Data(contentsOf: input)
            let inspected = try await MediaInputInspector.inspect(input)
            XCTAssertEqual(inspected.kind, .image)
            var settings = CompressionSettings()
            if ext == "avif" { settings.imageQuality = 100 }
            let result = try await CompressionEngine().compress(input: input, mode: .video, settings: settings)
            XCTAssertEqual(try Data(contentsOf: input), bytes)
            XCTAssertNotEqual(result.effectiveOutcome, .replaced)
            if type == .tiff { XCTAssertEqual(result.effectiveOutcome, .copySaved) }
            let copy = try XCTUnwrap(CGImageSourceCreateWithURL(result.output as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(copy) as String?, type.identifier)
            XCTAssertEqual(CGImageSourceCreateImageAtIndex(copy, 0, nil)?.width, 512)
        }
        let multi = folder.appendingPathComponent("pages.tiff")
        try encode(multi, count: 2)
        XCTAssertThrowsError(
            try ImageCompressionWorker.compress(
                input: multi, output: folder.appendingPathComponent("out.tiff"), quality: 0.8))
    }

    private func makePackage(_ file: URL, extra: String? = nil, photo: Bool = true) throws {
        let archive = try Archive(url: file, accessMode: .create)
        func add(_ path: String, _ data: Data) throws {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { offset, length in
                data.subdata(in: Int(offset)..<(Int(offset) + length))
            }
        }
        let odf = file.pathExtension == "odt"
        if odf {
            let mime = "application/vnd.oasis.opendocument.text"
            try add("mimetype", Data(mime.utf8))
            try add("META-INF/manifest.xml", Data("<manifest>\(mime)</manifest>".utf8))
            try add("content.xml", Data("<document-content>日本語</document-content>".utf8))
        } else {
            try add(
                "[Content_Types].xml",
                Data(
                    #"<Types><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#
                        .utf8))
            try add(
                "_rels/.rels", Data(#"<Relationships><Relationship Target="word/document.xml"/></Relationships>"#.utf8))
            try add("word/document.xml", Data("<document>日本語</document>".utf8))
        }
        if photo {
            let image = folder.appendingPathComponent("image.jpg")
            try encode(image)
            try add(odf ? "Pictures/p.jpg" : "word/media/p.jpg", Data(contentsOf: image))
        }
        if let extra { try add(extra, Data("extra".utf8)) }
    }

    func testDocumentDropPublishesOnlySmallerCopiesAndPreservesOtherParts() async throws {
        for ext in ["docx", "odt"] {
            let file = folder.appendingPathComponent("原稿." + ext)
            try makePackage(file)
            let before = try Data(contentsOf: file)
            let collision = folder.appendingPathComponent("原稿-compressed." + ext)
            try Data("existing".utf8).write(to: collision)
            let mode = NotchDropContent(urls: [file]).singleMode
            let batch = try await InputBatch.inspect([file, file], mode: mode, enabledKinds: Set(MediaKind.allCases))
            XCTAssertEqual(batch.accepted.map(\.kind), [.document])
            let result = try await CompressionEngine().compress(input: file, mode: mode, settings: .init())
            XCTAssertEqual(result.effectiveOutcome, .copySaved)
            XCTAssertEqual(result.output.lastPathComponent, "原稿-compressed-2." + ext)
            XCTAssertLessThan(result.outputBytes, result.originalBytes)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(try Data(contentsOf: collision), Data("existing".utf8))
            let source = try Archive(url: file, accessMode: .read)
            let copy = try Archive(url: result.output, accessMode: .read)
            XCTAssertEqual(source.map(\.path), copy.map(\.path))
            for entry in source {
                let out = try XCTUnwrap(copy[entry.path])
                if entry.path.hasSuffix(".jpg") {
                    XCTAssertLessThan(out.uncompressedSize, entry.uncompressedSize)
                } else {
                    XCTAssertEqual(out.checksum, entry.checksum)
                }
            }
            var notice = CompletionNotice()
            notice.include(result)
            XCTAssertEqual(notice.copies, [result.output])
            XCTAssertTrue(notice.text.contains(L10n.text("completion.copies", L10n.integer(1))))
        }
    }

    func testUnchangedDocumentAndUnsupportedPackages() async throws {
        let file = folder.appendingPathComponent("text.docx")
        try makePackage(file, photo: false)
        let result = try await CompressionEngine().compress(input: file, mode: .both, settings: .init())
        XCTAssertEqual(result.effectiveOutcome, .originalKept)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["text.docx"])
        for extra in ["_xmlsignatures/sig1.xml", "../unsafe", "word/vbaProject.bin", "WORD/document.xml"] {
            let source = folder.appendingPathComponent(UUID().uuidString + ".docx")
            try makePackage(source, extra: extra, photo: false)
            XCTAssertThrowsError(
                try DocumentCompressionWorker.compress(
                    input: source, output: folder.appendingPathComponent("out.docx"), quality: 0.85))
        }
        let fake = folder.appendingPathComponent("fake.pdf")
        try FileManager.default.copyItem(at: file, to: fake)
        let wrong = try await InputBatch.inspect([fake], mode: .both, enabledKinds: [.document])
        XCTAssertEqual(wrong.rejected.first?.reason.key, "error.mediaMismatch")
        let wrongMode = try await InputBatch.inspect([file], mode: .video, enabledKinds: [.document])
        XCTAssertEqual(wrongMode.rejected.first?.reason.key, "error.mediaMode")
    }

    func testPDFKeepsPagesAndRejectsForms() async throws {
        let input = folder.appendingPathComponent("scan.pdf")
        var page = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = try XCTUnwrap(CGContext(input as CFURL, mediaBox: &page, nil))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            context.draw(try picture(), in: page)
            context.endPDFPage()
        }
        context.closePDF()
        let original = try Data(contentsOf: input)
        let result = try await CompressionEngine().compress(input: input, mode: .both, settings: .init())
        XCTAssertEqual(try Data(contentsOf: input), original)
        XCTAssertEqual(PDFDocument(url: result.output)?.pageCount, 2)
        XCTAssertNotEqual(result.effectiveOutcome, .replaced)
        let doc = try XCTUnwrap(PDFDocument(url: input))
        let widget = PDFAnnotation(bounds: page, forType: .widget, withProperties: nil)
        widget.widgetFieldType = .text
        doc.page(at: 0)?.addAnnotation(widget)
        let form = folder.appendingPathComponent("form.pdf")
        XCTAssertTrue(doc.write(to: form))
        XCTAssertThrowsError(try PDFCompressionWorker.compress(form, output: folder.appendingPathComponent("out.pdf")))
    }
}

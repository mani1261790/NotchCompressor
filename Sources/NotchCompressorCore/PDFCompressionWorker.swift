import PDFKit
import Quartz

/// Create a screen-reading copy. Never flatten a page or overwrite the source.
enum PDFCompressionWorker {
    private static let unsupported = CompressionError.localized(.init("error.documentStructure"))
    private static let changed = CompressionError.localized(.init("error.pdfPreservation"))

    static func compress(_ input: URL, output: URL) throws {
        guard let original = PDFDocument(url: input), !original.isEncrypted, original.pageCount > 0,
            let catalog = original.documentRef?.catalog,
            !contains(
                catalog,
                keys: ["AcroForm", "Perms", "Collection", "AF", "OpenAction", "AA", "OCProperties", "OutputIntents"])
        else { throw unsupported }
        var names: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "Names", &names), let names,
            contains(names, keys: ["EmbeddedFiles", "JavaScript"])
        {
            throw unsupported
        }
        guard original.pageCount <= 1000 else { throw DocumentCompressionWorker.tooLarge }
        for index in 0..<original.pageCount {
            guard let page = original.page(at: index), let dictionary = page.pageRef?.dictionary,
                !contains(dictionary, keys: ["AA", "AF"]),
                page.annotations.allSatisfy({ annotation in
                    guard let type = annotation.type,
                        !["Widget", "FileAttachment", "Sound", "Movie", "RichMedia", "3D", "Screen"].contains(type)
                    else { return false }
                    return annotation.action == nil || annotation.action is PDFActionURL
                        || annotation.action is PDFActionGoTo
                })
            else { throw unsupported }
        }
        let filterURL = URL(fileURLWithPath: "/System/Library/Filters/Reduce File Size.qfilter")
        guard let filter = QuartzFilter(url: filterURL),
            original.write(to: output, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]),
            let copy = PDFDocument(url: output), copy.pageCount == original.pageCount
        else { throw changed }
        guard try Fingerprint(output).size < Fingerprint(input).size else { return }
        // Reopen both documents independently of PDFKit's mutable writer state.
        guard let source = PDFDocument(url: input), sameOutline(source.outlineRoot, copy.outlineRoot, depth: 0) else {
            throw changed
        }
        for index in 0..<source.pageCount {
            try autoreleasepool {
                guard let a = source.page(at: index), let b = copy.page(at: index),
                    a.rotation == b.rotation, a.bounds(for: .mediaBox) == b.bounds(for: .mediaBox),
                    a.bounds(for: .cropBox) == b.bounds(for: .cropBox),
                    // Quartz can change PDFKit's inferred inter-glyph whitespace.
                    a.string?.filter({ !$0.isWhitespace }) == b.string?.filter({ !$0.isWhitespace }),
                    a.annotations.count == b.annotations.count
                else { throw changed }
                for (left, right) in zip(a.annotations, b.annotations) {
                    guard left.type == right.type, left.contents == right.contents, left.bounds == right.bounds,
                        left.url == right.url, sameDestination(left.destination, right.destination),
                        sameAction(left.action, right.action)
                    else { throw changed }
                }
                let left = try preview(a)
                let right = try preview(b)
                var difference = 0
                for i in left.indices { difference += abs(Int(left[i]) - Int(right[i])) }
                guard difference < left.count * 6 else { throw changed }
            }
        }
    }

    private static func contains(_ dictionary: CGPDFDictionaryRef, keys: [String]) -> Bool {
        keys.contains { CGPDFDictionaryGetObject(dictionary, $0, nil) }
    }

    private static func sameDestination(_ a: PDFDestination?, _ b: PDFDestination?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        guard let left = a.page, let right = b.page else { return false }
        return left.document?.index(for: left) == right.document?.index(for: right) && a.point == b.point
    }

    private static func sameAction(_ a: PDFAction?, _ b: PDFAction?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (left as PDFActionURL, right as PDFActionURL): return left.url == right.url
        case let (left as PDFActionGoTo, right as PDFActionGoTo):
            return sameDestination(left.destination, right.destination)
        default: return false
        }
    }

    private static func sameOutline(_ a: PDFOutline?, _ b: PDFOutline?, depth: Int) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        guard depth < 64, a.label == b.label, a.numberOfChildren == b.numberOfChildren,
            sameDestination(a.destination, b.destination), sameAction(a.action, b.action)
        else { return false }
        return (0..<a.numberOfChildren).allSatisfy { sameOutline(a.child(at: $0), b.child(at: $0), depth: depth + 1) }
    }

    private static func preview(_ page: PDFPage) throws -> Data {
        let side = 256
        let box = CGRect(x: 0, y: 0, width: side, height: side)
        guard let ref = page.pageRef,
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let data = context.data
        else { throw changed }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(box)
        context.concatenate(ref.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(ref)
        return Data(bytes: data, count: side * side * 4)
    }
}

import Foundation
import ImageIO
import PDFKit

// Run only inside a fresh benchmark directory, against the generated test fixtures.
guard CommandLine.arguments.dropFirst().first == "--generated-fixtures" else {
    fatalError("Run compare-file-formats.py to generate the test cases")
}
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let out = root.appendingPathComponent("candidate")
guard
    try FileManager.default.contentsOfDirectory(atPath: out.path).sorted() == [
        "compact.jpg", "diagram.png", "render", "texture.jpg",
    ]
else {
    fatalError("Use a fresh benchmark directory")
}
for name in ["photo.pdf", "text.pdf", "lossless.pdf", "compact.pdf"] {
    guard let doc = PDFDocument(url: root.appendingPathComponent(name)), !doc.isEncrypted,
        doc.write(
            to: out.appendingPathComponent(name),
            withOptions: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true])
    else { fatalError("PDFKit test failed for " + name) }
}

enum TrialError: Error { case write, decode, mismatch }
func decode(_ url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        CGImageSourceGetCount(source) == 1,
        let image = CGImageSourceCreateImageAtIndex(
            source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
        CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { throw TrialError.decode }
    return image
}
func encode(_ image: CGImage, _ url: URL, _ type: String, _ options: [CFString: Any]) throws {
    guard !FileManager.default.fileExists(atPath: url.path),
        let target = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)
    else { throw TrialError.write }
    CGImageDestinationAddImage(target, image, options as CFDictionary)
    guard CGImageDestinationFinalize(target) else { throw TrialError.write }
}
let raw = try decode(root.appendingPathComponent("texture.tif"))
try encode(
    raw, out.appendingPathComponent("from-raw.jpg"), "public.jpeg", [kCGImageDestinationLossyCompressionQuality: 0.85])
let types = CGImageDestinationCopyTypeIdentifiers() as! [String]
for (ext, type) in [
    ("heic", "public.heic"), ("avif", "public.avif"), ("jp2", "public.jpeg-2000"), ("tif", "public.tiff"),
] {
    guard types.contains(type) else { print(ext, "no encoder"); continue }
    do {
        let file = "texture." + ext
        let input = root.appendingPathComponent(file)
        let output = out.appendingPathComponent(file)
        if ext != "tif" { try encode(raw, input, type, [kCGImageDestinationLossyCompressionQuality: 0.95]) }
        let original = try decode(input)
        let options: [CFString: Any] =
            ext == "tif"
            ? [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 8]]
            : [kCGImageDestinationLossyCompressionQuality: 0.85]
        try encode(original, output, type, options)
        let result = try decode(output)
        guard original.width == result.width, original.height == result.height,
            original.bitsPerComponent == result.bitsPerComponent
        else { throw TrialError.mismatch }
        print(ext, "ok", try Data(contentsOf: input).count, try Data(contentsOf: output).count)
    } catch { print(ext, "failed", error); throw error }
}

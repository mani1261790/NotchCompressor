import Foundation
import ZIPFoundation

/// Runs in the isolated helper. Never extract archive paths to the filesystem.
enum DocumentCompressionWorker {
    static let invalid = CompressionError.localized(.init("error.documentStructure"))
    static let tooLarge = CompressionError.localized(.init("error.documentTooLarge"))

    static func checkHeader(_ input: URL, size: Int64) throws {
        guard size <= 128 * 1024 * 1024 else { throw tooLarge }
        let file = try FileHandle(forReadingFrom: input)
        defer { try? file.close() }
        let signature = input.pathExtension.lowercased() == "pdf" ? Data("%PDF-".utf8) : Data([80, 75, 3, 4])
        guard try file.read(upToCount: signature.count) == signature else {
            throw CompressionError.localized(.init("error.mediaMismatch"))
        }
    }

    static func compress(input: URL, output: URL, quality: Double) throws {
        let size = try InputFile.validate(input, extensions: MediaInputInspector.documentExtensions)
        try checkHeader(input, size: size)
        guard !FileManager.default.fileExists(atPath: output.path) else { throw invalid }
        let ext = input.pathExtension.lowercased()
        if ext == "pdf" {
            try PDFCompressionWorker.compress(input, output: output)
            return
        }
        do {
            try optimizePackage(input, ext: ext, output: output, quality: quality)
        } catch let error as CompressionError { throw error } catch { throw invalid }
    }

    private static func optimizePackage(_ input: URL, ext: String, output: URL, quality: Double) throws {
        let source = try Archive(url: input, accessMode: .read)
        let entries = try checkedEntries(source, at: input)
        var parts = [String: Data]()
        for entry in entries {
            parts[entry.path] = try read(entry, from: source)
        }
        let media = try validate(parts, entries: entries, ext: ext)
        var changed = false
        for entry in entries where entry.path.hasPrefix(media) && entry.type == .file {
            let suffix = (entry.path as NSString).pathExtension.lowercased()
            guard ["jpg", "jpeg", "png"].contains(suffix), let data = parts[entry.path] else { continue }
            if let smaller = try autoreleasepool(invoking: {
                try optimizeImage(data, ext: suffix, in: output.deletingLastPathComponent(), quality: quality)
            }) {
                parts[entry.path] = smaller
                changed = true
            }
        }
        guard changed else {
            // Return a same-size candidate so the normal commit reports originalKept.
            try FileManager.default.copyItem(at: input, to: output)
            return
        }
        let target = try Archive(url: output, accessMode: .create)
        for entry in entries {
            guard let data = parts[entry.path] else { throw invalid }
            try target.addEntry(
                with: entry.path, type: entry.type, uncompressedSize: Int64(data.count),
                modificationDate: entry.fileAttributes[.modificationDate] as? Date ?? Date(),
                compressionMethod: entry.isCompressed ? .deflate : .none
            ) { offset, length in
                data.subdata(in: Int(offset)..<(Int(offset) + length))
            }
        }
        let reopened = try Archive(url: output, accessMode: .read)
        let results = try checkedEntries(reopened, at: output)
        guard results.count == entries.count else { throw invalid }
        for (before, after) in zip(entries, results) {
            guard before.path == after.path, before.type == after.type,
                before.isCompressed == after.isCompressed,
                try read(after, from: reopened) == parts[before.path]
            else { throw invalid }
        }
    }

    private static func optimizeImage(_ data: Data, ext: String, in folder: URL, quality: Double) throws -> Data? {
        let temporary = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        let candidate = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        defer {
            try? FileManager.default.removeItem(at: temporary)
            try? FileManager.default.removeItem(at: candidate)
        }
        try data.write(to: temporary, options: .withoutOverwriting)
        // Unsupported pictures (for example, animated PNG) remain byte-for-byte intact.
        do { try ImageCompressionWorker.compress(input: temporary, output: candidate, quality: quality) } catch let
            error as CompressionError
        {
            if error.localizedMessage.key == "error.imageWrite" { throw error }
            return nil
        }
        let result = try Data(contentsOf: candidate)
        return result.count < data.count ? result : nil
    }

    // ZIPFoundation iteration may stop early on an unreadable or encrypted entry.
    // Check the declared count independently. Only single-volume classic ZIPs are accepted.
    private static func checkedEntries(_ archive: Archive, at url: URL) throws -> [Entry] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= 22 else { throw invalid }
        try handle.seek(toOffset: size - min(size, 65557))
        guard let tail = try handle.readToEnd(),
            let offset = tail.range(of: Data([80, 75, 5, 6]), options: .backwards)?.lowerBound,
            offset + 22 <= tail.count
        else { throw invalid }
        func field(_ i: Int) -> Int { Int(tail[offset + i]) | (Int(tail[offset + i + 1]) << 8) }
        let count = field(10)
        guard field(4) == 0, field(6) == 0, field(8) == count, count > 0,
            offset + 22 + field(20) == tail.count
        else { throw invalid }
        guard count <= 10000 else { throw tooLarge }
        var entries = [Entry]()
        var names = Set<String>()
        var total: UInt64 = 0
        for entry in archive {
            let path = entry.path.lowercased()
            let components = path.split(separator: "/")
            guard entries.count < count, entry.type != .symlink,
                !components.isEmpty, !path.hasPrefix("/"), !path.contains("//"), !path.contains("\\"),
                !path.contains(":"), !path.contains("\0"), !path.contains("\u{fffd}"),
                !components.contains(".."), !components.contains("."), names.insert(path).inserted,
                !path.hasPrefix("_xmlsignatures/"), !(path.hasPrefix("meta-inf/") && path.contains("signature")),
                !path.contains("vbaproject"), !path.hasPrefix("basic/"),
                !path.hasPrefix("scripts/"), !path.contains("/activex/"),
                !path.contains("/embeddings/"), !path.hasPrefix("object ")
            else { throw invalid }
            guard entry.uncompressedSize <= 128 * 1024 * 1024,
                entry.compressedSize <= size
            else { throw tooLarge }
            total += entry.uncompressedSize
            guard total <= 256 * 1024 * 1024 else { throw tooLarge }
            entries.append(entry)
        }
        guard entries.count == count else { throw invalid }
        return entries
    }

    private static func read(_ entry: Entry, from archive: Archive) throws -> Data {
        var data = Data()
        let checksum = try archive.extract(entry) { chunk in
            guard data.count + chunk.count <= entry.uncompressedSize else { throw tooLarge }
            data.append(chunk)
        }
        guard checksum == entry.checksum, data.count == entry.uncompressedSize else { throw invalid }
        return data
    }

    private static func validate(_ parts: [String: Data], entries: [Entry], ext: String) throws -> String {
        func xml(_ name: String) throws -> String {
            guard let data = parts[name], let string = String(data: data, encoding: .utf8),
                !string.contains("<!DOCTYPE"), !string.contains("<!ENTITY")
            else { throw invalid }
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            guard parser.parse(), parser.parserError == nil else { throw invalid }
            return string
        }
        if let format = ["odt": "text", "odp": "presentation", "ods": "spreadsheet"][ext] {
            let mime = "application/vnd.oasis.opendocument." + format
            let manifest = try xml("META-INF/manifest.xml")
            guard entries.first?.path == "mimetype", entries.first?.isCompressed == false,
                parts["mimetype"] == Data(mime.utf8), manifest.contains(mime),
                !manifest.contains("encryption-data"), try xml("content.xml").contains("document-content")
            else { throw invalid }
            return "Pictures/"
        }
        let formats = [
            "docx": ("word/document.xml", "wordprocessingml.document"),
            "pptx": ("ppt/presentation.xml", "presentationml.presentation"),
            "xlsx": ("xl/workbook.xml", "spreadsheetml.sheet"),
        ]
        guard let (main, format) = formats[ext] else { throw invalid }
        let types = try xml("[Content_Types].xml")
        guard types.contains("application/vnd.openxmlformats-officedocument." + format + ".main+xml"),
            !types.lowercased().contains("macroenabled"), !types.lowercased().contains("digital-signature"),
            try xml("_rels/.rels").contains(main), try !xml(main).isEmpty
        else { throw invalid }
        return (main as NSString).deletingLastPathComponent + "/media/"
    }
}

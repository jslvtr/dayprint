import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct JournalDay: Hashable, Comparable, Identifiable, Sendable {
    static var calendar: Calendar { Calendar(identifier: .gregorian) }
    static var today: Self { Self(Date()) }

    let year: Int
    let month: Int
    let day: Int

    init(_ date: Date) {
        let components = Self.calendar.dateComponents([.year, .month, .day], from: date)
        year = components.year!
        month = components.month!
        day = components.day!
    }

    init?(filename: String) {
        let parts = filename.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...9999).contains(parts[0]),
              (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        (year, month, day) = (parts[0], parts[1], parts[2])
        guard id == filename, Self(date) == self else { return nil }
    }

    var id: String { String(format: "%04d-%02d-%02d", year, month, day) }
    var date: Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

struct JournalEntry: Identifiable, Sendable {
    let day: JournalDay
    let original: URL
    let revision: UUID
    var id: JournalDay { day }
}

struct ImportedPhoto: Transferable, Sendable {
    let file: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return Self(file: destination)
        }
    }
}

struct ShareBatch: Identifiable, Sendable {
    let directory: URL
    let files: [URL]
    var id: URL { directory }
}

enum PhotoError: LocalizedError {
    case unreadable
    case exportFailed(JournalDay)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "Dayprint couldn’t open this photo. Try choosing another image."
        case .exportFailed(let day):
            "Dayprint couldn’t create a JPEG for \(day.date.formatted(date: .abbreviated, time: .omitted))."
        }
    }
}

actor JournalStorage {
    private let directory: URL
    private let exports: URL

    init(directory: URL? = nil, exports: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory
            .appending(path: "Journal", directoryHint: .isDirectory)
        self.exports = exports ?? URL.temporaryDirectory
            .appending(path: "Dayprint Exports", directoryHint: .isDirectory)
    }

    func entries() throws -> [JournalEntry] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        ).compactMap { url in
            guard url.pathExtension == "photo",
                  let day = JournalDay(filename: url.deletingPathExtension().lastPathComponent)
            else { return nil }
            return JournalEntry(day: day, original: url, revision: UUID())
        }.sorted { $0.day > $1.day }
    }

    func save(_ photo: ImportedPhoto, on day: JournalDay) throws -> JournalEntry {
        guard let source = CGImageSourceCreateWithURL(photo.file as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { throw PhotoError.unreadable }

        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = directory.appending(path: day.id + ".photo")
        let staged = directory.appending(path: "." + UUID().uuidString)
        defer { try? manager.removeItem(at: staged) }
        try manager.copyItem(at: photo.file, to: staged)
        if manager.fileExists(atPath: original.path) {
            _ = try manager.replaceItemAt(original, withItemAt: staged)
        } else {
            try manager.moveItem(at: staged, to: original)
        }
        return JournalEntry(day: day, original: original, revision: UUID())
    }

    func remove(_ entry: JournalEntry) throws {
        try FileManager.default.removeItem(at: entry.original)
    }

    func export(_ entries: [JournalEntry]) throws -> ShareBatch {
        let folder = exports.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        do {
            for entry in entries.sorted(by: { $0.day < $1.day }) {
                let file = folder.appending(path: entry.day.id + ".jpg")
                try writeJPEG(for: entry, to: file)
                files.append(file)
            }
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        return ShareBatch(directory: folder, files: files)
    }

    func pruneExports() {
        let manager = FileManager.default
        let folders = try? manager.contentsOfDirectory(
            at: exports, includingPropertiesForKeys: [.creationDateKey]
        )
        let cutoff = Date.now.addingTimeInterval(-86_400)
        for folder in folders ?? [] {
            if let created = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate,
               created < cutoff {
                try? manager.removeItem(at: folder)
            }
        }
    }

    private func writeJPEG(for entry: JournalEntry, to destination: URL) throws {
        guard let source = CGImageSourceCreateWithURL(entry.original as CFURL, nil),
              let writer = CGImageDestinationCreateWithURL(
                destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil
              )
        else { throw PhotoError.exportFailed(entry.day) }

        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let image = CGImageSourceCreateImageAtIndex(source, index, nil)
        else { throw PhotoError.exportFailed(entry.day) }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyOrientation: properties?[kCGImagePropertyOrientation] ?? 1
        ]
        CGImageDestinationAddImage(writer, image, options as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw PhotoError.exportFailed(entry.day) }
    }
}

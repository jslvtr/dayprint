import ImageIO
import PhotosUI
import SwiftUI

@main
struct DayprintApp: App {
    var body: some Scene {
        WindowGroup {
            JournalView()
                .preferredColorScheme(.light)
        }
    }
}

@MainActor @Observable
final class JournalModel {
    private let storage = JournalStorage()
    private(set) var entries: [JournalEntry] = []
    private(set) var loading = true
    private(set) var working = false
    var errorMessage: String?
    var share: ShareBatch?

    func load() async {
        do { entries = try await storage.entries() }
        catch { errorMessage = error.localizedDescription }
        loading = false
        await storage.pruneExports()
    }

    func importPhoto(_ item: PhotosPickerItem, on day: JournalDay) async {
        guard !working, !loading else { return }
        working = true
        defer { working = false }
        do {
            // Releasing the picker item does not release the staged file.
            guard let photo = try await item.loadTransferable(type: ImportedPhoto.self)
            else { throw PhotoError.unreadable }
            defer { try? FileManager.default.removeItem(at: photo.file) }
            try Task.checkCancellation()
            let entry = try await storage.save(photo, on: day)
            entries.removeAll { $0.day == day }
            entries.append(entry)
            entries.sort { $0.day > $1.day }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func remove(_ entry: JournalEntry) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            try await storage.remove(entry)
            entries.removeAll { $0.day == entry.day }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func export(_ days: Set<JournalDay>) async {
        let selected = entries.filter { days.contains($0.day) }
        guard !working, !selected.isEmpty else { return }
        working = true
        defer { working = false }
        do { share = try await storage.export(selected) }
        catch { errorMessage = error.localizedDescription }
    }
}

enum Paper {
    static let background = Color(red: 0.97, green: 0.94, blue: 0.87)
    static let card = Color(red: 1, green: 0.99, blue: 0.96)
    static let ink = Color(red: 0.13, green: 0.16, blue: 0.12)
    static let moss = Color(red: 0.35, green: 0.37, blue: 0.27)
    static let red = Color(red: 0.65, green: 0.20, blue: 0.14)
    static let olive = Color(red: 0.89, green: 0.88, blue: 0.76)
    static let yellow = Color(red: 0.98, green: 0.80, blue: 0.38)

    static func heading(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black, design: .serif)
    }

    static let stamp = Font.system(.caption, design: .monospaced).weight(.semibold)
}

struct PhotoPreview: View {
    let entry: JournalEntry
    let maxPixelSize: Int
    var fills = true

    @State private var preview: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Paper.olive
                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: fills ? .fill : .fit)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .accessibilityLabel("Journal photo")
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark")
                        .accessibilityLabel("Photo unavailable")
                } else {
                    ProgressView()
                }
            }
        }
        .clipped()
        .task(id: entry.revision) {
            preview = nil
            failed = false
            let url = entry.original
            let limit = maxPixelSize
            let result = await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithURL(
                    url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
                ) else { return nil as CGImage? }
                return CGImageSourceCreateThumbnailAtIndex(
                    source, CGImageSourceGetPrimaryImageIndex(source), [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: limit
                    ] as CFDictionary
                )
            }.value
            guard !Task.isCancelled else { return }
            preview = result.map { UIImage(cgImage: $0) }
            failed = preview == nil
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let files: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

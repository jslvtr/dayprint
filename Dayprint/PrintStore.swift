import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PrintCountry: String, CaseIterable, Identifiable, Codable, Sendable {
    case unitedKingdom = "GB"
    case unitedStates = "US"

    var id: String { rawValue }
    var name: String { self == .unitedKingdom ? "United Kingdom" : "United States" }
    var postalCodeLabel: String { self == .unitedKingdom ? "Postcode" : "ZIP code" }
    var currency: String { self == .unitedKingdom ? "GBP" : "USD" }

    func normalizedPostalCode(_ input: String) -> String? {
        let code = input.uppercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let pattern = self == .unitedKingdom
            ? #"^[A-Z]{1,2}[0-9][A-Z0-9]? ?[0-9][A-Z]{2}$|^GIR ?0AA$"#
            : #"^[0-9]{5}(-[0-9]{4})?$"#
        guard code.range(of: pattern, options: .regularExpression) != nil else { return nil }
        guard self == .unitedKingdom else { return code }

        let compact = code.replacingOccurrences(of: " ", with: "")
        return "\(compact.dropLast(3)) \(compact.suffix(3))"
    }
}

struct PrintProduct: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let size: String
    let paper: String
    let shortEdgePixels: Int
    let longEdgePixels: Int

    var title: String { "\(size) · \(paper)" }
}

struct PrintQuoteRequest: Codable, Equatable, Sendable {
    let country: PrintCountry
    let postalCode: String
    let productID: String
    let photoCount: Int
    let copiesPerPhoto: Int
}

struct PrintQuote: Codable, Sendable {
    let id: String
    let currency: String
    let prints: Int
    let shipping: Int
    let tax: Int
    let total: Int
    let expiresAt: Date

    func formatted(_ minorUnits: Int) -> String {
        (Decimal(minorUnits) / 100).formatted(.currency(code: currency))
    }
}

enum PrintOrderError: LocalizedError {
    case unavailable
    case invalidResponse
    case quoteExpired
    case uploadTooLarge
    case unreadablePhoto(JournalDay)

    var errorDescription: String? {
        switch self {
        case .unavailable: "The print service is unavailable. Please try again."
        case .invalidResponse: "Dayprint couldn’t read the print service’s response. Please try again."
        case .quoteExpired: "This quote expired. Get a new quote to continue."
        case .uploadTooLarge: "This batch is too large. Try ordering fewer photos at a time."
        case .unreadablePhoto(let day):
            "Dayprint couldn’t prepare the photo from \(day.date.formatted(date: .abbreviated, time: .omitted))."
        }
    }
}

struct PrintStore: Sendable {
    static let configured: Self? = {
        let setting = Bundle.main.object(forInfoDictionaryKey: "DayprintPrintAPIURL") as? String
        if let url = setting.flatMap(URL.init(string:)),
           Self.isHTTPS(url), url.query == nil, url.fragment == nil {
            return Self(baseURL: url, session: URLSession(configuration: .ephemeral))
        }
        #if DEBUG
        return Self(baseURL: nil)
        #else
        return nil
        #endif
    }()

    let baseURL: URL?
    var isDemo: Bool { baseURL == nil }

    private let session: URLSession
    private let artwork = PrintArtwork()

    init(baseURL: URL?, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func products(in country: PrintCountry) async throws -> [PrintProduct] {
        guard let baseURL else {
            return [
                PrintProduct(id: "photo-4x6", size: "4 × 6 in", paper: "Standard photo paper",
                             shortEdgePixels: 1200, longEdgePixels: 1800),
                PrintProduct(id: "photo-5x7-pro", size: "5 × 7 in", paper: "Pro lustre",
                             shortEdgePixels: 1500, longEdgePixels: 2100),
                PrintProduct(id: "photo-8x10-pro", size: "8 × 10 in", paper: "Pro lustre",
                             shortEdgePixels: 2400, longEdgePixels: 3000),
                PrintProduct(id: "matte-11x14", size: "11 × 14 in", paper: "Fine art matte",
                             shortEdgePixels: 3300, longEdgePixels: 4200)
            ]
        }

        let url = baseURL.appending(path: "v1/print/products")
            .appending(queryItems: [URLQueryItem(name: "country", value: country.rawValue)])
        let (data, response) = try await session.data(from: url)
        let products = try decode([PrintProduct].self, data, response)
        guard Set(products.map(\.id)).count == products.count,
              products.allSatisfy({
                  !$0.id.isEmpty && !$0.size.isEmpty && !$0.paper.isEmpty
                      && $0.shortEdgePixels > 0 && $0.longEdgePixels >= $0.shortEdgePixels
              })
        else { throw PrintOrderError.invalidResponse }
        return products
    }

    func quote(for basket: PrintQuoteRequest) async throws -> PrintQuote {
        guard let baseURL else {
            let price = ["photo-4x6": 75, "photo-5x7-pro": 150, "photo-8x10-pro": 275, "matte-11x14": 550]
            let prints = (price[basket.productID] ?? 75) * basket.photoCount * basket.copiesPerPhoto
            let shipping = basket.country == .unitedKingdom ? 300 : 500
            return PrintQuote(id: UUID().uuidString, currency: basket.country.currency, prints: prints,
                              shipping: shipping, tax: 0, total: prints + shipping,
                              expiresAt: .now.addingTimeInterval(900))
        }

        var request = URLRequest(url: baseURL.appending(path: "v1/print/quotes"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(basket)
        let (data, response) = try await session.data(for: request)
        let quote = try decode(PrintQuote.self, data, response)
        guard !quote.id.isEmpty, quote.currency == basket.country.currency,
              quote.prints >= 0, quote.shipping >= 0, quote.tax >= 0, quote.total >= 0
        else { throw PrintOrderError.invalidResponse }
        guard quote.expiresAt > .now else { throw PrintOrderError.quoteExpired }
        return quote
    }

    func checkout(for quote: PrintQuote, key: UUID, product: PrintProduct, entries: [JournalEntry]) async throws -> URL? {
        struct Checkout: Decodable { let checkoutURL: URL }

        guard quote.expiresAt > .now else { throw PrintOrderError.quoteExpired }
        let boundary = UUID().uuidString
        let file = try await artwork.multipart(quoteID: quote.id, product: product, entries: entries, boundary: boundary)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard quote.expiresAt > .now else { throw PrintOrderError.quoteExpired }
        guard let baseURL else { return nil }

        var request = URLRequest(url: baseURL.appending(path: "v1/print/checkouts"), timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(key.uuidString, forHTTPHeaderField: "Idempotency-Key")
        let (data, response) = try await session.upload(for: request, fromFile: file)
        let checkout = try decode(Checkout.self, data, response)
        guard Self.isHTTPS(checkout.checkoutURL) else { throw PrintOrderError.invalidResponse }
        return checkout.checkoutURL
    }

    private static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
            && url.user == nil && url.password == nil
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ data: Data, _ response: URLResponse) throws -> Value {
        guard let response = response as? HTTPURLResponse else { throw PrintOrderError.invalidResponse }
        switch response.statusCode {
        case 200..<300:
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            guard let result = try? decoder.decode(type, from: data) else { throw PrintOrderError.invalidResponse }
            return result
        case 410: throw PrintOrderError.quoteExpired
        case 413: throw PrintOrderError.uploadTooLarge
        default: throw PrintOrderError.unavailable
        }
    }
}

struct PrintCrop: Sendable {
    let image: CGImage
    let isBelowRecommendedResolution: Bool
}

actor PrintArtwork {
    func preview(for entry: JournalEntry, product: PrintProduct) throws -> PrintCrop {
        try crop(entry, product: product, preview: true)
    }

    func multipart(quoteID: String, product: PrintProduct, entries: [JournalEntry], boundary: String) throws -> URL {
        struct Metadata: Encodable { let quoteID: String }

        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".multipart")
        try Data().write(to: file, options: .completeFileProtection)
        do {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.write(contentsOf: Data(("--\(boundary)\r\n"
                + "Content-Disposition: form-data; name=\"metadata\"\r\n"
                + "Content-Type: application/json\r\n\r\n").utf8))
            try handle.write(contentsOf: JSONEncoder().encode(Metadata(quoteID: quoteID)))
            for (index, entry) in entries.enumerated() {
                try Task.checkCancellation()
                let data = try autoreleasepool { try jpeg(for: entry, product: product) }
                try handle.write(contentsOf: Data(("\r\n--\(boundary)\r\n"
                    + "Content-Disposition: form-data; name=\"photos\"; filename=\"photo-\(index + 1).jpg\"\r\n"
                    + "Content-Type: image/jpeg\r\n\r\n").utf8))
                try handle.write(contentsOf: data)
            }
            try handle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
            return file
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    private func crop(_ entry: JournalEntry, product: PrintProduct, preview: Bool) throws -> PrintCrop {
        guard let source = CGImageSourceCreateWithURL(
            entry.original as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
        ) else { throw PrintOrderError.unreadablePhoto(entry.day) }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw PrintOrderError.unreadablePhoto(entry.day) }

        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        let sourceWidth = Double(rotated ? height : width)
        let sourceHeight = Double(rotated ? width : height)
        let landscape = sourceWidth >= sourceHeight
        let targetWidth = Double(landscape ? product.longEdgePixels : product.shortEdgePixels)
        let targetHeight = Double(landscape ? product.shortEdgePixels : product.longEdgePixels)
        let ratio = targetWidth / targetHeight
        let cropWidth = min(sourceWidth, sourceHeight * ratio)
        let cropHeight = min(sourceHeight, sourceWidth / ratio)

        let qualityScale = min(cropWidth / targetWidth, cropHeight / targetHeight)
        let scale = min(1, qualityScale, preview ? 500 / max(targetWidth, targetHeight) : 1)
        let outputWidth = max(1, Int((targetWidth * scale).rounded(.down)))
        let outputHeight = max(1, Int((targetHeight * scale).rounded(.down)))
        let decodeScale = min(1, scale / qualityScale)
        let thumbnailLimit = max(1, Int((max(sourceWidth, sourceHeight) * decodeScale).rounded(.up)))

        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailLimit
        ] as CFDictionary),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: outputWidth, height: outputHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw PrintOrderError.unreadablePhoto(entry.day) }

        let fill = max(Double(outputWidth) / Double(decoded.width), Double(outputHeight) / Double(decoded.height))
        let drawnWidth = Double(decoded.width) * fill
        let drawnHeight = Double(decoded.height) * fill
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
        context.interpolationQuality = .high
        context.draw(decoded, in: CGRect(x: (Double(outputWidth) - drawnWidth) / 2,
                                         y: (Double(outputHeight) - drawnHeight) / 2,
                                         width: drawnWidth, height: drawnHeight))
        guard let image = context.makeImage() else { throw PrintOrderError.unreadablePhoto(entry.day) }
        return PrintCrop(image: image, isBelowRecommendedResolution: qualityScale < 1)
    }

    private func jpeg(for entry: JournalEntry, product: PrintProduct) throws -> Data {
        let image = try crop(entry, product: product, preview: false).image
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw PrintOrderError.unreadablePhoto(entry.day) }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw PrintOrderError.unreadablePhoto(entry.day) }
        return data as Data
    }
}

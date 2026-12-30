import SafariServices
import SwiftUI

struct PrintSelection: Identifiable {
    let id = UUID()
    let entries: [JournalEntry]
}

struct PrintOrderView: View {
    private enum Work { case quoting, preparingCheckout }

    private struct QuotedBasket {
        let request: PrintQuoteRequest
        let quote: PrintQuote
        let checkoutKey = UUID()
        var checkoutURL: URL?
    }

    private struct CheckoutPage: Identifiable {
        let url: URL
        var id: URL { url }
    }

    let entries: [JournalEntry]
    let store: PrintStore

    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingPostcode: Bool
    @State private var country: PrintCountry = Locale.current.region?.identifier == "GB" ? .unitedKingdom : .unitedStates
    @State private var postcode = ""
    @State private var copies = 1
    @State private var printProducts: [PrintProduct] = []
    @State private var catalogueCountry: PrintCountry?
    @State private var catalogueError = false
    @State private var catalogueRetry = 0
    @State private var productID = ""
    @State private var quotedBasket: QuotedBasket?
    @State private var work: Work?
    @State private var errorMessage: String?
    @State private var checkoutPage: CheckoutPage?
    @State private var demoComplete = false

    private var products: [PrintProduct] { catalogueCountry == country ? printProducts : [] }
    private var product: PrintProduct? { products.first { $0.id == productID } }
    private var basket: PrintQuoteRequest? {
        guard let product, let postalCode = country.normalizedPostalCode(postcode) else { return nil }
        return PrintQuoteRequest(country: country, postalCode: postalCode, productID: product.id,
                                 photoCount: entries.count, copiesPerPhoto: copies)
    }

    var body: some View {
        NavigationStack {
            Form {
                if store.isDemo {
                    Section {
                        Label("Demo checkout with sample prices", systemImage: "testtube.2")
                            .font(.subheadline)
                    }
                    .listRowBackground(Paper.yellow)
                }
                delivery
                options
                if let product {
                    previews(for: product)
                    quoteSection
                }
            }
            .scrollContentBackground(.hidden)
            .background(Paper.background)
            .foregroundStyle(Paper.ink)
            .tint(Paper.red)
            .navigationTitle("Order prints")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .disabled(work != nil)
                }
            }
        }
        .interactiveDismissDisabled(work != nil)
        .task(id: "\(country.rawValue)-\(catalogueRetry)") { await loadCatalogue() }
        .onChange(of: country) {
            postcode = ""
            errorMessage = nil
        }
        .onChange(of: basket) {
            quotedBasket = nil
            errorMessage = nil
        }
        .sheet(item: $checkoutPage) { page in
            HostedCheckout(url: page.url)
                .ignoresSafeArea()
        }
        .alert("Demo complete", isPresented: $demoComplete) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your photos stayed on this device.")
        }
    }

    private var delivery: some View {
        Section("Delivery") {
            Picker("Country", selection: $country) {
                ForEach(PrintCountry.allCases) { country in
                    Text(country.name).tag(country)
                }
            }
            .listRowBackground(Paper.card)
            TextField(country.postalCodeLabel, text: $postcode)
                .textContentType(.postalCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused($editingPostcode)
                .submitLabel(.done)
                .onSubmit { editingPostcode = false }
                .listRowBackground(Paper.card)
            if !editingPostcode, !postcode.isEmpty, country.normalizedPostalCode(postcode) == nil {
                Text("Enter a valid \(country.postalCodeLabel).")
                    .font(.footnote)
                    .foregroundStyle(Paper.red)
                    .listRowBackground(Paper.card)
            }
        }
        .disabled(work != nil)
    }

    private var options: some View {
        Section("Print options") {
            if catalogueCountry != country {
                ProgressView("Loading print options")
                    .listRowBackground(Paper.card)
            } else if catalogueError {
                Button("Retry loading print options") { catalogueRetry += 1 }
                    .listRowBackground(Paper.card)
            } else if products.isEmpty {
                Text("Prints are currently unavailable for this country.")
                    .listRowBackground(Paper.card)
            } else {
                Picker("Size and paper", selection: $productID) {
                    ForEach(products) { product in
                        Text(product.title).tag(product.id)
                    }
                }
                .pickerStyle(.navigationLink)
                .listRowBackground(Paper.card)
                Stepper(value: $copies, in: 1...(Int.max / max(1, entries.count))) {
                    LabeledContent("Copies per photo", value: copies.formatted())
                }
                .listRowBackground(Paper.card)
                LabeledContent("Total prints", value: (entries.count * copies).formatted())
                    .listRowBackground(Paper.card)
            }
        }
        .disabled(work != nil)
    }

    private func previews(for product: PrintProduct) -> some View {
        Section {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(entries) { entry in
                        PrintPreview(entry: entry, product: product)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Paper.card)
        } header: {
            Text("Print previews")
        } footer: {
            Text("Photos are cropped to fill each print. The lab may trim a little more at the edges.")
        }
    }

    private var quoteSection: some View {
        Section {
            if let priced = quotedBasket, priced.request == basket {
                let quote = priced.quote
                LabeledContent("Prints", value: quote.formatted(quote.prints))
                    .listRowBackground(Paper.card)
                LabeledContent("Shipping", value: quote.formatted(quote.shipping))
                    .listRowBackground(Paper.card)
                LabeledContent("Tax", value: quote.formatted(quote.tax))
                    .listRowBackground(Paper.card)
                LabeledContent("Estimated total", value: quote.formatted(quote.total))
                    .font(.headline)
                    .listRowBackground(Paper.card)
                Button {
                    if let url = priced.checkoutURL, quote.expiresAt > .now {
                        checkoutPage = CheckoutPage(url: url)
                    } else {
                        work = .preparingCheckout
                        Task { await beginCheckout(priced) }
                    }
                } label: {
                    if work == .preparingCheckout {
                        ProgressView("Preparing photos")
                    } else {
                        Text(store.isDemo ? "Preview checkout" : "Continue to checkout")
                            .fontWeight(.semibold)
                    }
                }
                .disabled(work != nil)
                .listRowBackground(Paper.card)
            }
            Button {
                guard let basket else { return }
                editingPostcode = false
                work = .quoting
                Task { await getQuote(basket) }
            } label: {
                if work == .quoting {
                    ProgressView("Getting quote")
                } else {
                    Label(quotedBasket == nil ? "Get quote" : "Refresh quote", systemImage: "shippingbox")
                }
            }
            .disabled(basket == nil || work != nil)
            .listRowBackground(Paper.card)

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(Paper.red)
                    .listRowBackground(Paper.card)
            }
        } header: {
            Text("Quote and checkout")
        } footer: {
            if quotedBasket != nil && !store.isDemo {
                Text("Continuing uploads these photos for your order. You’ll enter your address and pay at checkout.")
            }
        }
    }

    private func loadCatalogue() async {
        let destination = country
        catalogueCountry = nil
        catalogueError = false
        do {
            let available = try await store.products(in: destination)
            guard !Task.isCancelled, country == destination else { return }
            printProducts = available
            productID = available.first?.id ?? ""
        } catch {
            guard !Task.isCancelled, country == destination else { return }
            printProducts = []
            productID = ""
            catalogueError = true
        }
        catalogueCountry = destination
    }

    private func getQuote(_ request: PrintQuoteRequest) async {
        defer { work = nil }
        errorMessage = nil
        do {
            let quote = try await store.quote(for: request)
            quotedBasket = QuotedBasket(request: request, quote: quote)
        } catch {
            show(error, fallback: "Dayprint couldn’t get a quote. Please try again.")
        }
    }

    private func beginCheckout(_ priced: QuotedBasket) async {
        defer { work = nil }
        guard let product, priced.request == basket else { return }
        errorMessage = nil
        do {
            if let url = try await store.checkout(for: priced.quote, key: priced.checkoutKey,
                                                  product: product, entries: entries) {
                quotedBasket?.checkoutURL = url
                checkoutPage = CheckoutPage(url: url)
            } else {
                demoComplete = true
            }
        } catch {
            if case PrintOrderError.quoteExpired = error { quotedBasket = nil }
            show(error, fallback: "Dayprint couldn’t start checkout. Please try again.")
        }
    }

    private func show(_ error: Error, fallback: String) {
        errorMessage = (error as? PrintOrderError)?.errorDescription ?? fallback
    }
}

private struct PrintPreview: View {
    let entry: JournalEntry
    let product: PrintProduct

    @State private var crop: PrintCrop?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Paper.olive
                if let crop {
                    Image(uiImage: UIImage(cgImage: crop.image))
                        .resizable()
                        .scaledToFit()
                        .padding(3)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 96)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.day.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline.weight(.semibold))
                if failed {
                    Text("Photo preview unavailable")
                        .font(.footnote)
                        .foregroundStyle(Paper.red)
                } else if crop?.isBelowRecommendedResolution == true {
                    Text("May look soft at this size")
                        .font(.footnote)
                        .foregroundStyle(Paper.red)
                }
            }
        }
        .frame(width: 116, alignment: .leading)
        .accessibilityElement(children: .combine)
        .task(id: product) {
            crop = nil
            failed = false
            let result = try? await PrintArtwork().preview(for: entry, product: product)
            guard !Task.isCancelled else { return }
            crop = result
            failed = result == nil
        }
    }
}

private struct HostedCheckout: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

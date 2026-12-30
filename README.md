# Dayprint

Dayprint is an iPhone photo journal for iOS 18 and later. Save one photo per calendar day. Open **Journal** to add today’s photo, swipe the print left for the next day or right for the previous day, or tap the calendar to choose a date. Open **History** to see saved days from newest to oldest. To share several days, tap **Select**, choose the photos, then tap **Share JPEGs**.

Dayprint keeps a full-resolution copy of the file delivered by Photos in its own storage. The app displays smaller previews and exports JPEGs at the source pixel dimensions, one per selected day, with filenames like `2026-12-28.jpg`. Replacing a photo updates the saved copy for that day. Deleting Dayprint from the device also deletes the local journal.

## Try photo printing

Run a Debug build, save a few photos, then open **History → Select → Order prints**. Pick a country and enter a postcode or ZIP code such as `SW1A 1AA` or `10001`. Choose a size and paper, review the crops, and tap **Get quote → Preview checkout**. Without a configured backend, Debug builds use local sample products and prices. Release builds show **Order prints** once a backend URL is configured.

## Connect a print backend

Set the `DAYPRINT_PRINT_API_URL` Xcode build setting to the public HTTPS base URL of the Dayprint backend. Store printer API keys in the backend’s secret configuration. The iPhone app expects these endpoints under the configured base URL.

See [Dayprint printing decisions](docs/printing.md) for the product scope, monthly pack rules, Go printer interface and supplier research.

### `GET /v1/print/products?country=GB`

Return a JSON array of products printable in the requested country (`GB` or `US`). Use an opaque, stable ID for each size, material and finish combination, including peel-and-stick and loose prints. Map it to the selected printer’s SKU and any finish attributes on the server. Return recommended artwork dimensions for the supplier’s print area so Dayprint can render crops and flag photos that fall below the recommended resolution.

```json
[
  {
    "id": "photo-4x6",
    "size": "4 × 6 in",
    "paper": "Standard photo paper",
    "shortEdgePixels": 1200,
    "longEdgePixels": 1800
  }
]
```

### `POST /v1/print/quotes`

Accept a JSON request such as `{"country":"GB","postalCode":"SW1A 1AA","productID":"photo-4x6","photoCount":2,"copiesPerPhoto":1}`. Resolve and validate the product and calculate the customer-facing estimate for the whole basket. The API sends no photos at this step.

```json
{
  "id": "opaque-quote-id",
  "currency": "GBP",
  "prints": 150,
  "shipping": 300,
  "tax": 90,
  "total": 540,
  "expiresAt": 1800000000
}
```

Amounts are integers in pence for `GBP` or cents for `USD`. `expiresAt` is a Unix timestamp in seconds. Save the basket with the quote ID for use at checkout.

### `POST /v1/print/checkouts`

Accept `multipart/form-data` with a JSON `metadata` part containing `{"quoteID":"opaque-quote-id"}` and one `photos` part per selected photo, each an sRGB JPEG. Use the quote’s `copiesPerPhoto` for each image, and verify the uploaded photo count against the quote. The client keeps the same `Idempotency-Key` when retrying the same checkout. Reuse the existing checkout for that key and quote even if the multipart boundary changes. Return `410` for an expired quote and `413` for a batch exceeding the upload limit.

Return `{"checkoutURL":"https://checkout.example.com/session/example"}`. The hosted page collects the full shipping address, calculates the final total, accepts payment and shows confirmation. Submit to the selected printer only after confirmed payment, with duplicate protection. The backend owns order confirmation and tracking.

### Monthly packs

Use saved journal dates in the subscriber’s chosen time zone to determine which photos belong to the month. A pack becomes claimable once the month has closed and payment has succeeded. An unclaimed pack expires after 60 days without rollover. Dayprint uploads only the selected, print-ready files when the subscriber taps **Send to print**. Consume the entitlement when the backend accepts the complete upload and creates the order in the same transaction. Both monthly and one-off orders follow the artwork retention policy below.

### Print artwork retention

Keep print-ready uploads and any rendered sheets in private, encrypted temporary storage with backups and versioning disabled. For one-off checkouts, stage the files until payment is confirmed, then hand them to the printer. Use short-lived signed URLs for printers that fetch files and direct upload where available.

- Delete staged files and renders as soon as the printer confirms it has a usable copy and can finish the order without fetching the source again. The printer adapter reports artwork readiness separately from order acceptance.
- Expire incomplete uploads and abandoned checkouts within 24 hours of the first upload. Close payment and reconcile its status before treating a checkout as abandoned. Delete files when a cancellation is confirmed.
- Cap Dayprint’s artwork retention at seven days from the first upload. Flag unresolved handoffs for review before expiry and request a fresh upload if the artwork is still needed afterward. Apply the same deadline to replacement renders and signed file access.

Keep the order record, payment and fulfillment references, and tracking details needed for support. Use the printer’s existing order copy for a replacement while it is available. Otherwise ask the customer to resubmit the photos. Confirm each printer’s use and deletion policy for customer artwork before sending live orders. [Prodigi artwork uploads and retention](https://www.prodigi.com/blog/your-first-print-api-order/) · [Printful file processing](https://developers.printful.com/docs/#tag/File-Library-API)

## Run in Xcode

Xcode 27.3 is already installed on this Mac. Open `Dayprint.xcodeproj`, choose the **Dayprint** scheme and an iPhone simulator, then press **⌘R**. Simulator builds work with the signing team unset. If there is no iPhone simulator in the destination list, use **Xcode → Settings → Components** to install the iOS runtime. [Apple’s simulator setup](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components) · [Running on simulated devices](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

Drag two test images onto the booted simulator, or import them with `xcrun simctl addmedia booted first.jpg second.jpg`. Save one today and one on a different date. Check that both appear after relaunching the app, then select both in History and share them to **Save to Files** to check the two date-named JPEGs. Replace the first photo and check that History still shows two entries.

To debug a save, open `Dayprint/Journal.swift` and click the gutter beside the first executable line in `JournalStorage.save(_:on:)`. Add or replace a photo while running from Xcode. Use the debug area to inspect the selected day and step through the copy. [Apple’s breakpoint guide](https://developer.apple.com/documentation/xcode/setting-breakpoints-to-pause-your-running-app)

## Run on your iPhone for free

1. Sign in under **Xcode → Settings → Apple Accounts**. In the **Dayprint** target under **Signing & Capabilities**, enable automatic signing and select your **Personal Team**. If Xcode reports a bundle identifier conflict, replace `com.josesalvatierra.dayprint` with a unique identifier. [Apple’s signing and device guide](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)
2. Connect and unlock your iPhone, accept the trust prompt, and pair the device in Xcode. On the iPhone, enable **Settings → Privacy & Security → Developer Mode**, restart, and confirm. Select the iPhone in Xcode and press **⌘R**. [Apple’s Developer Mode guide](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
3. Check importing and sharing with your own library, including a full-resolution HEIC photo. Free Personal Team provisioning expires after seven days. Run again from Xcode to renew it. [Apple’s membership comparison](https://developer.apple.com/help/account/basics/about-your-developer-account/)

## Invite testers with TestFlight

1. Enroll when you’re ready to distribute a beta. Apple Developer Program membership costs US$99 per year or the local price Apple shows during enrollment. Individual enrollment uses your legal name as the App Store seller. Organization enrollment requires a verified legal entity and a D‑U‑N‑S Number. [Apple’s enrollment guide](https://developer.apple.com/help/account/membership/program-enrollment/)
2. Select the paid team under **Signing & Capabilities** and create the app record in **App Store Connect** using the target’s bundle identifier. In Xcode, select a generic iOS device, choose **Product → Archive**, then use **Distribute App → App Store Connect** in Organizer. [Apple’s distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)
3. In **App Store Connect → TestFlight**, add the processed build to a group. Use internal testing for people who already have App Store Connect access. For friends, create an external group and invite them by email or public link after the first build clears TestFlight App Review. TestFlight builds expire after 90 days. [Apple’s TestFlight guide](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)

# Dayprint printing decisions

## Product and ordering

- Launch scope is the UK and US, with local production in each market verified for each product. Use printer APIs where available and support a local lab that takes jobs through a manual handoff.
- Offer peel-and-stick photo stickers and loose photo prints. Target about 54 × 86 mm for journal prints and keep larger sizes and paper or finish options available through the catalogue. Specify the finished size and the visible image area separately when a product adds borders or trim.
- Offer one-off orders for any selection of journal photos and a paid monthly pack with one print per saved day. Subscribers choose the format when they send a pack to print. The backend can quote different baskets for single prints and batches.

## Monthly packs

- Use saved journal dates to determine eligibility. Close the month after its last calendar day in the subscriber’s chosen time zone, so packs can include all 28, 29, 30 or 31 days.
- Make the pack claimable once the month closes and payment succeeds. Show the submission deadline. Any pack still unclaimed after 60 days expires without rollover.
- Keep journal photos on the device until the subscriber reviews the pack and taps **Send to print**. Freeze the pack on successful submission. Commit the order and consume the entitlement together, after accepting the complete upload. A failed upload leaves the pack available to retry until its deadline.
- A reminder one week before expiry is the proposed starting point. Billing cadence and pricing, empty months, and whether users can add or edit backdated entries during the claim window are open product decisions.

## Backend and printer interface

Go is the preferred backend language. One-off orders and monthly packs use the same fulfillment job and the same interface for API printers and manual labs.

```go
type Printer interface {
    Quote(ctx context.Context, req QuoteRequest) (Quote, error)
    Submit(ctx context.Context, job PrintJob) (Receipt, error)
    Status(ctx context.Context, ref JobRef) (JobStatus, error)
}
```

- `Quote` uses product choices, distinct photo and copy counts, and destination. Return print, shipping and tax amounts in minor units, the currency and the expiry. Receive the images when the customer orders.
- `PrintJob` is an immutable manifest with artwork references, the delivery address and a stable Dayprint fulfillment ID. Dayprint owns payment, catalogue, routing and subscription logic. The adapter maps products to printer SKUs, lays out sheets and hands off the job. A manual lab can receive work through a durable operator queue.
- Track artwork readiness separately from order acceptance. Keep the fulfillment ID and any printer order reference so an ambiguous submission can be reconciled before a retry or reroute. Submit a one-off order after payment confirmation.
- The iPhone app talks to Dayprint’s HTTPS backend. Store printer keys on the server and serve the available products by destination. The existing app supports History selection, crop previews, quotes and a hosted checkout. Its current request uses one size and paper choice and one copies-per-photo setting for the batch. The Go backend, live fulfillment and subscriptions are planned. [Current iPhone API handoff](../README.md#connect-a-print-backend)

## Photo handling

- Keep only print-ready files and any rendered sheets in private, encrypted staging with backups and versioning disabled. Stage one-off artwork during hosted checkout. A prepaid monthly pack can stream directly to a printer that accepts uploads. Use short-lived signed URLs for printers that fetch artwork.
- Delete Dayprint’s copy as soon as the printer confirms it has usable artwork. Expire abandoned checkouts and incomplete uploads within 24 hours. Cap staging at seven days from the first upload, with unresolved handoffs flagged for review before expiry.
- Keep order, payment, printer and tracking references for support. For a replacement, use the printer’s retained copy while available or request a fresh upload. Confirm each printer’s artwork use and deletion policy before going live. Prodigi’s API guide lists 30 days for submitted order artwork. Printful’s automatic artwork deletion window is unverified. [Backend retention details](../README.md#print-artwork-retention) · [Prodigi uploads and retention](https://www.prodigi.com/blog/your-first-print-api-order/) · [Printful file processing](https://developers.printful.com/docs/#tag/File-Library-API)

## Supplier research and pilot

- Prodigi is a candidate for conventional and fine-art photos in both markets. Its silver-halide C-types are the loose-print benchmark. Its UK-made `M-STI-3X4` kiss-cut vinyl is a sticker candidate that still needs a SKU-level quote. [Prodigi photo prints](https://www.prodigi.com/products/prints-and-posters/photo-prints/c-types/) · [Prodigi stickers](https://www.prodigi.com/products/stickers/kiss-cut-stickers/)
- Printful is a sticker candidate for both markets, particularly singles. PrintedSimply is a lower-cost US batch candidate. Cloudprinter is a lead for adhesive-paper sheets with local production to verify. PrintKit sells near-size loose prints through its API in packs of 48, produced in the US. [Printful sheets](https://api.printful.com/products/505) · [PrintedSimply pricing](https://printedsimply.com/sticker-printing-api) · [Cloudprinter stickers](https://www.cloudprinter.com/products/stickers) · [PrintKit catalogue](https://printkit.dev/docs/product-catalog)
- Use the current dye-sublimation prints as the quality baseline. Compare the same photos across lab samples, including skin tones, shadows and neutral greys. Evaluate crop and cut accuracy, page bulk and corner lift in the actual journal. Canon’s 54 × 85 mm dye-sub sticker stock is a near-size reference. A UK and US local-lab pilot is an option for a premium product. Final suppliers, stock, samples and live quotes are open. [Canon dye-sub sticker specifications](https://www.canon.co.uk/store/canon-selphy-qx20-portable-colour-photo-wireless-printer-dark-grey/6752C001/) · [DNP professional sticker media](https://shop.dnpphoto.eu/media/ds620sl620-6x8-15x20-sticker)

### December 2026 cost estimates

These are historical estimates for different photos shipped to one address. The estimates use published standard shipping and exclude taxes where applicable. Printful UK is shown using the USD catalogue and UK postage. Cut dimensions, pack minimums and live destination-specific prices still need verification.

| Provider and format | 1 photo | 5 photos | 10 photos | 30 photos |
|---|---:|---:|---:|---:|
| Printful UK, 54 × 86 mm sticker target | $6.79 | $12.14 | $20.09 | $46.84 |
| Printful US, 54 × 86 mm sticker target | $7.39 | $12.69 | $20.54 | $47.04 |
| PrintedSimply US, 54 × 86 mm sticker sheets | $10.30 | $12.60 | $16.40 | $30.90 |
| PrintedSimply US, 51 × 76 mm individual stickers | $7.20 | $10.00 | $13.50 | $27.50 |
| PostSnap UK, 64 × 89 mm loose prints in packs of 20 | £12.99 | £12.99 | £12.99 | £21.99 |

Printful combines singles with four-photo A5 sheets. The US estimate includes the $0.40 seasonal surcharge. PrintedSimply assumes two photos per 6 × 4 in sheet, eight per letter sheet and one parcel under 1 lb. PostSnap is a retail benchmark with a 20-print minimum. PrintKit’s 48-print pack started at $26 shipped in the US and $32 shipped internationally. [Printful singles](https://api.printful.com/products/358) · [Printful shipping](https://www.printful.com/ca/shipping) · [PrintedSimply shipping](https://printedsimply.com/pricing) · [PostSnap pack prices](https://www.postsnap.com/photo-printing/2-5x3-5-mini-prints) · [PrintKit shipping](https://socialprintstudio.com/blogs/help/how-much-is-shipping)

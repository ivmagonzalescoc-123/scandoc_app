# ScanDoc (Flutter)

Document scanner for Android and iOS. Works fully offline; the internet is only used to log in and upgrade.
Accounts and membership live in the Laravel API in `../scandoc-api`.

## Features

| | Free | Premium |
|---|:-:|:-:|
| Single-page and batch scanning | ✓ | ✓ |
| Automatic edge detection, perspective correction, drag-to-adjust corners | ✓ | ✓ |
| Paper size (Fit to scan / A4 / Letter / Legal) and margins | ✓ | ✓ |
| Save and share PDF | ✓ (small watermark at the bottom) | ✓ (no watermark) |
| Remove, reorder and rotate pages | | ✓ |
| Cut selected pages into a new document | | ✓ |
| Append more scans or pages from an existing PDF | | ✓ |

- Scanning: [`cunning_document_scanner`](https://pub.dev/packages/cunning_document_scanner), which uses ML Kit on
  Android and VisionKit on iOS. It asks for camera permission itself.
- PDFs: built on the device with [`pdf`](https://pub.dev/packages/pdf), on a background isolate.
- Imported PDFs: each page is rendered to an image at 150 dpi (via `printing`), so it can be previewed, rotated and
  reordered like a scan. Text in imported pages is no longer selectable in the exported PDF.

## Offline first

No account is needed to scan and save. The network is only used to sign up / log in, upgrade or cancel, rename the
account, and quietly re-check the account when the app opens or comes back to the foreground (skipped offline).
The account and its Premium end date are cached (token in the secure keychain/keystore), so Premium works offline
until the paid period ends.

## Run it

1. Start the API (Laragon terminal):
   ```
   cd c:\laragon\www\scandoc-api
   php artisan serve --host=0.0.0.0 --port=8000
   ```
2. Start the emulator (or plug in a phone with USB debugging), then:
   ```
   cd c:\laragon\www\scandoc_app
   flutter run
   ```
   The API address defaults to `http://10.84.1.132:8000/api` (this PC's Wi-Fi IP). If your IP changes:
   ```
   flutter run --dart-define=API_URL=http://<your-ip>:8000/api
   ```

Debug builds allow plain HTTP to reach the local API (`android/app/src/debug/AndroidManifest.xml`). Release builds
only allow HTTPS.

## Tests

```
flutter analyze
flutter test
```

## Project layout

```
lib/
  main.dart                    App start: loads documents and cached account, theme
  config.dart                  API address
  models.dart                  ScanPage, ScanDocument, ApiUser
  services/
    scanner.dart               Native scanner + PDF import
    layout.dart                Paper sizes and image placement (shared by preview and PDF)
    pdf_builder.dart           PDF writer and watermark
    exporter.dart              Save / share
    storage.dart               App storage for page images and the document list
    api.dart                   Client for the ScanDoc API
  state/
    documents_store.dart       Scan, append, cut, remove, rotate, reorder (saved to disk)
    membership_store.dart      Account session, offline cache, premium gating
  screens/                     Documents, document editor, profile, login, upgrade
  widgets/                     Paper preview and shared bits
```

## Before release

- **Payment is mocked.** The API grants Premium on `POST /api/subscription` without charging. Add real in-app
  purchases (for example RevenueCat's `purchases_flutter`) and verify receipts on the server.
- **Host the API on HTTPS** and build with `--dart-define=API_URL=https://...`.
- Change the app ID `com.scandoc.scandoc` and replace the default launcher icons.

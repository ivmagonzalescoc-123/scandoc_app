# ScanDoc (Flutter)

Document scanner for Android and iOS. Works fully offline; the internet is only used to log in and upgrade.
Accounts and membership live in the Laravel API in `../scandoc-api`.

## Features

**Test phase:** everything below is currently unlocked for everyone, with no watermark and no account
(`freeForAll` in `lib/config.dart`). To see the Free and Premium plans, run with `--dart-define=FREE_FOR_ALL=false`.

| | Free | Premium |
|---|:-:|:-:|
| Single-page and batch scanning | ✓ | ✓ |
| Automatic edge detection, perspective correction, drag-to-adjust corners | ✓ | ✓ |
| Paper size (Fit to scan / A4 / Letter / Legal) and margins | ✓ | ✓ |
| Save and share PDF | ✓ (small watermark at the bottom) | ✓ (no watermark) |
| Searchable, copyable text in PDFs (OCR) | ✓ | ✓ |
| Remove, reorder and rotate pages | | ✓ |
| Cut selected pages into a new document | | ✓ |
| Append more scans or pages from an existing PDF | | ✓ |

- Scanning: [`cunning_document_scanner`](https://pub.dev/packages/cunning_document_scanner), which uses ML Kit on
  Android and VisionKit on iOS. On Android the app must not declare the CAMERA
  permission (see `AndroidManifest.xml`); on iOS the plugin asks for it.
- PDFs: built on the device with [`pdf`](https://pub.dev/packages/pdf), on a background isolate.
- Imported PDFs: each page is rendered to an image at 150 dpi (via `printing`), so it can be previewed, rotated and
  reordered like a scan. Their text is recognized again on export.
- Text recognition: [`google_mlkit_text_recognition`](https://pub.dev/packages/google_mlkit_text_recognition), on the
  device, Latin script only. It runs on the first export of each page and is cached next to the page image. The text
  is placed invisibly over the scan (`assets/fonts/Roboto-Regular.ttf`, Apache 2.0).
- A batch scan returns at most 50 pages (`maxBatchPages` in `scanner.dart`). This is an app setting, not a scanner limit.

## Damaged document list

`documents.json` is saved one write at a time, and the previous version is kept as `documents.json.bak`. If the list
can't be read at launch, it is set aside as `documents.damaged-*.json` and the backup is used, or the list is rebuilt
from the page images. The user is told when this happens.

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
   .\tool\run.ps1
   ```
   This forwards port 8000 to this PC through adb, so it doesn't depend on the PC's IP address. For a device on the
   same Wi-Fi without a cable, `.\tool\run.ps1 -Wifi` finds the current IP. To set the address yourself:
   ```
   flutter run --dart-define=API_URL=http://<your-ip>:8000/api
   ```

Debug builds allow plain HTTP to reach the local API (`android/app/src/debug/AndroidManifest.xml`). Release builds
only allow HTTPS, and login shows an error if the build was made without an `https://` API_URL.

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
    page_text.dart             Text recognition and its cache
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

- **Everything is free** while `freeForAll` in `lib/config.dart` is true. Turn it off once payments work.
- **Payment is mocked.** The API grants Premium on `POST /api/subscription` without charging, in local development
  only; in production it refuses. Add real in-app
  purchases (for example RevenueCat's `purchases_flutter`) and verify receipts on the server.
- **Host the API on HTTPS** and build with `--dart-define=API_URL=https://...`.
- Change the app ID `com.scandoc.scandoc`.

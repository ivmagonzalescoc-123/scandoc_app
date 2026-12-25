# ScanDoc (Flutter)

Document scanner for Android and iOS. Works fully offline; the internet is only used to log in and upgrade.
Accounts and membership live in the Laravel API in `../scandoc-api`.

## Features

To unlock everything for everyone while testing, run with `--dart-define=FREE_FOR_ALL=true` (see `lib/config.dart`).

| | Free | Premium |
|---|:-:|:-:|
| Single-page and batch scanning | ✓ (50 pages per scan) | ✓ (the limit can be turned off) |
| Automatic edge detection, perspective correction, drag-to-adjust corners while scanning | ✓ | ✓ |
| Import photos, with the paper found automatically | ✓ | ✓ |
| Crop, rotate and delete pages | ✓ | ✓ |
| Filters | Original, B&W | also Magic color, Vivid, Lighten, Grayscale |
| Scan modes | ID card (one side, or front and back together on one page), receipt, QR codes and barcodes (Android) | also book (split at the fold), whiteboard |
| Draw, highlight, type and sign on pages | one document per ad watched | ✓ |
| Download pages as pictures to the gallery, or share them; copy recognized text | ✓ | ✓ |
| 13 paper sizes (A3 to A6, B4, B5, Letter, Legal, ID card…), portrait or landscape | ✓ | ✓ |
| Save and share PDF, with searchable text (OCR) | ✓ (small watermark) | ✓ (no watermark) |
| Save and share as Word (text to edit) or PowerPoint (a picture per slide) | | ✓ |
| Remove the watermark from one document by watching an ad, no account needed | ✓ | not needed |
| Brightness, contrast and sharpness; one page or all | | ✓ |
| Reorder pages, cut selected pages into a new document | | ✓ |
| Import a PDF as a new document | ✓ | ✓ |
| Join several PDFs and scans into one document | | ✓ |

- Ads: [`unity_ads_plugin`](https://pub.dev/packages/unity_ads_plugin), rewarded ads only. An ad is loaded only when
  someone chooses to watch one (`lib/services/ads.dart`). Unity shows its own privacy prompt where the law requires it.
- Scanning: [`cunning_document_scanner`](https://pub.dev/packages/cunning_document_scanner), which uses ML Kit on
  Android and VisionKit on iOS. On Android the app must not declare the CAMERA
  permission (see `AndroidManifest.xml`); on iOS the plugin asks for it.
- PDFs: built on the device with [`pdf`](https://pub.dev/packages/pdf), on a background isolate. PDF, Word and PowerPoint files are
  written to the disk page by page, so only one page is in memory. A PDF of 160 pages (203 MB) needed 86 MB of memory this way,
  and 1,053 MB before.
- Saving: on Android, `MainActivity.kt` copies the finished file to the chosen folder. `file_picker` would need the whole file
  in memory, and can end the app with a long PDF.
- Word and PowerPoint: `office_builder.dart` writes the files itself, offline. Word gets the recognized text in paragraphs,
  without the layout, tables, drawings or signatures; pages without text become pictures. Google Docs and Slides open both.
- Joining PDFs: `add_pages_screen.dart` shows small previews to choose pages and where they go; only the chosen pages
  are rendered in full.
- Imported PDFs: each page is rendered to an image at 150 dpi (via `printing`), so it can be previewed, rotated and
  reordered like a scan. Their text is recognized again on export.
- Text recognition: [`google_mlkit_text_recognition`](https://pub.dev/packages/google_mlkit_text_recognition), on the
  device, Latin script only. It runs on the first export of each page and is cached next to the page image. The text
  is placed invisibly over the scan (`assets/fonts/Roboto-Regular.ttf`, Apache 2.0).
- Smoothness: animations follow the screen's own refresh rate. On Android, `MainActivity.kt` asks for the fastest one up to
  120 Hz, because many phones keep apps at 60 Hz otherwise. A phone in battery saver can still stay at 60.
- A batch scan returns at most 50 pages (`maxBatchPages` in `scanner.dart`). This is an app setting, not a scanner limit.
  Premium can turn it off under Settings, after a warning that takes 10 seconds. It is on again after logging out and while there is
  no Premium. A document can have any number of pages.

## Page editing

**Edit** opens the page in full (`page_editor_screen.dart`). Swipe for the next one; "Apply to all" also puts a signature on every
page. Pinching out or the grid button shows all pages: tap one to open it, hold one to select several and filter, rotate, move, cut
or delete them together.

Edits (`PageEdits`: filter, corners, brightness, contrast, sharpness, marks) are always applied to the untouched original in `pages/`,
and the result is saved in `edited/`, so any change can be undone. Everything is plain Dart on a background isolate:
`image_ops.dart` straightens pages and applies filters, `edge_detector.dart` finds the paper.

Drawings, text and signatures are `Mark`s, kept as lines and text and drawn last by `marks.dart`, which the screen uses
too. They belong to a place on the cropped page, so cropping again removes them. Saved signatures are in
`signatures.json` on the phone only.

QR codes are read by Google's code scanner through a small channel in `MainActivity.kt`. It needs no camera permission.

## Damaged document list

`documents.json` is saved one write at a time, and the previous version is kept as `documents.json.bak`. If the list
can't be read at launch, it is set aside as `documents.damaged-*.json` and the backup is used, or the list is rebuilt
from the page images. The user is told when this happens.

## Offline first

No account is needed to scan and save. The network is only used to sign up / log in, upgrade or cancel, change the
name, photo or password, watch an ad, and quietly re-check the account when the app opens or comes back to the foreground (skipped offline).
When it opens, the app also asks the server for news (see below), with or without an account. That request only
describes the phone of people who are logged in and agreed to the terms, and its last answer is kept for when the phone is offline.
The account and its Premium end date are cached (token in the secure keychain/keystore), so Premium works offline
until the paid period ends.

## Signing up

People give their name, email and password, and a mobile number if they like, agree to the terms, and enter the code sent to their email
(set up in `../scandoc-api/README.md` under "Email codes"). The terms are in `lib/terms.dart`: when they change, change
`termsVersion` there and `terms_version` in the API's `config/membership.php`, and everyone is asked again. Details about
the phone (`services/device.dart`) are only sent for people who agreed.

**Mobile numbers** (`widgets/phone_field.dart`) have the flag and calling code in front. The country starts as the one the phone is in,
from its mobile network, SIM or time zone (no location permission, and it isn't sent), or else the Philippines, and can be changed.
The box takes no more digits than that country has (`services/countries.dart`, from Google's libphonenumber). Philippine numbers
are 9 and nine more digits; 0917…, 63917… and +63917… are read too. A number is optional and belongs to one account. It is added,
changed or removed under Profile.

**Checks on inputs** are in `checks.dart`, and `CheckedField` shows them when someone leaves a box. The API checks everything again.

**Forgot password?** on the login screen sends a code to the email, and the code sets a new password
(`forgot_password_screen.dart`). It needs the same setup; without it, staff can reset the password under Admin.

**Login activity** under Settings shows people their own logins and wrong passwords, with the phone, time and address. It asks
about a login on a new phone, and warns when someone guesses the password. The API decides both.

Profile photos are cut to a 256 pixel JPEG (about 20 KB) on the phone before they are uploaded.

## The bell

The bell on the home page opens the inbox (`inbox_screen.dart`), with two tabs:

- **Notifications** are about the person's own account, and only the important ones: Premium that was given, redeemed, bought,
  cancelled, about to end or ended, a login on a new phone, password guessing, and a changed password. The API makes them
  (`app/Support/Notices.php`), so a new kind doesn't need a new app.
- **Memos** come from staff, in a colored card with "From Admin" or "From Moderator" above the text.

A red dot on the bell and on a tab shows that something is new, and new items have a bold title. A tab's dot goes away once the
tab was open for 2 seconds, and the bell's dot when nothing is new on either tab. What was seen
is kept on the phone, so a second phone shows it as new again. All of it is loaded when the app opens. These are not push
notifications: a closed app shows nothing.

## Admins and moderators

They can use every feature and get an Admin tab for managing accounts, Premium and vouchers. Activity shows sign-ups,
logins, phones and unusual behaviour, and can block a phone or an address. Only admins see revenue and can add staff. The API checks the role on every request; see `../scandoc-api/README.md` for the first admin.

### Users

Under Admin > Users, members and staff have their own tabs. Both can be sorted by the date people registered or by when
they were last seen, meaning the last login or the last time they opened the app. Nobody else can change the account of
the main admin, which is the admin with `ADMIN_EMAIL` in the API.

### Vouchers

Under Admin > Vouchers, admins and moderators see all vouchers by state (active, partly used, fully used, given to
people, off or expired) and by length. **Export codes** takes every code in the chosen category, also those not scrolled
to yet: copied, or as a table for Excel or Google Sheets. A new voucher is either a **code to share**, or goes to
**chosen people** (up to 100 at once): their Premium starts right away, and time they still had is kept.

### Announcements

Under Admin > Announce, admins and moderators can:

- **Discounts:** lower the monthly or yearly price by a percentage, for chosen days or until turned off, for everyone or only
  for first-time subscribers. The largest one counts. A person's own price is on their page under Admin > Users.
- **Memos:** a message everyone with an account sees once when they open the app, and can read again behind the bell. It says
  if an admin or a moderator wrote it, but not their name.
- **Banners:** promotion pictures on the home page. The X hides one until the app is opened again (also after 30 minutes in the
  background) or someone logs in. They can open a link.
- **App updates:** a version and the link to its APK. Older versions ask to update every time the app is opened (again after
  30 minutes in the background), with a "Later" button.

`NewsStore` loads all of it from `GET /api/news`.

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
  config.dart                  API address, Unity Ads IDs
  theme.dart                   Colours, type and glass style
  terms.dart                   Terms and Privacy Policy, and their version
  checks.dart                  What is wrong with a name, email, password or link
  models.dart                  ScanPage, ScanDocument, ApiUser
  services/
    scanner.dart               Native scanner + PDF import
    page_text.dart             Text recognition and its cache
    image_ops.dart             Straightening, filters, brightness and contrast
    edge_detector.dart         Finds the paper in a photo
    layout.dart                Paper sizes and image placement (shared by preview and PDF)
    pdf_builder.dart           PDF writer and watermark
    office_builder.dart        Word and PowerPoint writer
    exporter.dart              Save / share PDFs, Word, PowerPoint and pictures
    ads.dart                   Rewarded ads
    device.dart                What the phone tells the API about itself
    phone.dart, countries.dart Mobile numbers, and every country's calling code and length
    storage.dart               App storage for page images and the document list
    api.dart                   Client for the ScanDoc API
  state/
    documents_store.dart       Scan, append, cut, remove, rotate, reorder (saved to disk)
    membership_store.dart      Account session, offline cache, premium gating
    news_store.dart            Prices, notifications, memos, promotion pictures and new versions
  screens/                     Documents, document editor, inbox, profile, settings, password, login, upgrade
  screens/admin/               Users, subscriptions, vouchers, activity, announcements and revenue, for staff
  widgets/                     Glass surfaces and tab bar, document actions, paper preview
```

## Before release

- **Set up Unity Ads.** Put your Game IDs in `lib/config.dart` and check that the ad unit names match the dashboard. Debug
  builds always show test ads; release builds show real ones, and offer no ads without a Game ID.
  **For a beta, add `--dart-define=UNITY_TEST_MODE=true`.** Unity's terms forbid real ads for beta testers, and
  [its fraud system can disable the project](https://docs.unity.com/ads/en-us/manual/FAQ).
- **Premium is sold with vouchers.** The voucher sheet shows who to contact (`developerName` and `developerFacebook` in
  `lib/config.dart`); staff create the codes under Admin. The full prices are in the API's `config/membership.php`, with a
  copy in `PlanPrice` (`lib/models.dart`) for phones that were never online. App stores generally
  require their own billing instead.
- **Host the API on HTTPS** and build with `--dart-define=API_URL=https://...`. Add
  `--obfuscate --split-debug-info=build/symbols` to make the app harder to take apart, and keep that folder to read
  error reports.
- **Sign with your own key.** Create one with `keytool`, and put `storeFile`, `storePassword`, `keyAlias` and
  `keyPassword` in `android/key.properties` (Git ignores it). Keep a copy of the key somewhere safe: updates only install
  over an app signed with the same key. Without it, builds are signed with this PC's debug key. Add the new key's SHA-256
  to `app_signatures` in the API, or everyone's app is marked as changed.
- Change the app ID `com.scandoc.scandoc`.

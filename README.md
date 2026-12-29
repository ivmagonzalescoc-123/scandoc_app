# ScanDoc (Flutter)

Document scanner for Android and iOS. Works fully offline; the internet is only used to log in and upgrade.
Accounts and membership live in the Laravel API in `../scandoc-api`.

## Features

To unlock everything for everyone while testing, run with `--dart-define=FREE_FOR_ALL=true` (see `lib/config.dart`).

| | Free | Premium |
|---|:-:|:-:|
| Scanning, one page or many at once | ✓ (50 pages per scan) | ✓ (the limit can be turned off) |
| Automatic edge detection, perspective correction, drag-to-adjust corners while scanning | ✓ | ✓ |
| Import photos, with the paper found automatically | ✓ | ✓ |
| Crop, rotate and delete pages | ✓ | ✓ |
| Every filter | ✓ | ✓ |
| Scan modes | ID card (one side, or front and back together on one page), receipt, QR codes and barcodes (Android) | also book (split at the fold), whiteboard |
| Draw, highlight, type and sign on pages | one document per ad watched | ✓ |
| Compare an edited page with its original | ✓ | ✓ |
| Download pages as pictures to the gallery, or share them; copy recognized text | ✓ | ✓ |
| Select several documents to save, share, print, move, rename, lock, filter, number or delete together | ✓ | ✓ |
| Several documents as PDFs, pictures or one ZIP file | ✓ | ✓ |
| Folders, and a trash that keeps deleted documents for 30 days | ✓ | ✓ |
| Print | ✓ (small ScanDoc watermark) | ✓ (no ScanDoc watermark) |
| 13 paper sizes (A3 to A6, B4, B5, Letter, Legal, ID card…), portrait or landscape | ✓ | ✓ |
| Save and share PDF, with searchable text (OCR) | ✓ (small ScanDoc watermark) | ✓ (no ScanDoc watermark) |
| PDF with a password | ✓ | ✓ |
| Lock a document with a password, also for its PDFs | ✓ | ✓ |
| Your own watermark and page numbers | ✓ | ✓ |
| Translate the text of a document | one document per ad watched | ✓ |
| ID photos, several on one sheet to print | | ✓ |
| Save and share as Word (text to edit, laid out like the scan) or PowerPoint (a picture per slide) | | ✓ |
| Export one PDF without the ScanDoc watermark by watching an ad, no account needed | ✓ | not needed |
| Brightness, contrast and sharpness; one page or all | | ✓ |
| Reorder pages, cut selected pages into a new document | | ✓ |
| Import a PDF as a new document | ✓ | ✓ |
| Scan more pages into a document, right after a scan or later | ✓ | ✓ |
| Join several PDFs into one document | ✓ | ✓ |
| Merge documents of the list into one | ✓ | ✓ |
| Ad while the app opens ([off for now](#ads)) | ✓ | no ads |

- Ads: [`google_mobile_ads`](https://pub.dev/packages/google_mobile_ads) (AdMob), for the ads people choose to watch and the one while the
  app opens. See [Ads](#ads).
- Scanning: [`cunning_document_scanner`](https://pub.dev/packages/cunning_document_scanner), which uses ML Kit on
  Android and VisionKit on iOS. On Android the app must not declare the CAMERA
  permission (see `AndroidManifest.xml`); on iOS the plugin asks for it.
- PDFs: built on the device with [`pdf`](https://pub.dev/packages/pdf), on a background isolate. PDF, Word and PowerPoint files are
  written to the disk page by page, so only one page is in memory. A PDF of 160 pages (203 MB) needed 86 MB of memory this way,
  and 1,053 MB before.
- Passwords: `pdf_password.dart` locks a PDF with AES-256, the strongest kind PDF readers know (PDF 2.0, revision 6). The password is
  never saved, so a forgotten one can't be brought back. `aes.dart` is our own fast version of the cipher; the tests compare it
  with the official examples and with `pointycastle`.
- Own watermark and page numbers: `stamps.dart` decides where they go, for the preview, the PDF and pictures alike. They are added when
  a document is saved or shared, so the pages themselves never change. The fonts are free to use (SIL Open Font License, see
  `assets/fonts/*-OFL.txt`). Word only gets them on pages without text.
- Translating: [`google_mlkit_translation`](https://pub.dev/packages/google_mlkit_translation), on the device. Each language is
  downloaded once (about 30 MB). [Google's rules](https://developers.google.com/ml-kit/language/translation/translation-terms) ask for
  its badge, the words "Translate with Google" and a disclaimer, so leave them in. A description in an app store must also say
  that Google Translate is used.
- ID photos: [`google_mlkit_selfie_segmentation`](https://pub.dev/packages/google_mlkit_selfie_segmentation) finds the person, on the device,
  to give the photo a plain background. The phone's own camera app takes the picture, so no camera permission is needed.
- Saving: on Android, `MainActivity.kt` copies the finished file to the chosen folder. `file_picker` would need the whole file
  in memory, and can end the app with a long PDF. Several PDFs at once go to Downloads > ScanDoc without asking: Android would need a
  window for each file, and doesn't let an app have the Downloads folder as a whole. That needs no permission since Android 10; older
  phones ask once.
- Word and PowerPoint: `office_builder.dart` and `word_writer.dart` write the files themselves, offline. Word gets the page as it was
  laid out (see "From a scan to Word"); PowerPoint a picture per slide. Google Docs and Slides open both.
- Joining PDFs: `add_pages_screen.dart` shows small previews to choose pages and where they go; only the chosen pages
  are rendered in full.
- Imported PDFs: each page is rendered to an image at 150 dpi (via `printing`), so it can be previewed, rotated and
  reordered like a scan. Their text is recognized again on export.
- Text recognition: [`google_mlkit_text_recognition`](https://pub.dev/packages/google_mlkit_text_recognition), on the
  device, Latin script only. It runs on the first export of each page and is cached next to the page image. The text
  is placed invisibly over the scan (`assets/fonts/Roboto-Regular.ttf`, Apache 2.0).
- Smoothness: animations follow the screen's own refresh rate. On Android, `MainActivity.kt` asks for the fastest one up to
  120 Hz, because many phones keep apps at 60 Hz otherwise. A phone in battery saver can still stay at 60.
- Speed: the list of documents is read in the background when the app opens. A save only writes the documents that changed
  (`Storage.saveDocuments`), so documents and their lists must never be changed in place. Pictures are opened by the phone itself
  (`openImage` in `storage.dart`), not with Dart, no larger than needed, and never over 16 megapixels: Flutter squeezes a picture that is
  too large for the phone's graphics. The loops in `image_ops.dart` avoid `clamp`, `round` and `min`, which are slow for millions of pixels.
- There is one **Scan** button, in the tab bar. The scanner lets people add pages or stop after one, so nobody has to choose before.
  **Scan more**, on the page that opens after a scan, puts further scans at the end of the same document. It is free, like
  everything under Add pages.
- A scan returns at most 50 pages (`maxBatchPages` in `scanner.dart`). This is an app setting, not a scanner limit.
  Premium can turn it off under Settings, after a warning that takes 10 seconds. It is on again after logging out and while there is
  no Premium. A document can have any number of pages.

## Page editing

**Edit** opens the page in full (`page_editor_screen.dart`). Swipe for the next one; "Apply to all" also puts a signature on every
page. Pinching out or the grid button shows all pages: tap one to open it, hold one to select several and filter, rotate, move, cut
or delete them together.

Edits (`PageEdits`: filter, corners, brightness, contrast, sharpness, marks) are always applied to the untouched original in `pages/`,
and the result is saved in `edited/`, so any change can be undone. After opening the picture, all of it is plain Dart on an isolate:
`image_ops.dart` straightens pages and applies filters, `edge_detector.dart` finds the paper.

Drawings, text and signatures are `Mark`s, kept as lines and text and drawn last by `marks.dart`, which the screen uses
too. They belong to a place on the cropped page, so cropping again removes them. A page that is only drawn on keeps its size.
Saved signatures are in `signatures.json` on the phone only.

One finger moves a text or signature, two resize it and turn it to any angle (`markup_screen.dart`). The first 5 degrees don't count, so
that it stays straight when someone only pinches, and within 3 degrees of upright or sideways it becomes exactly that, with a small
vibration. One Undo takes back everything from the first finger down to the last one up.

**Signing** (`signature_screen.dart`) works upright and sideways, with the Turn button. Tablets since Android 16 ignore an app that asks
to turn, so the screen then turns itself. `ink.dart` gives the lines their shape: it takes the shaking out, makes them thin where the
finger was fast and wide where it was slow (or follows the pressure of a stylus), and lets them end in a point. What is saved are the
points and how heavy the pen was, so size, opacity and line type can still be changed until the signature is used, and its color also
on the page.

**Compare** shows an edited page with its original (`page_compare.dart`): with a divider to slide, side by side, or with the differences
in color (`page_changes.dart`). The tools stay in use, and every change shows at once.

QR codes are read by Google's code scanner through a small channel in `MainActivity.kt`. It needs no camera permission.

## Several documents at once

Holding a document in the list, or tapping Select, starts selecting (`document_selection.dart`). A bar with the number, "Select all" and
a button to close stays above the list, and the tab bar makes room for Save, Share, Merge, Move, More and Delete. More has Print, Rename,
Lock, Watermark and page numbers, and Filter. The three dots of a document open its menu, as before.

- Files are made one after the other. When someone taps Stop, or a document can't be saved, those that are left stay selected.
- The password of every locked document is asked for first. Without one of them, nothing happens. Deleting needs no password.
- Merging (`merge_screen.dart`) makes a new document. "Select all" puts the oldest first, because pages are usually scanned in order; it can
  be changed by dragging. The new document gets the paper size, watermark and page numbers of the first one, and the password of the first
  one that is locked. It uses the same page files, so it takes no space. A file is deleted when no document needs it anymore.
- A ZIP file has the PDFs as they are, because PDFs don't get smaller. Those of locked documents keep their password in it.
- Printing makes one PDF of all pages, each on its own paper, and gives it to Android's print window (`printFile` in `MainActivity.kt`).
  It has no password, because the print window can't open those, and no text to search, which saves the slow part.
- Renaming numbers them in the order they were selected. Locking leaves those alone that have a password already.
- A filter is chosen from pictures of the first page (`filter_picker.dart`, which the page editor uses too). Moving, renaming, filters,
  watermarks and deleting can be undone from the message at the bottom (`showUndo`).

## From a scan to Word

A Word file has the text to edit, and looks like the scan. No AI and no internet is needed: the phone measures the page. `exporter.dart`
gives `readScan` (`scan_reader.dart`) the recognized words with their places, and the picture with 2200 dots on its longest side, on an
isolate. The result is a `ScanLayout`, which `word_writer.dart` writes.

1. **Ink** (`page_ink.dart`): the page is made upright, straight and even in light. It finds how dark every spot is compared with the paper,
   the lines that were drawn, and the color of the paper. A shadow is not a color, because it changes slowly.
2. **Words** (`scan_words.dart`): what the letters look like. The font is the one of four (Times New Roman, Arial, Calibri, Courier New,
   `font_widths.dart`) whose letters are as wide as those on the page. Their width gives the size, their strokes tell bold and italic.
3. **Parts** (`scan_reader.dart`, `scan_paragraphs.dart`): lines that touch are a table, other lines are for writing on or under words. Text
   beside other text becomes columns. The rest becomes paragraphs, with their sides, tabs, lists and room, which end their lines at the
   same words.
4. **Pictures**: what is left is a logo, stamp, signature, photo or colored bar. Each is cut out as its own picture, behind the text, with
   the letters over it filled up. Something faint is a watermark, and goes in Word's header, so it stays in its place while typing.

- It can't tell more than the page shows: handwriting stays a picture, a watermark made of words too, and other fonts get the nearest of the
  four. When a page can't be read this way, its text goes in as plain paragraphs, and a page without text as a picture.
- Text that was read by version 0.6 or older has no places of words, so it is read again for the first Word file.
- Measured in Word, so change them with care: extra distance between lines goes below them, less is taken from above. Word squeezes the
  spaces of justified text by up to a quarter to fit one more word. The height of a table row is without the line above it.
- It was made with 11 drawn pages that were printed, tilted, blurred, shaded or made black and white, and compared in Word: every word was
  there, on the right page, and mostly within 1 point (a third of a millimeter) of its place.

## Folders and the trash

Both are kept in the document itself (`folder` and `deletedAt` in `models.dart`), outside of the lock, so they work without its password.

- A folder is a name, and exists for as long as a document is in it. "All" shows every document. New scans go in the folder that is open.
- "Move or copy to a folder" asks which of the two. A copy is a document of its own with the same page files, so it takes hardly any space.
  The copy of a locked document has the same password.
- Deleting puts documents in the trash (`trash_screen.dart`, also under Settings). `DocumentsStore.documents` leaves those out, and
  `byId` still finds them. After 30 days they are deleted when ScanDoc starts.

## Documents with a password

"Lock with a password", in the menu of a document, keeps it encrypted on the phone. The list then shows a lock instead of its first page,
and asks for the password.

- The password makes a key (`password_key.dart`, PBKDF2 with 300,000 rounds, so guessing takes long). It opens the document's own key,
  which opens the page files, their recognized text and everything else about the pages (`document_lock.dart`, AES-256, with a check
  that finds any change). Only the name, dates, number of pages and names of the files can be read without it.
- **Nobody can get a forgotten password back.** The app says so before it locks a document.
- While a document is open, readable copies of its pages are on the phone, so every tool works as usual. `DocumentsStore.use` counts who
  uses a document, and deletes the copies when nobody does. If ScanDoc was stopped before that, it does so when it starts again.
  Switching to another app doesn't lock it.
- A page file never changes, so an encrypted one beside it is never out of date. New pages are encrypted before the list that names them is
  saved, and a file is only deleted when its other copy exists.
- PDFs from a locked document get its password by themselves. Word files, PowerPoint files and pictures can't have one, and the app says so
  first. Pages cut from it make a document with the same password.

## Damaged document list

`documents.json` is saved one write at a time, and the previous version is kept as `documents.json.bak`. If the list
can't be read at launch, it is set aside as `documents.damaged-*.json` and the backup is used, or the list is rebuilt
from the page images. The user is told when this happens.

## The home page and the opening

- **The clip** on the home page (`home_clip.dart`) is an animated WebP with a see-through background: a sheet of paper is scanned, gets
  more pages, and becomes the icon. It is a 3D scene (`design/home-clip/scene.html`, with three.js) without people or a phone.
  The words in it are written by the app, so they are sharp and can be changed. It plays three times, only while it is in view and
  nobody scrolls, and is decoded in the background. On phones that are too slow for it, and for people who turned animations off, it is a
  picture. After changing the scene, draw it with `node design/home-clip/render.mjs path/to/chrome some/empty/folder` (about 2 minutes, 130 MB)
  and convert it with `python design/convert_clip.py some/empty/folder assets/home` (needs NumPy and Pillow). The times of the words in
  `home_clip.dart` are the times in the scene.
- **The opening** (`opening_screen.dart`) is the page of the icon, with the scan line running down it while ScanDoc loads. Before
  Flutter can draw, Android shows the same page. So it is drawn in three places, which have to stay the same: `opening_screen.dart`, and
  `splash_page.xml` (up to Android 11) and `splash_icon.xml` (from Android 12) in `android/app/src/main/res/drawable`.
- **The introduction** (`introduction_screen.dart`) comes between the opening and the home page, once, for people without documents or
  an account on this phone. Its picture (`introduction_picture.dart`) is drawn by the app: the page of the icon is scanned, signed and
  locked while someone goes through the three pages. It is also under Settings. The animation after signing up is another one
  (`welcome_screen.dart`).
- **The name** (`wordmark.dart`) follows the brand guide: Poppins Bold, with other colors on a dark background.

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

### Free Premium

Under Admin > Free Premium, admins turn on Premium for everyone or a group: new accounts, old ones, those registered in a year or between two
dates, or those who used ScanDoc in the last 7 days, 30 days or year. It ends on a day, or when it is turned off. The page shows how many
accounts it is for before it starts. People see it under Profile and Premium; those without an account are told to make one. The API works
out who has it, see `../scandoc-api/README.md`.

### Ads

Under Admin > Ads, admins turn each kind of ad on and off. The switches are in the API's table `ad_switches`, and phones get them with the
news. Premium and staff never see an ad. The code is in `lib/services/ads.dart`.

| Ad | On | Off |
|---|---|---|
| Opening ad (off at first) | a full ad with "Continue to app" above it, while ScanDoc loads | the app opens without an ad |
| Remove the ScanDoc watermark | one ad for one PDF | only with Premium |
| Draw and sign | one ad for each document | only with Premium |
| Translate | one ad for each document | only with Premium |

- **The opening ad** is an "App open" ad in AdMob, the others are "Rewarded" ads. Google draws "Continue to app" itself, and
  [wants the ad over the loading screen](https://support.google.com/admob/answer/9341964?hl=en), not over an app that is already in use. So
  ScanDoc waits at most 4 seconds for it, and opens without one after that, and also without internet. It isn't shown before the
  introduction, or before someone has agreed to the terms. The phone uses the switch it heard of last, so a change starts the time after.
- **The watermark comes back after one export** (`countExport` in `document_actions.dart`): one PDF that was saved or shared, or one time
  that the print window opened. Cancelling doesn't use it up. Copies, cut pages and merged documents start with a watermark.

### Announcements

Under Admin > Announce, admins and moderators can:

- **Discounts:** lower the monthly or yearly price by a percentage, for chosen days or until turned off, for everyone or only
  for first-time subscribers. The largest one counts. A person's own price is on their page under Admin > Users.
- **Memos:** a message everyone with an account sees once when they open the app, and can read again behind the bell. It says
  if an admin or a moderator wrote it, but not their name.
- **Banners:** promotion pictures on the home page, all of 1200 by 500 dots, so they never push the list down. Whoever adds one chooses which
  part of the picture is shown (`banner_crop_screen.dart`). Several change by themselves every five seconds, in a loop. Older ones of another
  shape show their middle. The X hides one until the app is opened again (also after 30 minutes in the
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
  config.dart                  API address, AdMob's ad IDs, and test or real ads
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
    pdf_builder.dart           PDF writer and ScanDoc's watermark
    pdf_password.dart, aes.dart  PDFs with a password
    document_lock.dart, password_key.dart  Documents with a password
    stamps.dart, stamp_painter.dart  Someone's own watermark and page numbers
    marks.dart, ink.dart       Drawings and text on a page, and the lines of a signature
    page_changes.dart          What is different between a page and its original
    translator.dart            Translating, and the languages to download
    id_photo.dart              Background and sheet of ID photos
    office_builder.dart        PowerPoint writer, and what it shares with Word
    word_writer.dart           Word writer
    scan_reader.dart           How a scanned page was laid out: tables, columns, pictures
    scan_words.dart, scan_paragraphs.dart  Its words and their looks, and its paragraphs
    page_ink.dart              What is drawn on a page, without its shadows
    scan_layout.dart, font_widths.dart  The layout itself, and the letter widths of four fonts
    exporter.dart              Save / share PDFs, Word, PowerPoint, pictures and ZIP files, and print
    ads.dart                   Ads that people choose to watch, and the one while the app opens
    device.dart                What the phone tells the API about itself
    phone.dart, countries.dart Mobile numbers, and every country's calling code and length
    storage.dart               App storage for page images and the document list
    api.dart                   Client for the ScanDoc API
  state/
    documents_store.dart       Scan, append, cut, merge, remove, rotate, reorder (saved to disk), lock and open, folders, trash
    membership_store.dart      Account session, offline cache, premium gating
    news_store.dart            Prices, notifications, memos, promotion pictures, new versions, and which ads are on
  screens/                     Introduction, documents, document editor, inbox, profile, settings, password, login, upgrade
  screens/admin/               Users, subscriptions, vouchers, activity, announcements, ads and revenue, for staff
  widgets/                     Glass surfaces and tab bar, actions for one and for several documents, paper preview
design/                        What the clip on the home page is made from; not part of the app
```

## Before release

- **Set up AdMob.** Every build shows Google's test ads, unless it is a release build with `--dart-define=REAL_ADS=true`. Don't use that before
  the launch: tapping your own real ads can get the account blocked.
  1. [Sign up](https://support.google.com/admob/answer/7356219?hl=en) at [admob.google.com](https://admob.google.com). The country can't be
     changed later. The account shows no real ads until the payment details are filled in and checked.
  2. [Add the app](https://support.google.com/admob/answer/9989980?hl=en): Apps > Add app > Android, and **No** while it isn't in a store.
  3. Make two ad units for it: a **Rewarded** one (amount 1, item "document") and an **App open** one. How often one person sees the second
     can be limited under Advanced settings > Frequency capping.
  4. Put the app's ID (with `~`) in `android/gradle.properties` (`adMobAppId`), and for iOS in `ios/Runner/Info.plist`. Put the IDs of the two ad
     units (with `/`) in `lib/config.dart`. Without one, builds with real ads don't have that ad.
  5. Once ScanDoc is in a store that AdMob supports, link it there. Those are Google Play, the App Store, Amazon Appstore, OPPO App Market,
     Samsung Galaxy Store, VIVO App Store and Xiaomi GetApps. Google [then checks the app](https://support.google.com/admob/answer/10564477?hl=en),
     usually in 2 to 3 days. Until then it gives few ads.
  6. For Google Play and the App Store, AdMob also wants an [`app-ads.txt`](https://support.google.com/admob/answer/9363762?hl=en) on the
     developer's website.
  7. Google wants a consent form for people in Europe. ScanDoc doesn't have that yet.
  8. Build with `REAL_ADS=true`, and turn on the opening ad under Admin > Ads.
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

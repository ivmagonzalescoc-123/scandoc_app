# ScanDoc: status and plan

Notes for the next session, and for Ivan. Last updated: December 26, 2026. Keep the status and the plan current when
something is finished. How things work is in [README.md](README.md) and in `../scandoc-api/README.md`; it isn't repeated here.

## Where things are

- **App:** this folder (Flutter), GitHub `scandoc_app`. **API:** `../scandoc-api` (Laravel 13), GitHub `scandoc`.
- The API is live at `https://scandoc-api-x4a4.onrender.com` (Render, database on TiDB Cloud). Every push to its `main`
  goes live and runs the migrations.
- ScanDoc is a **beta, shared as an Android APK only**. It is not in any app store.
- Newest APK: `build/app/outputs/flutter-apk/ScanDoc-beta.apk`, version 0.5.1+9, built on December 26, 2026, with test ads,
  signed with the debug key of Ivan's PC. The API it
  needs is live; version 0.5 needed no change there.

## Decided

- **Keep Unity's test ads during the beta** (December 24, 2026). Unity's terms forbid real ads for beta testers, and clicks
  in an app that isn't live can get the project disabled: https://docs.unity.com/ads/en-us/manual/FAQ. Don't load real
  ads while testing.
- **Premium is sold with vouchers.** People contact Ivan on Facebook, and staff make the code. Since December 25,
  2026: ₱129 a month, and a year is ₱1,548 (12 months), or ₱1,238 (20% off) for first-time subscribers. Someone who only had
  a free week still counts as first-time.
- **A voucher can go straight to chosen people**, without a code (Ivan's wish, December 25, 2026). It starts right away.
- The tab bar is navy with a notch, and the open tab's icon in a circle (Ivan's design). No line above the icon.
- **Moderators can use every announcement tool** (Ivan's wish): discounts, memos, banners and app updates.
- A closed banner comes back when the app is opened again or someone logs in (Ivan's wish, December 25, 2026).
- Drawing and signing are Premium, or one ad per document.
- **A PDF password, page numbers and someone's own watermark are free. ID photos are Premium. Translating is Premium, or one ad per
  document** (Ivan's wish, December 26, 2026; "ads for one" was read as one document, like signing).
- **A signature must look like real ink**: sharp, thin and wide, ending in a point, never an even line with round ends. Turning the screen
  sideways is a choice, with a button (Ivan's wish, December 26, 2026).
- **A document can be locked with a password, and its PDFs get the same one** (Ivan's wish, December 26, 2026). It is free, because Ivan
  didn't say. Nobody can get a forgotten password back. It locks again when someone leaves the document or ScanDoc starts again, not
  when they only switch to another app.
- **The home page has a clip, and opening the app an animation** (Ivan's wish, December 26, 2026). The clip must not look like a video,
  the icon itself is the loading, and neither may make the app less smooth. The name at the top has the two colors of Ivan's brand
  guide, without a background. The guide also has fonts and colors for the rest of the app, which Ivan didn't ask for.
- Edited pages can be compared with their original, live (Ivan's wish, December 26, 2026). It is free, because Ivan didn't say.
- Sign-up codes are sent from a Gmail account through the Gmail API. It is not "Continue with Google".
- A forgotten password is reset with a code by email too (Ivan's wish, December 25, 2026). This also works for staff, so the
  email of every admin must be a real mailbox that only they can open.
- Word and PowerPoint export is Premium and made on the phone (December 25, 2026). No online converter, because files stay
  on the phone. Excel is left out until the app can recognize tables.
- A mobile number is optional, because people log in with their email, and belongs to one account (Ivan's wish, December 25,
  2026). It has the flag and calling code in front, from where the phone is, else +63, and can be changed under Profile.
  Accounts from before this rule may share a number and keep it. Every box takes only what belongs in it.
- Phones are blocked by a device ID, because Android hides MAC addresses. People without an account are not tracked.
- Moderators can see activity and block too. Revenue is for admins only.
- **Nobody can change the main admin's account** (Ivan's wish, December 25, 2026): the admin with `ADMIN_EMAIL` in Render, so
  that must be Ivan's account.
- Admin screens must be easy for first-time moderators: plain words, few choices, members and staff apart.
- **Editing is one page at a time, in full** (Ivan's wish, December 24, 2026): Edit never starts with selecting pages.
  Selecting is for the view of all pages, by holding one.
- No cloud sharing of PDFs. Files stay on the phone.
- **One scan stops at 50 pages. Premium can turn that off** under Settings (Ivan's wish, December 25, 2026), after a warning with
  a countdown of 10 seconds. Ivan needs it for a capstone of more than 160 pages.
- Profile only shows who someone is and their Premium. Password, login activity, terms, the page limit and logging out are
  under Settings.
- People see their own logins and password guessing, but not what the anti-cheat finds.
- **Notifications are only for important things about someone's own account** (Ivan's wish, December 25, 2026): Premium, vouchers
  and security. They share the bell with memos, in their own tab. The red dot is on the bell and the tabs, never beside a
  message. A memo says if it is from an admin or a moderator.

## Plan

### 1. Try it on a real phone (Ivan)

The automated tests pass, but none of this has been tried on a phone yet:

- [ ] Sign up with a new email: the code arrives, then the welcome animation. If no code is asked for,
      `GOOGLE_REFRESH_TOKEN` is missing in Render. For other errors, look at Render's logs.
- [ ] Sign-up shows the Philippine flag and +63, and takes 10 digits starting with 9. Tap the flag to see the list of countries.
      Also sign up without a number, and add one later under Profile. A second account can't use the same number
- [ ] Log out and use "Forgot password?": the code arrives, the new password works, and a second phone is logged out
- [ ] Admin > Activity shows the sign-up with the time, IP address and phone, and doesn't mark the app as changed
- [ ] Block and unblock a second phone
- [ ] Existing accounts are asked to agree to the terms
- [ ] ID card: one side, then front and back on one page. The colors should look like the real card (the scanner's own
      enhancement is off for cards, because Ivan found it ugly)
- [ ] Import a PDF and tap Sign at the top: choose a page, place the signature, save the PDF
- [ ] Sign upright, then with Turn, also on a tablet: the lines follow the finger without delay and look like ink. Try all four line types,
      size, opacity, Undo and Clear. The app is upright again afterwards. With a stylus, pressing harder makes a wider line
- [ ] Edit a page and tap Compare: slide, side by side and Changes. Choose another filter while it is open
- [ ] Save a PDF with a password, and open it on the phone and on a PC. It asks for the password, and refuses a wrong one
- [ ] Watermark and page numbers: try some looks, save the PDF, and compare it with the preview
- [ ] Translate a page: the first time downloads the language on Wi-Fi. Then turn the internet off and translate again
- [ ] ID photo: take one with the camera and choose one from the gallery. Look at the edges of the hair, and print a sheet to measure it.
      If ScanDoc starts again after taking the photo, note the phone: it had too little memory for the camera and ScanDoc together
- [ ] Edit a document of several pages: the first page opens in full, swiping is smooth, pinching out shows all pages, a tap
      opens one, holding selects several to delete together. Try "Apply to all" with a filter and with a signature
- [ ] Settings: turn off the page limit (the button works after 10 seconds), scan the capstone, and save it as a PDF. Watch if the
      phone gets slow. The first time takes some minutes, because the text of every page is read; it shows which page. If the app
      closes while scanning, note the page and the phone
- [ ] Save a PDF to Downloads and to Google Drive, and cancel once. This is new code (`saveFile` in `MainActivity.kt`)
- [ ] Settings > Login activity: log in on a second phone, then look at the first one. It asks "Was this you?"
- [ ] Save a scan as Word and as PowerPoint, and open both on the phone and in Google Docs
- [ ] The bell: redeem a voucher and give Premium to another account. Both see it under Notifications with a red dot the next time
      they open the app, and the dot goes away after looking. A memo shows "From Admin" or "From Moderator" above it
- [ ] Admin > Announce: a discount for some days, a memo, a banner (close it with X, and it's back after
      restarting the app), and a version higher than the phone's
- [ ] Admin > Users: the Members and Staff tabs, sorting by last seen, and "Main admin" beside Ivan's own account. If it is
      beside another account, set `ADMIN_EMAIL` in Render
- [ ] Admin > Vouchers: the categories, export codes as a table and open it in Google Sheets, and give Premium to two
      people. They see it the next time they open the app
- [ ] The circle in the tab bar slides smoothly, and nothing is hidden behind the phone's own buttons
- [ ] On a 90 or 120 Hz phone, scrolling is smoother than before. Developer options > "Show refresh rate" shows the number
- [ ] Open the app on a phone with Android 11 or older, and on one with 12 or newer: the page of the icon stays in its place when the
      animation takes over, without a flash
- [ ] The clip on the home page blends with its card, and scrolling stays smooth while it plays. On a slow phone it becomes a picture
- [ ] Lock a document with a password. Try a wrong one, open it, sign a page and leave: everything is there the next time. Stop ScanDoc
      while it is open: after starting again it asks for the password
- [ ] Save a PDF of a locked document and open it on a PC: it asks for the same password
- [ ] Join chosen pages of two PDFs, QR mode, Magic color
- [ ] Watch a test ad to remove the watermark, and to sign

### 2. Own signing key, before many people install it (not decided yet: ask Ivan)

The debug key exists only on Ivan's PC. Without it, installed apps can't be updated. A new key also changes every device
ID, so phone blocks stop working, and testers must uninstall once, which deletes their scans.

1. Decide the app ID (`com.scandoc.scandoc`) at the same time, because changing it also means installing again.
2. Create the key and `android/key.properties` (see "Before release" in the README). Keep a copy outside this PC.
3. Add its SHA-256 to `app_signatures` in `../scandoc-api/config/membership.php` and put the API live. Otherwise
   everyone's app is marked as changed.
4. Ask testers to save their PDFs, then send them the new APK.

### 3. Before the real launch

- [ ] Ask Unity support whether an APK shared outside the stores can count as launched
- [ ] Add Ivan's own phones in the Unity dashboard (Testing > Add Test Device)
- [ ] Build with real ads: leave out `UNITY_TEST_MODE=true`
- [ ] Have the terms (`lib/terms.dart`) checked against the Data Privacy Act of 2012. They are a draft,
      and say that Google sends the sign-up code, but not yet the code for a forgotten password. They also say that only staff see
      failed logins, but since version 0.4 the owner of the account sees them too, with the phone and address, and they ask for a
      mobile number, which is optional since 0.4.1. The app also asks for news when it opens without an account. Since 0.5 it also translates
      and makes ID photos: both happen on the phone, but Google's servers are asked for the languages
- [ ] Add "Delete my account" to the app and the API

### Later, if wanted

- **Real push notifications**, which also show while the app is closed. Needs a free Firebase project from Ivan:
  `google-services.json` in the app, and a service account key in Render. Notifications and memos now only show when the app is
  opened.
- Suggested for Settings on December 25, 2026, not decided yet: a backup file people save themselves (best before the new signing
  key, which deletes scans), PDF size (small, normal, best), an app lock, and logging out other phones.
- Online payments. `POST /api/subscription` gives Premium without payment on a local server only, and answers 503 online.
- From the comparison with other scanner apps (December 26, 2026), not decided yet: search, sorting and folders for documents (suggested
  first).
- An app store's description must say that Google Translate is used (Google's rule).

## Build the beta APK

Raise `version` in `pubspec.yaml` first. It takes 3 to 12 minutes.

```
flutter build apk --release --obfuscate --split-debug-info=build/symbols --target-platform android-arm,android-arm64 --dart-define=API_URL=https://scandoc-api-x4a4.onrender.com/api --dart-define=UNITY_TEST_MODE=true
```

Then copy `app-release.apk` to `ScanDoc-beta.apk` in the same folder. If the API changed too, put the API live first.

The APK only gets the libraries for the devices in `--target-platform`, and they are packed (both in `android/app/build.gradle.kts`).
Without that, version 0.5 is 150 MB instead of 56. A build needs about 3 GB of free space on C:.

## Good to know when working here

- Never put passwords, the Google client secret, the refresh token or `key.properties` in Git or in a chat. They belong in
  Render > Environment or on the PC.
- Ivan always commits and pushes himself. Don't do it; tell him when the API and the app are ready, and which goes first.
- **Don't use the Android emulator** (Ivan, December 26, 2026): the PC is too slow for it, and it crashes. Run the automated tests, build,
  and say what Ivan should try on a phone.
- The PC has 8 GB of memory: don't run the tests, `dart analyze` and a build at the same time. Two `flutter test` runs at
  once break the build folder.
- Stopping `flutter build` leaves Gradle running: it keeps building and uses about 3 GB. Stop its `java` process too.
- The API needs PHP 8.3 (`C:\laragon\bin\php\php-8.3.30-Win32-vs16-x64\php.exe`). The `php` in the PATH is 8.2 and fails.
- Don't declare the CAMERA permission: the scanner stops working (see `AndroidManifest.xml`).
- When the terms change, change the version in `lib/terms.dart` and in the API's `config/membership.php`.

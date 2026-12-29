# ScanDoc: status and plan

Notes for the next session, and for Ivan. Last updated: December 29, 2026. Keep the status and the plan current when
something is finished. How things work is in [README.md](README.md) and in `../scandoc-api/README.md`; it isn't repeated here.

## Where things are

- **App:** this folder (Flutter), GitHub `scandoc_app`. **API:** `../scandoc-api` (Laravel 13), GitHub `scandoc`.
- The API is live at `https://scandoc-api-x4a4.onrender.com` (Render, database on TiDB Cloud). Every push to its `main`
  goes live and runs the migrations.
- ScanDoc is a **beta, shared as an Android APK only**. It is not in any app store.
- Newest APK: `build/app/outputs/flutter-apk/ScanDoc-beta.apk`, version 0.11.0+20, 86 MB, built on December 29, 2026, with test ads, signed with
  the debug key of Ivan's PC. All 322 automated tests passed. Not opened on a phone yet. **Not committed**: nothing after 0.8.0 is in Git.
- New in 0.11.0:
  - **The error with digital suits is fixed.** In 0.10.0 they said "Could not find the person", with "Cannot modify an unmodifiable list" (Ivan, on the phone).
    What the phone sends is read-only in Flutter, and `asShares` in `matte.dart` wrote into it. The tests now give it read-only lists too. The steps
    after that one have never run on a real phone, so look at suits first.
  - The tab "ID photos": every photo stays there and can be changed later. The background can be "None".
  - The screens for ID photos were made simpler. The tests write text in a wider font than the app, so check large text without `SCANDOC_SHOTS` too.
- New in 0.10.0, because Ivan tried 0.9.0 and wasn't happy with these:
  - Word: photos of curved paper are made flat before they are read, so that printed text and lines aren't left in the background picture.
  - ID photos: a much better background remover (MODNet), the own shoulders really go away under a suit, clothes that fit the neck and shoulders by
    themselves and are dragged and pinched on the photo, a polo and a blue shirt, "Cut out by hand", and more of the shoulders on the photo.
  - The tab bar is a floating island.
  - The clip on the home page loops. Up to 0.9.0 a busy phone made it stop halfway and go back to its start for good.
  - **`runModel` in `MainActivity.kt` is new Android code, which no test covers**: the background remover first runs for real on Ivan's phone.
    The tests use a pretend camera, pretend faces and pretend answers of the models.
- New in 0.9.0: the + between the imports, "Try it now" for the opening ad, 6 seconds instead of 4 for that ad to load, "Log out" under Profile, Word
  files that keep handwriting as a picture and lines in their color, the new ID photos, and "Attach an image" in documents.
- The APK grew from 59 MB (0.8.1) to 71 (camera and faces) and 86 (ONNX Runtime 1.22.0 and its two models). The limit is 100 MB.
- **0.8.0 closed as soon as it was opened** on Ivan's phone: R8 had removed a constructor that AdMob's WorkManager needs. 0.8.1 fixed that
  (`proguard-rules.pro` and `gradle.properties`), and opens on the phone.
- The API with the switches for ads and the terms of December 29, 2026 is live since that day. People who are logged in to an older APK can't go on
  until they install 0.8.1 or newer.
- **Promo video** (December 27, 2026): `C:\Users\Admin\Videos\ScanDoc\ScanDoc-promo.mp4`, 44 seconds, portrait, with an English voice. Its
  `source` folder has the scripts and pictures it is made from. It says "Free beta for Android" and "Link in the caption".

## Decided

- **The main objective is a user-centric and interactive design** (Ivan, December 26, 2026). So: show what something will do before it is
  done (a preview, not a list of names), let people undo it, answer every tap at once, and use plain words with few choices. **It must not
  make the app slower** (same day): measure what works on many documents or whole pictures.
- **All ads are Google AdMob's; Unity is gone** (Ivan, December 29, 2026): one account, and only AdMob has the opening ad.
- **Only test ads during the beta.** That is how every build is, unless it gets `REAL_ADS=true`. Tapping your own real ads can get the AdMob
  account blocked. Don't load real ads while testing.
- **Premium is sold with vouchers.** People contact Ivan on Facebook, and staff make the code. Since December 25,
  2026: ₱129 a month, and a year is ₱1,548 (12 months), or ₱1,238 (20% off) for first-time subscribers. Someone who only had
  a free week still counts as first-time.
- **A voucher can go straight to chosen people**, without a code (Ivan's wish, December 25, 2026). It starts right away.
- **The tab bar floats like a Dynamic Island, with a simple circle behind the open tab's icon that slides to the next one** (Ivan's wish,
  December 29, 2026). It replaces the V from earlier that day. The names stay below the icons.
- **There is one scan button: a + in a colored circle, between Import photos and Import PDF** (Ivan's wish, December 29, 2026), not in the tab
  bar and without a scanner icon. It replaces Single scan and Batch scan: the
  scanner lets people add pages or stop after one.
- **More pages can be scanned right where someone is after a scan**, without going back to the home page (Ivan's wish, December 29, 2026):
  "Scan more" on the open page opens the scanner at once, and then shows the first new page. "Add pages" is at the top of the document,
  beside the number of pages. **Both are free** (same day), also joining PDFs.
- **Moderators can use every announcement tool** (Ivan's wish): discounts, memos, banners and app updates.
- A closed banner comes back when the app is opened again or someone logs in (Ivan's wish, December 25, 2026).
- Drawing and signing are Premium, or one ad per document.
- **Every filter and merging are free. Word and PowerPoint stay Premium** (Ivan's wish, December 29, 2026). Changing the light (brightness,
  contrast, sharpness) is still Premium, because Ivan only named the filters.
- **ID photos can get formal clothes, a white background, and a name tag with a signature** (Ivan's wish, December 29, 2026). They stay Premium.
  **A digital suit is a choice**: with "My own clothes", which is what it starts with, only the background changes. The clothes are drawn by code.
  The app says that some offices refuse changed photos: the Personal Data Sheet (CS Form 212) asks for an "unfiltered digital picture" of 4.5 by 3.5
  cm. The Civil Service's rules for its exam couldn't be read, because its website was closed for maintenance.
- **Clothes are moved with the fingers on the photo itself**, not with buttons, and people can **cut out by hand** like in photo editors: erase,
  bring back, smooth, with a size, soft edge and opacity (Ivan, same day). If suits still don't look right, Ivan may have them removed.
- **ID photos have a live camera inside ScanDoc, with the camera permission** (Ivan, December 29, 2026): it guides people and takes the photo by
  itself. Android asks the first time it opens. Nothing else in ScanDoc asks for the camera, except the scanner on phones without Google's.
- **ID photos have their own tab, right after Documents** (Ivan, same day): people see the photos they took and made, as they are now and as they
  were taken, and can change them later. Every photo stays there by itself, and none are deleted automatically. Without Premium, someone can still
  look at finished photos, save and delete them, but Edit is locked (Ivan agreed, same day).
- **An ID photo can have no background at all** (Ivan, same day), beside white and the colors.
- **Screens follow Apple's way of designing, and must not look made by AI** (Ivan, same day). For the ID photos that means: the photos come first, one
  main button on a page, no text that explains a button, no cards around everything, and one sliding switch (`Segments`) instead of outlined
  buttons. The rest of the app still has the older switches; Ivan hasn't said yet if those should change too.
- **An ID photo can be saved as JPG, PNG or PDF** (same day), and **"Attach an image" puts an ID photo, a scanned ID card or a picture from the
  gallery on a page**. Attaching images, and everything about ID photos with its face camera, is Premium only, without an ad (Ivan, same day).
- **An ad takes the ScanDoc watermark off one PDF only**; after that it is back (same day). A PDF counts when it was saved or shared, or when
  the print window opened.
- **Every kind of ad has its own switch** under Admin > Ads (same day): the opening ad, the watermark, drawing and signing, translating.
  When one of the last three is off, Premium is the only way. Only admins, because it is about money.
- **An ad while the app opens, like CamScanner's, with "Continue to app"** (same day). It is built in, and **off until ScanDoc is in an app
  store** and has real ads; Ivan turns it on. Google only allows it over the loading screen.
- **A PDF password, page numbers and someone's own watermark are free. ID photos are Premium. Translating is Premium, or one ad per
  document** (Ivan's wish, December 26, 2026).
- **A signature must look like real ink**: sharp, thin and wide, ending in a point, never an even line with round ends. Turning the screen
  sideways is a choice, with a button (Ivan's wish, December 26, 2026). On the page it can be turned to any angle with two fingers.
- **A document can be locked with a password, and its PDFs get the same one** (Ivan's wish, December 26, 2026). It is free. Nobody can get
  a forgotten password back. It locks again when someone leaves the document or ScanDoc starts again, not when they only switch to
  another app.
- **The home page has a clip, and opening the app an animation** (Ivan's wish, December 26, 2026). The clip must not look like a video,
  the icon itself is the loading, and neither may make the app less smooth. **No people in the clip**, because that looked made by AI
  (December 29, 2026): it is a 3D scene of paper now, made with code, and only shows what ScanDoc has. It loops for as long as it is in view,
  and never stops halfway (Ivan, same day).
- **First-timers see three pages before the home page** (Ivan's wish, December 26, 2026): Next, Next, Get started. People who already have
  documents or an account on the phone don't get them, but can open them under Settings > Introduction. A list of features as an
  advertisement belongs in the chat, not in the app.
- The name at the top has the two colors of Ivan's brand guide, without a background. The guide also has fonts and colors for the rest
  of the app. They aren't used, and it isn't clear yet if Ivan wants that.
- Edited pages can be compared with their original, live (Ivan's wish, December 26, 2026). It is free.
- **Holding a document in the list selects it; only the three dots open its menu** (Ivan's wish, December 26, 2026). Several can be saved,
  shared, merged or deleted together, all for free. Several PDFs go to Downloads > ScanDoc without a window for each.
- **Several documents can also be printed, put in one ZIP file, renamed with numbers, locked with one password, and get the same
  filter, watermark and page numbers. There are folders, and a trash that keeps deleted documents for 30 days** (Ivan's wish, December
  26, 2026). All of it is free, except Word and PowerPoint.
- ScanDoc shows no prompts for files, because Android's own window gives it only the files someone chooses (December 26, 2026). The same was
  decided for the camera then, but since December 29, 2026 the ID photos ask for it. Scanning still doesn't: Google's scanner has its own.
- **Google's scanner stays, with its notice** (Ivan, December 29, 2026). The notice can't be removed: the screen belongs to Google Play services.
  A camera screen of our own would ask for the camera, and lose the automatic capture and cleaning.
- Sign-up codes are sent from a Gmail account through the Gmail API. It is not "Continue with Google".
- A forgotten password is reset with a code by email too (Ivan's wish, December 25, 2026). This also works for staff, so the
  email of every admin must be a real mailbox that only they can open.
- Word and PowerPoint export is Premium and made on the phone (December 25, 2026). No online converter, because files stay
  on the phone. Excel is left out for now; since 0.7 the app does recognize tables.
- **A Word file must look like the scan** (Ivan's main concern, December 27, 2026): the same text, format, layout, pictures, colors, background
  and watermark. **Printed text can be edited; handwriting, watermarks, pictures, lines and shapes keep their look** (December 29, 2026). It is
  measured on the phone, without AI ("From a scan to Word" in the README), and the APK must stay below 100 MB. AI would only be better for handwriting, very
  bad scans and unusual pages. It costs money for each page and sends the page to another company, so it could be an extra later.
- **Not decided: an online converter for Word** (asked Ivan on December 29, 2026). Adobe PDF Services reads scans and gives 500 files a month for
  free, but the page goes to Adobe. It would be a choice for each file, with new terms, and keys only in Render.
- **Word and PowerPoint are at the bottom of a document, beside Save PDF and Share**, with their own icons, not behind the three dots. The
  buttons on the home page say "Import photos" and "Import PDF". "Move to folder" can also copy (Ivan's wish, December 27, 2026).
- **Admins can turn on free Premium**, for some time or until it is turned off, for everyone or a group (Ivan's wish, December 27, 2026).
  Only admins, because it is about money; Ivan hasn't said yet if moderators may too. It needs an account.
- **Every banner is 1200 by 500 dots**, cut to size when it is added, and several change by themselves in a loop (Ivan's wish, December 27,
  2026).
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
- No cloud sharing of PDFs, and no "Copy link" for now (Ivan, December 26, 2026). Files stay on the phone.
- **One scan stops at 50 pages. Premium can turn that off** under Settings (Ivan's wish, December 25, 2026), after a warning with
  a countdown of 10 seconds. Ivan needs it for a capstone of more than 160 pages.
- Profile only shows who someone is, their Premium, and at the bottom "Log out" (Ivan's wish, December 29, 2026; it was under Settings).
  Password, login activity, terms and the page limit are under Settings.
- People see their own logins and password guessing, but not what the anti-cheat finds.
- **Notifications are only for important things about someone's own account** (Ivan's wish, December 25, 2026): Premium, vouchers
  and security. They share the bell with memos, in their own tab. The red dot is on the bell and the tabs, never beside a
  message. A memo says if it is from an admin or a moderator.

## Plan

### 1. Try it on a real phone (Ivan)

The automated tests pass. Ivan started trying version 0.5.1 on a phone on December 26, 2026, and found that a signature couldn't be turned
with two fingers (done in 0.5.2). The rest hasn't been reported as tried yet:

- [ ] Sign up with a new email: the code arrives, then the welcome animation. If no code is asked for,
      `GOOGLE_REFRESH_TOKEN` is missing in Render. For other errors, look at Render's logs.
- [ ] Sign-up shows the Philippine flag and +63, and takes 10 digits starting with 9. Tap the flag to see the list of countries.
      Also sign up without a number, and add one later under Profile. A second account can't use the same number
- [ ] Log out (at the bottom of Profile) and use "Forgot password?": the code arrives, the new password works, and a second phone is logged out
- [ ] Admin > Activity shows the sign-up with the time, IP address and phone, and doesn't mark the app as changed
- [ ] Block and unblock a second phone
- [ ] Existing accounts are asked to agree to the terms
- [ ] ID card: one side, then front and back on one page. The colors should look like the real card (the scanner's own
      enhancement is off for cards, because Ivan found it ugly)
- [ ] Import a PDF and tap Sign at the top: choose a page, place the signature, save the PDF
- [ ] Sign upright, then with Turn, also on a tablet: the lines follow the finger without delay and look like ink. Try all four line types,
      size, opacity, Undo and Clear. The app is upright again afterwards. With a stylus, pressing harder makes a wider line
- [ ] Turn a signature on the page with two fingers: it follows at once, stays straight when you only pinch, and gives a small vibration
      when it is straight again. Save it, and look at the PDF
- [ ] Edit a page and tap a filter, crop it, change the light, sign it: each takes about a second, also for a large photo, and the colors
      are as before. Since 0.6 the phone itself opens every picture (`openImage`), which is new. Also import photos that were taken with
      the phone upright and sideways: they stand the right way up
- [ ] Edit a page and tap Compare: slide, side by side and Changes. Choose another filter while it is open
- [ ] Save a PDF with a password, and open it on the phone and on a PC. It asks for the password, and refuses a wrong one
- [ ] Watermark and page numbers: try some looks, save the PDF, and compare it with the preview
- [ ] Translate a page: the first time downloads the language on Wi-Fi. Then turn the internet off and translate again
- [ ] **ID photo, the live camera** (new): Android asks for the camera once. The picture isn't stretched or turned, the words follow what you do
      (too far, too dark, looking to a side, closed eyes), and the green line fills before it takes the photo by itself. Is that too fast or too
      slow? Also try the button, the other camera, and switching to another app and back
- [ ] ID photo: refuse the camera two times, then allow it with "Open the settings". Scanning a document still works while it is refused
- [ ] ID photo: is the check after the photo right, also for a photo from the gallery? Is the light judged well for different people?
- [ ] ID photo: look at the edges of the hair and the shoulders on white, in front of a plain and a busy wall. Then try all clothes, with short and
      long hair and with a T-shirt and a collar: does the neck look real, and do they fit by themselves? Drag and pinch them on the photo, move
      "Shoulders", and tap "Fit it for me". Print a sheet to measure it
- [ ] ID photo > Cut out by hand: erase, bring back and smooth, also zoomed in with two fingers. The line follows the finger without delay. Undo,
      Redo, Start again and Done. Try it with a suit on too
- [ ] ID photo: with "My own clothes" only the background changes. Fill in a name tag and sign it, and make an empty one
- [ ] ID photo: save it as JPG, PNG and PDF, to the gallery and as a file, and share it. Upload the JPG to a form on the internet. Print the PDF at
      100%: the photo has its real size
- [ ] Attach an image to a form, from the document and with "Image" while editing: an ID photo, both sides of a scanned ID card, a picture from the
      gallery, and a logo with a see-through background. Drag, resize and turn it, save, and look at the PDF
- [ ] **The tab "ID photos"** (new): take a photo and go back without saving. It is there, also after closing ScanDoc. Open it, look at "Original",
      tap Edit: clothes, background, name tag and place are as you left them, without waiting for "Finding the person". Change something, go
      back, and the list shows the new one. How long does going back take? Delete one and tap Undo
- [ ] ID photo > Background > None: squares behind you. Save it as PNG and open it in another app, and attach it to a page: the page is seen
      behind you. As JPG it is white
- [ ] ID photo on a slow phone: how long does "Finding the person" take, and does ScanDoc close? It needs about 150 MB more for a moment.
      If ScanDoc starts again after taking the photo, note the phone: it had too little memory for the camera and ScanDoc together
- [ ] Edit a document of several pages: the first page opens in full, swiping is smooth, pinching out shows all pages, a tap
      opens one, holding selects several to delete together. Try "Apply to all" with a filter and with a signature
- [ ] Settings: turn off the page limit (the button works after 10 seconds), scan the capstone, and save it as a PDF. Watch if the
      phone gets slow. The first time takes some minutes, because the text of every page is read; it shows which page. If the app
      closes while scanning, note the page and the phone
- [ ] Save a PDF to Downloads and to Google Drive, and cancel once. This is new code (`saveFile` in `MainActivity.kt`)
- [ ] Settings > Login activity: log in on a second phone, then look at the first one. It asks "Was this you?"
- [ ] Save a scan as Word and as PowerPoint, with the buttons at the bottom, and open both on the phone and in Google Docs
- [ ] **Word files of real papers, the most important thing in 0.7.** It was only tried with drawn pages that were made to look scanned, never
      with a real photo or on a phone. Try a letter with a logo, a form with lines and a table, a certificate with a border and a seal, a page with
      two columns, a page with a watermark, and one with handwriting. Put the Word file beside the paper. If something is wrong, keep that scan
      and say what differs. Also note how long a page takes, and try a document of 20 pages or more
- [ ] Admin > Free Premium: turn it on for everyone for a week. A free account has Premium the next time it opens the app, and its own Premium is
      unchanged after turning it off. Try a group too, and look at it without an account
- [ ] Admin > Announce > Banners: add a tall picture and choose the part that is shown. With two or more they change by themselves, and you can
      swipe. The list below stays in its place
- [ ] **Word files of the same papers that went wrong in 0.9.0**: printed text and lines must be real text and lines now, also when the paper wasn't
      flat. If one still goes wrong, keep that scan
- [ ] **Handwriting in Word files** (new after 0.8.1): try 5 to 10 real papers with print and handwriting, for example a filled-in form, a signed
      letter and a page of notes. What was written by hand must look the same and not be typed, and all printed text must be editable. Note which
      words went wrong, on which paper, and the font. The limits in `handwriting.dart` were only measured on drawn pages
- [ ] Copy a document to a folder, also a locked one: changing or deleting the copy leaves the first one as it was
- [ ] The bell: redeem a voucher and give Premium to another account. Both see it under Notifications with a red dot the next time
      they open the app, and the dot goes away after looking. A memo shows "From Admin" or "From Moderator" above it
- [ ] Admin > Announce: a discount for some days, a memo, a banner (close it with X, and it's back after
      restarting the app), and a version higher than the phone's
- [ ] Admin > Users: the Members and Staff tabs, sorting by last seen, and "Main admin" beside Ivan's own account. If it is
      beside another account, set `ADMIN_EMAIL` in Render
- [ ] Admin > Vouchers: the categories, export codes as a table and open it in Google Sheets, and give Premium to two
      people. They see it the next time they open the app
- [ ] The + on the home page: stop after one page, and add more pages another time. It is grey while the scanner opens, and works again after
      cancelling
- [ ] The tab bar: the circle slides smoothly to each tab, also in dark mode, and the end of a list can be scrolled above it. While documents are
      selected, the tools are in the same place
- [ ] After a scan, tap "Scan more" on the page: the scanner opens at once, and the first new page is shown. Cancel it once too. Also try it on
      page 1 of a document with 3 pages or more: the title says the number of the new page
- [ ] Nothing in the tab bar is hidden behind the phone's own buttons
- [ ] On a 90 or 120 Hz phone, scrolling is smoother than before. Developer options > "Show refresh rate" shows the number
- [ ] Open the app on a phone with Android 11 or older, and on one with 12 or newer: the page of the icon stays in its place when the
      animation takes over, without a flash
- [ ] Settings > Introduction: the three pages move smoothly, also when swiping. On a phone that never had ScanDoc they come before the
      home page, and only the first time
- [ ] The clip on the home page plays to its end and starts again, for as long as you look at it, also right after opening ScanDoc. It blends with
      its card, and scrolling stays smooth while it plays. On a slow phone it is a picture
- [ ] Hold a document in the list: it is selected, and the three dots still open the menu. Try Select all, Unselect all, X and the phone's
      back button. The list doesn't jump when it starts
- [ ] Select several and save them as PDF: they are in Downloads > ScanDoc, and "Show" opens that folder. This is new code
      (`download` in `MainActivity.kt`), so also try it on Android 9 or older if possible. Tap Stop while it is busy: the others stay selected
- [ ] Share several as PDF, as pictures and as one ZIP file, for example to Messenger and Gmail. Merge some, with a locked one among them
- [ ] Select several > More > Print: Android's print window shows all pages. "Save as PDF" is enough to try it without a printer. This is
      new code (`printFile` in `MainActivity.kt`)
- [ ] Select several > More: Rename, Lock with a password, Watermark and page numbers, Filter. Undo each of them, except the password. The
      small pictures of the filters are there within a second. Save some as Word
- [ ] Move documents to a new folder, open it above the list, scan something while it is open, then rename and remove the folder
- [ ] Delete some, tap Undo. Delete them again and put them back from the trash, beside "Recent documents" or under Settings
- [ ] Lock a document with a password. Try a wrong one, open it, sign a page and leave: everything is there the next time. Stop ScanDoc
      while it is open: after starting again it asks for the password
- [ ] Save a PDF of a locked document and open it on a PC: it asks for the same password
- [ ] Join chosen pages of two PDFs, QR mode, Magic color
- [ ] Without Premium: every filter works, and several documents can be merged. Word and PowerPoint still ask for Premium
- [ ] Without Premium: "Attach an image" and "ID photo" ask for Premium, also in a document where you watched an ad to sign
- [ ] Watch a test ad to remove the watermark: the next PDF has none, and the one after that has it again. Cancel saving once in between:
      that doesn't use it up. Also watch one to sign
- [ ] Admin > Ads: turn "Remove the ScanDoc watermark" off. Without Premium, only "Get Premium" is left after opening the app again
- [ ] Admin > Ads > Try it now: Google's test ad shows, with "Continue to app"
- [ ] Admin > Ads: turn the opening ad on, log out, close ScanDoc in the recent apps, and open it again: the ad is there. Staff never get it.
      Try it without internet too: the app opens without waiting long. **Turn it off again afterwards**

### 2. Own signing key, before many people install it (not decided yet: ask Ivan)

The debug key exists only on Ivan's PC. Without it, installed apps can't be updated. A new key also changes every device
ID, so phone blocks stop working, and testers must uninstall once, which deletes their scans.

1. Decide the app ID (`com.scandoc.scandoc`) at the same time, because changing it also means installing again.
2. Create the key and `android/key.properties` (see "Before release" in the README). Keep a copy outside this PC.
3. Add its SHA-256 to `app_signatures` in `../scandoc-api/config/membership.php` and put the API live. Otherwise
   everyone's app is marked as changed.
4. Ask testers to save their PDFs, then send them the new APK.

### 3. Before the real launch

- [x] Ivan made the AdMob account, with ScanDoc as an app that isn't in a store, and both ad units. The three IDs are in the app
      (December 29, 2026)
- [ ] Ivan: fill in the payment details in AdMob, which must be verified before it gives real ads. **AdMob asks to verify the identity by February
      12, 2027**, else ads stop: online with Persona (about 10 minutes), or with an ID and a PIN by mail (2 to 4 weeks). It names passports, driver's
      licenses and national ID cards. Later it also mails a PIN to check the address, when there are enough earnings
- [ ] Ivan: add your own phones in AdMob (Settings > Test devices)
- [ ] Put ScanDoc in a store that AdMob supports, and link it. First decide the app ID and the signing key (step 2). Looked up on December 29,
      2026: Google Play costs $25 once, and a new personal account needs 12 testers for 14 days in a row. Samsung Galaxy Store and OPPO are free to
      sign up; for Xiaomi GetApps and vivo no fee was found. None of these four say clearly if one person in the Philippines without a company is
      accepted, and Samsung wants "commercial seller status" even for free apps. Amazon only has Fire devices now, without Google's scanner
- [ ] **Google will also check developers of APKs shared outside stores**, everywhere in 2027 (no month yet; the Philippines wasn't among the first
      countries). Then the app ID and the signing key must be registered with Google: free for few devices (Google says 20 on one page, 50 on
      another), or $25 without that limit. https://developer.android.com/developer-verification/guides/faq
- [ ] Build with real ads: add `--dart-define=REAL_ADS=true`
- [ ] Have the terms (`lib/terms.dart`) checked against the Data Privacy Act of 2012. They are a draft,
      and say that Google sends the sign-up code, but not yet the code for a forgotten password. They also say that only staff see
      failed logins, but since version 0.4 the owner of the account sees them too, with the phone and address, and they ask for a
      mobile number, which is optional since 0.4.1. The app also asks for news when it opens without an account. Since 0.5 it also translates
      and makes ID photos: both happen on the phone, but Google's servers are asked for the languages. Since
      December 29, 2026 they name AdMob, also for the opening ad
- [ ] Then turn on Admin > Ads > Opening ad
- [ ] Add "Delete my account" to the app and the API

### Later, if wanted

- **Real push notifications**, which also show while the app is closed. Needs a free Firebase project from Ivan:
  `google-services.json` in the app, and a service account key in Render. Notifications and memos now only show when the app is
  opened.
- **Google Drive with people's own account, and "Copy link"** (Ivan asked on December 26, 2026, not decided). It would be free for Ivan:
  the files use the person's own space, and the Drive API costs nothing on its Standard Tier. Nobody would have to log in to ScanDoc
  with Google: the app asks for access when someone first taps it (`AuthorizationClient`, scope `drive.file`, so only the files ScanDoc
  made). The files go from the phone straight to Google, so the API only gets the new version of the terms. It needs a Google Cloud
  project, best its own (the one for the codes uses a sensitive Gmail scope), tied to the app ID and the signing key (so best after the
  new key), and "In production" (in testing it's 100 people at most, who log in again every 7 days). To show ScanDoc's name and logo on
  its screen, Google wants a website with a privacy policy on Ivan's own domain. Until then people can choose Drive when they save a PDF,
  or under Share.
- Suggested for Settings on December 25, 2026, not decided yet: a backup file people save themselves (best before the new signing
  key, which deletes scans), PDF size (small, normal, best), an app lock, and logging out other phones.
- Online payments. `POST /api/subscription` gives Premium without payment on a local server only, and answers 503 online.
- From the comparison with other scanner apps (December 26, 2026), not decided yet: search and sorting for documents (suggested first).
- An app store's description must say that Google Translate is used (Google's rule).

## Build the beta APK

Raise `version` in `pubspec.yaml` first. It takes 3 to 16 minutes, the longest when the PC is low on memory. The line "Failed connecting
to the daemon" in its output is then normal: it goes on without that helper.

```
flutter build apk --release --obfuscate --split-debug-info=build/symbols --target-platform android-arm,android-arm64 --dart-define=API_URL=https://scandoc-api-x4a4.onrender.com/api
```

Then run `python tool/check_release.py`: it finds code that R8 removed but a library needs, which the tests can't see. Look at what the app
asks for with `aapt2 dump permissions` too, because a package can add a permission by itself: the camera package added recording sound and reading
files, and `AndroidManifest.xml` takes both out. Copy `app-release.apk` to `ScanDoc-beta.apk` in the same folder. **Ivan opens the APK on a phone before anything is pushed or sent.** If the API changed too, it goes live
next, and then the APK goes out. Only the version
before it is kept beside it, now `ScanDoc-beta-0.10.0.apk`: Ivan had the older ones deleted on December 26, 2026.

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
- CAMERA is declared for ID photos only. While someone refuses it, Android also blocks the phone's own camera app for ScanDoc, which the scanner
  needs on phones without Google's: `startActivityForResult` in `MainActivity.kt` asks for it first. Keep that when the scanner package changes.
- When the terms change, change the version in `lib/terms.dart` and in the API's `config/membership.php`.

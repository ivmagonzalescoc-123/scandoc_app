import 'dart:io';

import 'package:flutter/foundation.dart';

/// Address of the ScanDoc Laravel API (the `scandoc-api` project).
///
/// The default is this PC as seen through `adb reverse`, which `tool/run.ps1`
/// sets up, so it keeps working when the PC's Wi-Fi IP changes.
///
/// Override per build without editing code:
///   flutter run --dart-define=API_URL=http://192.168.1.10:8000/api
/// Release builds must be given an https:// address.
const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://127.0.0.1:8000/api');

/// While true, every feature is unlocked for everyone, with or without an
/// account, and nothing about Premium or ads is shown. For testing:
///   flutter run --dart-define=FREE_FOR_ALL=true
const freeForAll = bool.fromEnvironment('FREE_FOR_ALL');

/// Who to contact to buy a voucher, while the app takes no payments itself.
const developerName = 'Ivan Louiz Gonzales';
const developerFacebook = 'https://www.facebook.com/gonzalesivanlouiz';

/// Test ads earn nothing. Watching your own real ads can get the AdMob account
/// blocked, so only a release build made with this shows real ones:
///   flutter build apk --release --dart-define=REAL_ADS=true
const testAds = !kReleaseMode || !bool.fromEnvironment('REAL_ADS');

/// Google AdMob. Paste the IDs of the two ad units from apps.admob.com (Apps,
/// ScanDoc, Ad units) between the quotes; they have a "/" in them. They are not
/// secret. Without one, builds with real ads don't have that ad.
/// The ID of the app itself, with a "~", goes in `android/gradle.properties` and
/// `ios/Runner/Info.plist`.
const _androidRewardedAd = 'ca-app-pub-7799659050406442/5352175547';
const _androidOpeningAd = 'ca-app-pub-7799659050406442/7567275343';
const _iosRewardedAd = '';
const _iosOpeningAd = '';

// Google's own test ads, the same for every app.
const _androidRewardedTestAd = 'ca-app-pub-3940256099942544/5224354917';
const _androidOpeningTestAd = 'ca-app-pub-3940256099942544/9257395921';
const _iosRewardedTestAd = 'ca-app-pub-3940256099942544/1712485313';
const _iosOpeningTestAd = 'ca-app-pub-3940256099942544/5575463023';

/// The "Rewarded" ad that someone on the Free plan chooses to watch instead of
/// getting Premium.
final rewardedAdUnit = Platform.isIOS
    ? (testAds ? _iosRewardedTestAd : _iosRewardedAd)
    : (testAds ? _androidRewardedTestAd : _androidRewardedAd);

/// The "App open" ad while ScanDoc loads, with "Continue to app" above it.
final openingAdUnit = Platform.isIOS
    ? (testAds ? _iosOpeningTestAd : _iosOpeningAd)
    : (testAds ? _androidOpeningTestAd : _androidOpeningAd);

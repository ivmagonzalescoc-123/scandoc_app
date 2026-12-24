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

/// Unity Ads. Copy the two Game IDs from the Unity dashboard (cloud.unity.com,
/// your project, Monetization). They are not secret. Without one, release
/// builds don't offer ads.
const _androidGameId = String.fromEnvironment('UNITY_ANDROID_GAME_ID', defaultValue: '800554675');
const _iosGameId = String.fromEnvironment('UNITY_IOS_GAME_ID', defaultValue: '');
final unityGameId = Platform.isIOS ? _iosGameId : _androidGameId;

/// The rewarded ad unit (placement) on the same dashboard page. Watching it
/// removes the watermark from one document.
final unityRewardedAd = Platform.isIOS ? 'Rewarded_iOS' : 'Rewarded_Android';

/// Test ads earn nothing. Watching your own real ads can get the account
/// blocked, so only release builds show real ones.
const unityTestMode = bool.fromEnvironment('UNITY_TEST_MODE', defaultValue: !kReleaseMode);

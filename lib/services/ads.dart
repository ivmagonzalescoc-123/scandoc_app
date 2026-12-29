import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../config.dart';

/// No ad could be shown.
class AdUnavailableException implements Exception {
  AdUnavailableException([
    this.message = 'No ad is available right now. Check your internet connection and try again in a moment.',
  ]);

  final String message;

  @override
  String toString() => message;
}

/// Ads that people choose to watch. Nothing is loaded until someone asks for one.
abstract final class RewardedAds {
  static bool get offered => rewardedAdUnit.isNotEmpty;

  @visibleForTesting
  static Future<bool> Function() player = _play;

  /// Shows one ad and returns whether it was watched to the end.
  static Future<bool> watch() => player();

  static Future<bool> _play() async {
    final ad = await _load<RewardedAd>(
      (done, fail) => RewardedAd.load(
        adUnitId: rewardedAdUnit,
        request: const AdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(onAdLoaded: done, onAdFailedToLoad: fail),
      ),
      patience: const Duration(seconds: 40),
    );
    var earned = false;
    await _show<RewardedAd>(
      ad,
      listen: (callback) => ad.fullScreenContentCallback = callback,
      start: () => ad.show(onUserEarnedReward: (_, _) => earned = true),
    );
    return earned;
  }
}

/// The ad over the loading screen, with "Continue to app" above it. Google only
/// allows it there, before people can use the app.
abstract final class OpeningAd {
  @visibleForTesting
  static Future<void> Function() player = _play;

  /// Shows one ad, and waits until it is closed. Without internet, or with any
  /// other problem, there is none.
  static Future<void> show() async {
    try {
      await player();
    } catch (error) {
      debugPrint('No opening ad: $error');
    }
  }

  /// Shows one to an admin, who never gets it otherwise. Throws if there is none.
  static Future<void> preview() => player();

  static Future<void> _play() async {
    if (openingAdUnit.isEmpty) return;
    final ad = await _load<AppOpenAd>(
      (done, fail) => AppOpenAd.load(
        adUnitId: openingAdUnit,
        request: const AdRequest(),
        adLoadCallback: AppOpenAdLoadCallback(onAdLoaded: done, onAdFailedToLoad: fail),
      ),
      // ScanDoc doesn't wait longer than this to open.
      patience: const Duration(seconds: 6),
    );
    await _show<AppOpenAd>(ad, listen: (callback) => ad.fullScreenContentCallback = callback, start: ad.show);
  }
}

/// Gets an ad from Google. Throws [AdUnavailableException] if there is none, or
/// if it takes too long.
Future<T> _load<T extends Ad>(
  Future<void> Function(void Function(T ad) done, void Function(LoadAdError error) fail) request, {
  required Duration patience,
}) {
  Future<T> load() async {
    final loaded = Completer<T>();
    loaded.future.ignore(); // Only the returned copy below reports a problem.
    await MobileAds.instance.initialize();
    await request(loaded.complete, (error) {
      debugPrint('Ad not loaded: $error');
      loaded.completeError(AdUnavailableException());
    });
    return loaded.future;
  }

  final loading = load();
  return loading.timeout(patience, onTimeout: () {
    loading.then((ad) => ad.dispose()).ignore();
    throw AdUnavailableException();
  });
}

/// Shows an ad and waits until it is closed.
Future<void> _show<T extends Ad>(
  T ad, {
  required void Function(FullScreenContentCallback<T> callback) listen,
  required Future<void> Function() start,
}) async {
  // Nobody is looking: they went to another app while it was loading.
  final state = WidgetsBinding.instance.lifecycleState;
  if (state != null && state != AppLifecycleState.resumed) {
    ad.dispose().ignore();
    throw AdUnavailableException();
  }

  var shown = false;
  final closed = Completer<void>();
  void close() {
    if (!closed.isCompleted) closed.complete();
  }

  void fail(Object why) {
    debugPrint('Ad not shown: $why');
    if (!closed.isCompleted) closed.completeError(AdUnavailableException());
  }

  listen(FullScreenContentCallback<T>(
    onAdShowedFullScreenContent: (_) => shown = true,
    onAdDismissedFullScreenContent: (_) => close(),
    onAdFailedToShowFullScreenContent: (_, error) => fail(error),
  ));
  // ScanDoc must go on, also if the ad never says that it is over: swiping it
  // away in Recent apps closes it without telling anyone.
  final lifecycle = AppLifecycleListener(onResume: () {
    if (shown) Future.delayed(const Duration(seconds: 3), close);
  });
  final guard = Timer(const Duration(seconds: 10), () {
    if (!shown) fail('it never started');
  });
  try {
    await Future.wait([start(), closed.future], eagerError: true);
  } finally {
    guard.cancel();
    lifecycle.dispose();
    ad.dispose().ignore();
  }
}

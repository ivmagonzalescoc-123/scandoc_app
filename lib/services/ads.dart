import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:unity_ads_plugin/unity_ads_plugin.dart';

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

/// Rewarded Unity ads. Nothing is loaded until someone asks to watch one.
/// Unity asks for privacy consent itself in countries that require it.
abstract final class RewardedAds {
  /// Whether to offer ads. Test builds without a Game ID still do, and say
  /// what is missing.
  static bool get offered => unityGameId.isNotEmpty || !kReleaseMode;

  @visibleForTesting
  static Future<bool> Function() player = _play;

  /// Shows one ad and returns whether it was watched to the end.
  static Future<bool> watch() => player();

  static Future<bool> _play() async {
    if (unityGameId.isEmpty) {
      throw AdUnavailableException('This build has no Unity Game ID. Add yours in lib/config.dart.');
    }
    if (!await UnityAds.isInitialized()) {
      await _wait((done, fail) => UnityAds.init(
            gameId: unityGameId,
            testMode: unityTestMode,
            onComplete: done,
            onFailed: (error, message) => fail('$error $message'),
          ));
    }
    // An ad that arrives after the wait is kept by Unity for the next try.
    await _wait((done, fail) => UnityAds.load(
          placementId: unityRewardedAd,
          onComplete: (_) => done(),
          onFailed: (_, error, message) => fail('$error $message'),
        ));

    final closed = Completer<bool>();
    void close(bool earned) {
      if (!closed.isCompleted) closed.complete(earned);
    }

    // Swiping the ad away in Recent apps closes it without telling anyone.
    final lifecycle = AppLifecycleListener(
      onResume: () => Future.delayed(const Duration(seconds: 4), () => close(false)),
    );
    try {
      await UnityAds.showVideoAd(
        placementId: unityRewardedAd,
        onComplete: (_) => close(true),
        onSkipped: (_) => close(false),
        onFailed: (_, error, message) {
          debugPrint('Unity ad not shown: $error $message');
          if (!closed.isCompleted) closed.completeError(AdUnavailableException());
        },
      );
      return await closed.future;
    } finally {
      lifecycle.dispose();
    }
  }

  static Future<void> _wait(Future<void> Function(VoidCallback done, void Function(String why) fail) start) async {
    final result = Completer<void>();
    unawaited(result.future.catchError((_) {})); // Only the awaited copy below reports it.
    await start(
      () {
        if (!result.isCompleted) result.complete();
      },
      (why) {
        debugPrint('Unity ad not loaded: $why');
        if (!result.isCompleted) result.completeError(AdUnavailableException());
      },
    );
    await result.future.timeout(const Duration(seconds: 40), onTimeout: () => throw AdUnavailableException());
  }
}

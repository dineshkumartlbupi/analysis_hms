/// Firebase project settings for Analysis HMS.
///
/// These mirror the `FIREBASE_CONFIG` block served by
/// https://analysishms.com/login, so the app registers against the SAME
/// Firebase project (`myapplication-e8438`). A token minted here can be
/// pushed to by exactly the same server code that pushes to web tokens.
///
/// ANDROID / iOS NOTE
/// ------------------
/// `apiKey` and `appId` below are the *web* credentials. A mobile app cannot
/// register for FCM with a web appId — Firebase mints a separate app id per
/// platform. Add the Android app (package `com.analysishms.analysis_hms`)
/// and/or the iOS app (bundle `com.analysishms.analysisHms`) in the Firebase
/// console, then either:
///
///   A. drop `google-services.json` into `android/app/` and
///      `GoogleService-Info.plist` into `ios/Runner/` — those take priority
///      and nothing here needs editing; or
///   B. paste the platform values into [androidOptions] / [iosOptions] below.
///
/// Until one of those is done the app still opens the site normally, it just
/// cannot produce a device token (see `PushService.configured`).
library;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

class FirebaseConfig {
  FirebaseConfig._();

  /// Shared across every platform of the project.
  static const String projectId = 'myapplication-e8438';
  static const String messagingSenderId = '159979336649';
  static const String storageBucket = 'myapplication-e8438.firebasestorage.app';

  /// Only used by the website's JS; kept here for reference.
  static const String webApiKey = 'AIzaSyDojVgZU5UTBjVgtNH_Ugh2IKCFkvSO3Yc';
  static const String webAppId = '1:159979336649:web:2c940acbe6e10f68372e18';

  /// Fill these in only if you are NOT shipping `google-services.json`.
  /// Android app id looks like `1:159979336649:android:xxxxxxxxxxxx`.
  static const String androidApiKey = '';
  static const String androidAppId = '';

  /// iOS app id looks like `1:159979336649:ios:xxxxxxxxxxxx`.
  static const String iosApiKey = '';
  static const String iosAppId = '';
  static const String iosBundleId = 'com.analysishms.analysisHms';

  /// True when enough is known to initialise Firebase from Dart alone.
  static bool get hasInlineOptions {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return androidApiKey.isNotEmpty && androidAppId.isNotEmpty;
      case TargetPlatform.iOS:
        return iosApiKey.isNotEmpty && iosAppId.isNotEmpty;
      default:
        return false;
    }
  }

  /// `null` means "let the native google-services.json / plist decide".
  static FirebaseOptions? get options {
    if (!hasInlineOptions) return null;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return const FirebaseOptions(
          apiKey: androidApiKey,
          appId: androidAppId,
          messagingSenderId: messagingSenderId,
          projectId: projectId,
          storageBucket: storageBucket,
        );
      case TargetPlatform.iOS:
        return const FirebaseOptions(
          apiKey: iosApiKey,
          appId: iosAppId,
          messagingSenderId: messagingSenderId,
          projectId: projectId,
          storageBucket: storageBucket,
          iosBundleId: iosBundleId,
        );
      default:
        return null;
    }
  }
}

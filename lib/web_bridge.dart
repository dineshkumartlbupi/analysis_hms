/// JavaScript injected into analysishms.com so that its Firebase-Web-Push
/// device check succeeds inside the app.
///
/// WHY THIS EXISTS
/// ---------------
/// The login page verifies a device like this:
///
///   1. `'Notification' in window && 'serviceWorker' in navigator`
///   2. `Notification.requestPermission()`
///   3. `navigator.serviceWorker.register('/firebase-messaging-sw.js')`
///   4. `firebase.messaging().getToken({ vapidKey, serviceWorkerRegistration })`
///   5. puts the result in `#fcm_token` and submits it with the login form
///
/// Android System WebView (and iOS WKWebView) implement **none** of the Web
/// Notifications API and **none** of the Push API, so step 1 fails outright and
/// `#fcm_token` is always empty. For the gated properties
/// (`103, 109, 120, 144, 163, 167`) the server then answers
/// "Device verify nahi hui..." — advice the user cannot act on, because a
/// WebView has no notification setting to turn on.
///
/// So the app obtains a **native** FCM token instead (same Firebase project, so
/// the server pushes to it with the same code) and hands it to the page:
///
///   * `window.Notification` is shimmed, reporting the real native permission
///     state and routing `requestPermission()` to the OS dialog.
///   * `localStorage['hms_fcm_token_v1']` is pre-seeded, which makes the page's
///     own `cachedToken()` short-circuit before it ever touches
///     `serviceWorker` / `getToken` — the calls that cannot work here.
///   * `#fcm_token` and `#device_name` are filled directly, and kept filled.
library;

import 'dart:convert';

class WebBridge {
  WebBridge._();

  /// Keys the website uses; must stay in sync with its login script.
  static const String tokenCacheKey = 'hms_fcm_token_v1';
  static const String tokenInputId = 'fcm_token';
  static const String deviceInputId = 'device_name';

  /// Name of the handler the shim calls to trigger the native OS prompt.
  static const String permissionHandler = 'hmsRequestNotificationPermission';

  /// Name of the handler the page can call to read the current native state.
  static const String stateHandler = 'hmsNativeState';

  static String _json(Object? value) => jsonEncode(value);

  /// Runs at **document start**, before any of the site's own scripts.
  ///
  /// [permission] is one of `granted`, `denied`, `default` and mirrors the
  /// real OS permission. [token] is the native FCM token, or null.
  static String documentStart({
    required String permission,
    required String? token,
    required String deviceName,
    required String platform,
  }) {
    return '''
(function () {
  'use strict';

  var state = {
    permission: ${_json(permission)},
    token: ${_json(token)},
    deviceName: ${_json(deviceName)},
    platform: ${_json(platform)},
    isNativeApp: true
  };

  // Exposed so the server team can detect the app and skip web-push paths.
  window.__HMS_NATIVE__ = state;

  var TOKEN_CACHE_KEY = ${_json(tokenCacheKey)};

  function seedStorage() {
    try {
      if (state.token) {
        localStorage.setItem(TOKEN_CACHE_KEY, state.token);
      } else {
        // A stale token from an earlier session would be pushed to a device
        // that can no longer receive it, so clear it.
        localStorage.removeItem(TOKEN_CACHE_KEY);
      }
    } catch (e) {}
  }
  seedStorage();

  function fillInputs() {
    try {
      var t = document.getElementById(${_json(tokenInputId)});
      if (t && state.token && t.value !== state.token) t.value = state.token;

      var d = document.getElementById(${_json(deviceInputId)});
      if (d && state.deviceName && !d.value) d.value = state.deviceName;
    } catch (e) {}
  }
  window.__HMS_NATIVE__.sync = fillInputs;

  // The page fills these on DOMContentLoaded + 250ms and again at 1200ms, and
  // may re-run on property-id change, so keep re-asserting for a few seconds.
  function watchInputs() {
    fillInputs();
    var n = 0;
    var iv = setInterval(function () {
      fillInputs();
      if (++n > 40) clearInterval(iv); // ~10s
    }, 250);
    document.addEventListener('DOMContentLoaded', fillInputs);
    window.addEventListener('load', fillInputs);
    // Last line of defence: guarantee the token is attached at submit time.
    document.addEventListener('submit', fillInputs, true);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('readystatechange', function once() {
      if (document.readyState !== 'loading') {
        document.removeEventListener('readystatechange', once);
        watchInputs();
      }
    });
  } else {
    watchInputs();
  }

  // ---- Notification shim -------------------------------------------------
  //
  // Mirrors enough of the Web Notifications API for the login page. Actually
  // *displaying* a notification is handled natively, so the constructor is a
  // no-op rather than a throw: the page must never crash on it.
  function HmsNotification(title, options) {
    this.title = title;
    this.options = options || {};
    this.onclick = null;
    this.onclose = null;
    this.onerror = null;
    this.onshow = null;
  }
  HmsNotification.prototype.close = function () {};
  HmsNotification.prototype.addEventListener = function () {};
  HmsNotification.prototype.removeEventListener = function () {};

  function currentPermission() {
    return state.permission;
  }

  Object.defineProperty(HmsNotification, 'permission', {
    get: currentPermission,
    configurable: true
  });
  Object.defineProperty(HmsNotification, 'maxActions', {
    get: function () { return 0; },
    configurable: true
  });

  HmsNotification.requestPermission = function (callback) {
    var finish = function (p) {
      if (typeof callback === 'function') {
        try { callback(p); } catch (e) {}
      }
      return p;
    };

    if (state.permission === 'granted' || state.permission === 'denied') {
      return Promise.resolve(finish(state.permission));
    }

    var bridge = window.flutter_inappwebview;
    if (!bridge || typeof bridge.callHandler !== 'function') {
      return Promise.resolve(finish(state.permission));
    }

    return bridge
      .callHandler(${_json(permissionHandler)})
      .then(function (result) {
        if (result && typeof result === 'object') {
          applyNative(result);
        }
        return finish(state.permission);
      })
      .catch(function () {
        return finish(state.permission);
      });
  };

  // Called from Dart after the permission or the token changes.
  function applyNative(next) {
    if (!next || typeof next !== 'object') return;
    if (typeof next.permission === 'string') state.permission = next.permission;
    if (typeof next.token === 'string' && next.token) state.token = next.token;
    if (typeof next.deviceName === 'string' && next.deviceName) {
      state.deviceName = next.deviceName;
    }
    seedStorage();
    fillInputs();
  }
  window.__HMS_NATIVE__.apply = applyNative;

  try {
    Object.defineProperty(window, 'Notification', {
      value: HmsNotification,
      writable: true,
      configurable: true
    });
  } catch (e) {
    window.Notification = HmsNotification;
  }
})();
''';
  }

  /// Pushes an updated permission/token into a page that is already open.
  static String update({
    required String permission,
    required String? token,
    required String deviceName,
  }) {
    final payload = _json({
      'permission': permission,
      'token': token,
      'deviceName': deviceName,
    });
    return '''
(function () {
  var n = window.__HMS_NATIVE__;
  if (n && typeof n.apply === 'function') { n.apply($payload); }
})();
''';
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_config.dart';

/// Android notification channel. Must match the `default_notification_channel_id`
/// meta-data in AndroidManifest.xml, otherwise notifications that arrive while
/// the app is in the background land on a channel we never configured.
const AndroidNotificationChannel kChannel = AndroidNotificationChannel(
  'analysis_hms_default',
  'Analysis HMS',
  description: 'Booking, check-in and device authorisation alerts.',
  importance: Importance.high,
);

/// Entry point for pushes delivered while the app is terminated/backgrounded.
/// Must be a top-level function and must re-init Firebase in its own isolate.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: FirebaseConfig.options);
  // Android already shows `notification`-payload pushes itself when the app is
  // backgrounded, so nothing else is needed here. Data-only pushes could be
  // surfaced from here if the server starts sending them.
}

/// Owns notification permission, the FCM token, and foreground display.
class PushService {
  PushService._();

  static final PushService instance = PushService._();

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  /// Emits a URL whenever the user taps a notification that carries one.
  final StreamController<String> _opened = StreamController<String>.broadcast();
  Stream<String> get onNotificationUrl => _opened.stream;

  /// Emits the token every time it is first obtained or refreshed.
  final StreamController<String> _tokens = StreamController<String>.broadcast();
  Stream<String> get onToken => _tokens.stream;

  String? _token;
  String? get token => _token;

  AuthorizationStatus _status = AuthorizationStatus.notDetermined;
  AuthorizationStatus get permissionStatus => _status;

  bool get granted =>
      _status == AuthorizationStatus.authorized ||
      _status == AuthorizationStatus.provisional;

  /// False when Firebase could not be initialised (no google-services.json and
  /// no inline options). The app must still work — just without a token.
  bool _configured = false;
  bool get configured => _configured;

  String? _lastError;
  String? get lastError => _lastError;

  bool _started = false;

  /// Stable, human-readable id the admin sees in the device-approval list.
  /// The web page builds "CH-WIN-3fa9"; the app deliberately uses an `APP-`
  /// prefix so an admin can tell a phone from a desktop browser at a glance.
  /// The server column is varchar(20), so this is capped at 20 characters.
  Future<String> deviceName() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString('hms_app_device_id_v1');
    if (id == null || !RegExp(r'^[a-z0-9]{4}$').hasMatch(id)) {
      id = (Random.secure().nextInt(1679616) + 1679616)
          .toRadixString(36)
          .substring(1, 5)
          .toLowerCase();
      await prefs.setString('hms_app_device_id_v1', id);
    }
    final os = Platform.isAndroid ? 'AND' : (Platform.isIOS ? 'IOS' : 'APP');
    return 'APP-$os-$id';
  }

  /// Initialise Firebase + local notifications. Safe to call more than once.
  /// Never throws: a push failure must not stop the site from loading.
  Future<void> start() async {
    if (_started) return;
    _started = true;

    try {
      await Firebase.initializeApp(options: FirebaseConfig.options);
      _configured = true;
    } catch (e) {
      _lastError = 'Firebase init failed: $e';
      debugPrint('[push] $_lastError');
      return;
    }

    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);

    await _initLocalNotifications();

    // Current permission state, without prompting.
    try {
      final settings = await FirebaseMessaging.instance.getNotificationSettings();
      _status = settings.authorizationStatus;
    } catch (_) {}

    FirebaseMessaging.onMessage.listen(_showForeground);
    FirebaseMessaging.onMessageOpenedApp.listen(_handleOpened);

    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null) _handleOpened(initial);

    FirebaseMessaging.instance.onTokenRefresh.listen((t) {
      _token = t;
      _tokens.add(t);
    });
  }

  Future<void> _initLocalNotifications() async {
    const android = AndroidInitializationSettings('@drawable/ic_notification');
    const darwin = DarwinInitializationSettings(
      // Permission is requested through firebase_messaging instead, so that
      // one prompt covers both plugins.
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _local.initialize(
      const InitializationSettings(android: android, iOS: darwin),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload == null || payload.isEmpty) return;
        try {
          final data = jsonDecode(payload) as Map<String, dynamic>;
          final url = _urlFrom(data);
          if (url != null) _opened.add(url);
        } catch (_) {}
      },
    );

    if (Platform.isAndroid) {
      await _local
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(kChannel);
    }
  }

  /// Shows the OS permission prompt. On Android 13+ this is the
  /// POST_NOTIFICATIONS runtime dialog; on older Android it resolves
  /// immediately as authorized; on iOS it is the APNs prompt.
  Future<bool> requestPermission() async {
    if (!_configured) return false;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      _status = settings.authorizationStatus;
    } catch (e) {
      _lastError = 'Permission request failed: $e';
      debugPrint('[push] $_lastError');
      return false;
    }
    return granted;
  }

  /// Fetches the FCM registration token. Returns null if permission was
  /// refused or Firebase is not configured for this platform.
  ///
  /// [timeout] guards against a cold APNs/FCM registration hanging the splash.
  Future<String?> fetchToken({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (!_configured || !granted) return null;
    if (_token != null) return _token;

    try {
      if (Platform.isIOS) {
        // Without the APNs token, getToken() on iOS throws `apns-token-not-set`.
        final apns = await _waitForApnsToken(timeout);
        if (apns == null) {
          _lastError = 'APNs token unavailable (simulator or missing '
              'Push Notifications capability).';
          return null;
        }
      }

      final token =
          await FirebaseMessaging.instance.getToken().timeout(timeout);
      if (token != null && token.isNotEmpty) {
        _token = token;
        _tokens.add(token);
      }
      return _token;
    } catch (e) {
      _lastError = 'getToken failed: $e';
      debugPrint('[push] $_lastError');
      return null;
    }
  }

  Future<String?> _waitForApnsToken(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final apns = await FirebaseMessaging.instance.getAPNSToken();
      if (apns != null && apns.isNotEmpty) return apns;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return null;
  }

  Future<void> _showForeground(RemoteMessage message) async {
    final n = message.notification;
    final title = n?.title ?? message.data['title'] as String?;
    final body = n?.body ?? message.data['body'] as String?;
    if (title == null && body == null) return;

    await _local.show(
      message.hashCode,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          kChannel.id,
          kChannel.name,
          channelDescription: kChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      payload: jsonEncode(message.data),
    );
  }

  void _handleOpened(RemoteMessage message) {
    final url = _urlFrom(message.data);
    if (url != null) _opened.add(url);
  }

  /// The server may name the destination `url`, `link` or `click_action`.
  static String? _urlFrom(Map<String, dynamic> data) {
    for (final key in const ['url', 'link', 'click_action']) {
      final value = data[key];
      if (value is String && value.startsWith('http')) return value;
    }
    return null;
  }
}

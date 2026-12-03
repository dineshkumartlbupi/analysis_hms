import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:url_launcher/url_launcher_string.dart';

import 'push_service.dart';
import 'web_bridge.dart';

const String kHomeUrl = 'https://analysishms.com/login';

class WebPage extends StatefulWidget {
  const WebPage({super.key});

  @override
  State<WebPage> createState() => _WebPageState();
}

class _WebPageState extends State<WebPage> {
  InAppWebViewController? _controller;
  bool _isLoading = true;
  bool _bannerDismissed = false;

  StreamSubscription<String>? _urlSub;
  StreamSubscription<String>? _tokenSub;

  String get _permission {
    if (!PushService.instance.configured) return 'denied';
    switch (PushService.instance.permissionStatus) {
      case AuthorizationStatus.authorized:
      case AuthorizationStatus.provisional:
        // Only report "granted" once a token actually exists. Claiming
        // granted without one would send the page down the web-push path,
        // which cannot work in a WebView.
        return PushService.instance.token != null ? 'granted' : 'denied';
      case AuthorizationStatus.denied:
        return 'denied';
      case AuthorizationStatus.notDetermined:
        return 'default';
    }
  }

  /// Shown when the device cannot be verified, replacing the site's
  /// un-actionable "allow notifications in your browser" advice.
  bool get _showBanner =>
      !_bannerDismissed && _permission != 'granted' && !_isLoading;

  @override
  void initState() {
    super.initState();

    _urlSub = PushService.instance.onNotificationUrl.listen(_openUrl);

    // A refreshed token must reach an already-open page, otherwise the next
    // login would submit a token the server can no longer push to.
    _tokenSub = PushService.instance.onToken.listen((_) => _pushStateToPage());
  }

  @override
  void dispose() {
    _urlSub?.cancel();
    _tokenSub?.cancel();
    super.dispose();
  }

  Future<void> _openUrl(String url) async {
    await _controller?.loadUrl(
      urlRequest: URLRequest(url: WebUri(url)),
    );
  }

  Future<void> _pushStateToPage() async {
    final controller = _controller;
    if (controller == null) return;
    final name = await PushService.instance.deviceName();
    await controller.evaluateJavascript(
      source: WebBridge.update(
        permission: _permission,
        token: PushService.instance.token,
        deviceName: name,
      ),
    );
    if (mounted) setState(() {});
  }

  /// Called by the shimmed `Notification.requestPermission()`.
  Future<Map<String, dynamic>> _handlePermissionRequest() async {
    await PushService.instance.requestPermission();
    if (PushService.instance.granted) {
      await PushService.instance.fetchToken();
    }
    final name = await PushService.instance.deviceName();
    if (mounted) setState(() {});
    return {
      'permission': _permission,
      'token': PushService.instance.token,
      'deviceName': name,
    };
  }

  Future<void> _retryPermission() async {
    final before = PushService.instance.permissionStatus;
    await _handlePermissionRequest();

    if (_permission == 'granted') {
      await _pushStateToPage();
      await _controller?.reload();
      return;
    }

    // Android stops showing the dialog after the user has refused it, so the
    // only remaining route is the OS settings page for this app.
    if (before == AuthorizationStatus.denied ||
        PushService.instance.permissionStatus == AuthorizationStatus.denied) {
      await ph.openAppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final controller = _controller;
        // Back should walk the site's history first; only leave the app once
        // there is nothing left to go back to.
        if (controller != null && await controller.canGoBack()) {
          await controller.goBack();
          return;
        }
        await SystemNavigator.pop();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              if (_showBanner) _banner(),
              Expanded(
                child: Stack(
                  children: [
                    _webView(),
                    if (_isLoading)
                      const Center(
                        child: CircularProgressIndicator(
                            color: Color(0xFF007BFF)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _banner() {
    final configured = PushService.instance.configured;
    return Material(
      color: const Color(0xFFFFF3CD),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.notifications_off_outlined,
                color: Color(0xFF8A6D3B), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                configured
                    ? 'Device verify nahi hoga: notification band hai. '
                        'Allow karein.'
                    : 'Push setup adhura hai (google-services.json missing). '
                        'Device verification kaam nahi karega.',
                style: const TextStyle(
                    color: Color(0xFF8A6D3B), fontSize: 13, height: 1.35),
              ),
            ),
            if (configured)
              TextButton(
                onPressed: _retryPermission,
                child: const Text('Allow'),
              ),
            IconButton(
              icon: const Icon(Icons.close, size: 18, color: Color(0xFF8A6D3B)),
              onPressed: () => setState(() => _bannerDismissed = true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _webView() {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(kHomeUrl)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        useShouldOverrideUrlLoading: true,
        mediaPlaybackRequiresUserGesture: false,
        supportZoom: false,
        transparentBackground: true,
        // Service workers are registered by the page; harmless here because
        // the seeded token cache means getToken() is never reached.
        useHybridComposition: true,
        allowsInlineMediaPlayback: true,
      ),
      onWebViewCreated: (controller) async {
        _controller = controller;

        controller.addJavaScriptHandler(
          handlerName: WebBridge.permissionHandler,
          callback: (_) => _handlePermissionRequest(),
        );

        controller.addJavaScriptHandler(
          handlerName: WebBridge.stateHandler,
          callback: (_) async => {
            'permission': _permission,
            'token': PushService.instance.token,
            'deviceName': await PushService.instance.deviceName(),
            'platform': Platform.isAndroid ? 'android' : 'ios',
          },
        );

        // documentStart is mandatory: the site's own script reads
        // `Notification` and the token cache as soon as it parses.
        final name = await PushService.instance.deviceName();
        await controller.addUserScript(
          userScript: UserScript(
            source: WebBridge.documentStart(
              permission: _permission,
              token: PushService.instance.token,
              deviceName: name,
              platform: Platform.isAndroid ? 'android' : 'ios',
            ),
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            forMainFrameOnly: true,
          ),
        );
      },
      onLoadStart: (_, __) {
        if (mounted) setState(() => _isLoading = true);
      },
      onLoadStop: (controller, _) async {
        // Re-assert after load: cheap, and covers a page that rewrote the
        // hidden inputs during its own boot sequence.
        await _pushStateToPage();
        if (mounted) setState(() => _isLoading = false);
      },
      onReceivedError: (_, __, ___) {
        if (mounted) setState(() => _isLoading = false);
      },
      onReceivedHttpError: (_, __, ___) {
        if (mounted) setState(() => _isLoading = false);
      },
      onPermissionRequest: (controller, request) async {
        return PermissionResponse(
          resources: request.resources,
          action: PermissionResponseAction.GRANT,
        );
      },
      shouldOverrideUrlLoading: (controller, action) async {
        final url = action.request.url;
        if (url == null) return NavigationActionPolicy.ALLOW;
        // Keep the HMS site in-app; hand anything else to the OS browser.
        if (url.scheme == 'http' || url.scheme == 'https') {
          if (url.host.endsWith('analysishms.com')) {
            return NavigationActionPolicy.ALLOW;
          }
        }
        if (await canLaunchUrlString(url.toString())) {
          await launchUrlString(url.toString());
          return NavigationActionPolicy.CANCEL;
        }
        return NavigationActionPolicy.ALLOW;
      },
    );
  }
}

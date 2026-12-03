import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'push_service.dart';
import 'web_page.dart';

/// Runs before the WebView so that a device token exists by the time the login
/// page's scripts execute.
///
/// This ordering is the whole point: the site decides within ~250 ms of
/// DOMContentLoaded whether a token is available, and its submit handler gives
/// the browser only 2 s to answer a permission prompt. Asking the OS *first*
/// removes that race — by the time the page loads the answer is already known.
class GateScreen extends StatefulWidget {
  const GateScreen({super.key});

  @override
  State<GateScreen> createState() => _GateScreenState();
}

enum _Phase { working, rationale, done }

class _GateScreenState extends State<GateScreen> {
  _Phase _phase = _Phase.working;
  String _message = 'Starting...';

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    setState(() => _message = 'Starting...');
    await PushService.instance.start();

    if (!PushService.instance.configured) {
      // Firebase missing: the site still has to open. The banner inside
      // WebPage explains why verification will fail.
      _openSite();
      return;
    }

    if (PushService.instance.granted) {
      await _fetchThenOpen();
      return;
    }

    if (PushService.instance.permissionStatus == AuthorizationStatus.denied) {
      _openSite();
      return;
    }

    if (mounted) setState(() => _phase = _Phase.rationale);
  }

  Future<void> _allow() async {
    setState(() {
      _phase = _Phase.working;
      _message = 'Waiting for permission...';
    });
    await PushService.instance.requestPermission();
    if (PushService.instance.granted) {
      await _fetchThenOpen();
    } else {
      _openSite();
    }
  }

  Future<void> _fetchThenOpen() async {
    if (mounted) setState(() => _message = 'Verifying device...');
    await PushService.instance.fetchToken();
    _openSite();
  }

  void _openSite() {
    if (!mounted || _phase == _Phase.done) return;
    setState(() => _phase = _Phase.done);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => const WebPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0C3B3E),
      body: SafeArea(
        child: Center(
          child: _phase == _Phase.rationale ? _rationale() : _spinner(),
        ),
      ),
    );
  }

  Widget _spinner() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset('assets/logo.png', width: 180),
        const SizedBox(height: 32),
        const CircularProgressIndicator(color: Colors.white),
        const SizedBox(height: 16),
        Text(
          _message,
          style: const TextStyle(color: Colors.white70, fontSize: 14),
        ),
      ],
    );
  }

  Widget _rationale() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/logo.png', width: 150),
          const SizedBox(height: 36),
          const Icon(Icons.notifications_active_outlined,
              color: Colors.white, size: 56),
          const SizedBox(height: 20),
          const Text(
            'Notification allow karein',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Login ke liye device verification zaroori hai. Notification '
            'allow karne par hi aapka device verify hoga, aur booking / '
            'check-in ke alerts milenge.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, fontSize: 15, height: 1.5),
          ),
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF0C3B3E),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              onPressed: _allow,
              child: const Text('Allow Notifications',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _openSite,
            child: const Text('Abhi nahi',
                style: TextStyle(color: Colors.white60)),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'gate_screen.dart';
import 'push_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AnalysisHMSApp());
}

class AnalysisHMSApp extends StatelessWidget {
  const AnalysisHMSApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Analysis HMS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF007BFF)),
        useMaterial3: true,
      ),
      home: const GateScreen(),
    );
  }
}

/// Re-exported so other files can reach the singleton without importing the
/// whole service surface.
PushService get push => PushService.instance;

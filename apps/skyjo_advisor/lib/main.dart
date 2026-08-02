import 'package:flutter/material.dart';
import 'package:skyjo_engine/skyjo_engine.dart';

void main() {
  runApp(const SkyjoAdvisorApp());
}

class SkyjoAdvisorApp extends StatelessWidget {
  const SkyjoAdvisorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Skyjo Advisor',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: const PlaceholderHomePage(),
    );
  }
}

/// Temporary landing screen. Replaced by the real table-entry UI in a later
/// phase; for now it only confirms the app is wired to `skyjo_engine`.
class PlaceholderHomePage extends StatelessWidget {
  const PlaceholderHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Skyjo Advisor')),
      body: Center(
        child: Text('Engine loaded: $referenceDeckSize-card reference deck'),
      ),
    );
  }
}

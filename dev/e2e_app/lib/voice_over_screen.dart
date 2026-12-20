// package:material_ui needs Flutter 3.47+, above the supported minimum.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// A screen with labeled, unlabeled and merged elements for VoiceOver tests.
class VoiceOverScreen extends StatefulWidget {
  const VoiceOverScreen({super.key});

  @override
  State<VoiceOverScreen> createState() => _VoiceOverScreenState();
}

class _VoiceOverScreenState extends State<VoiceOverScreen> {
  var _counter = 0;
  var _wifi = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('VoiceOver')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Counter: $_counter', key: const Key('voiceOverCounter')),
          ElevatedButton(
            onPressed: () => setState(() => _counter++),
            child: const Text('Increment'),
          ),
          // No tooltip or label on purpose.
          IconButton(
            onPressed: () => setState(() => _counter = 0),
            icon: const Icon(Icons.refresh),
          ),
          MergeSemantics(
            child: Row(
              children: [
                const Text('Wi-Fi'),
                Switch(
                  value: _wifi,
                  onChanged: (value) => setState(() => _wifi = value),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../services/settings_service.dart';
import '../../services/tts_service.dart';

/// App preferences. The one that matters in practice is switching off the
/// questions that play the word instead of writing it — they cannot be answered
/// when you have to keep the sound off.
class SettingsScreen extends StatefulWidget {
  final SettingsService settings;
  final TtsService tts;

  const SettingsScreen({
    super.key,
    required this.settings,
    required this.tts,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const String _onSubtitle =
      'Some questions play the word instead of showing it ("What did you '
      'hear?"). Switch this off where you cannot listen — on a train, for '
      'example.';

  static const String _offSubtitle =
      'Every question is written out, so you never have to listen to answer '
      'one. The 🔊 buttons still play a word when you tap them.';

  Future<void> _setSoundQuestions(bool value) async {
    await widget.settings.setSoundQuestions(value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.settings.soundQuestions;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          SwitchListTile(
            value: on,
            onChanged: _setSoundQuestions,
            secondary: Icon(on ? Icons.hearing : Icons.hearing_disabled),
            title: const Text('Sound questions'),
            subtitle: Text(on ? _onSubtitle : _offSubtitle),
          ),
          if (!widget.tts.voiceAvailable)
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('No voice for this language'),
              subtitle: Text(
                'Sound questions are skipped until a text-to-speech voice for '
                'the language you are studying is installed on this device.',
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jangla/models/language.dart';
import 'package:jangla/screens/settings/settings_screen.dart';
import 'package:jangla/services/settings_service.dart';
import 'package:jangla/services/tts_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const ja = LanguageOption(
    code: 'ja',
    nativeName: '日本語',
    ttsLocales: ['ja-JP'],
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('sound questions are on by default', () async {
    final settings = SettingsService();
    await settings.init();

    expect(settings.soundQuestions, isTrue);
  });

  test('the choice survives a restart', () async {
    final settings = SettingsService();
    await settings.init();
    await settings.setSoundQuestions(false);

    final reloaded = SettingsService();
    await reloaded.init();

    expect(reloaded.soundQuestions, isFalse);
  });

  test('turning it back on is persisted too', () async {
    final settings = SettingsService();
    await settings.init();
    await settings.setSoundQuestions(false);
    await settings.setSoundQuestions(true);

    final reloaded = SettingsService();
    await reloaded.init();

    expect(reloaded.soundQuestions, isTrue);
  });

  testWidgets('the settings screen toggles and saves the setting', (
    tester,
  ) async {
    final settings = SettingsService();
    await settings.init();

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: settings,
          tts: TtsService(ja, displayName: 'Japanese'),
        ),
      ),
    );

    expect(find.text('Sound questions'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(settings.soundQuestions, isFalse);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);

    // A fresh service reads the saved value back.
    final reloaded = SettingsService();
    await reloaded.init();
    expect(reloaded.soundQuestions, isFalse);
  });

  testWidgets('the settings screen explains a missing voice', (tester) async {
    final settings = SettingsService();
    await settings.init();

    // A TtsService that never ran init() has no voice, which is what a device
    // without a Japanese voice reports.
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          settings: settings,
          tts: TtsService(ja, displayName: 'Japanese'),
        ),
      ),
    );

    expect(find.text('No voice for this language'), findsOneWidget);
  });
}

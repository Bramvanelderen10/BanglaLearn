import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jangla/models/content_models.dart';
import 'package:jangla/models/language.dart';
import 'package:jangla/screens/learnings/learn_screen.dart';
import 'package:jangla/services/quiz_stats_service.dart';
import 'package:jangla/services/settings_service.dart';
import 'package:jangla/services/tts_service.dart';

/// A [TtsService] that reports a voice for the language, so the screens would
/// offer audio-only questions unless the learner switched sound questions off.
/// The real engine is absent in tests, so `speak` still does nothing.
class _VoiceAvailableTts extends TtsService {
  _VoiceAvailableTts(super.language, {required super.displayName});

  @override
  bool get voiceAvailable => true;
}

void main() {
  const ja = LanguageOption(
    code: 'ja',
    nativeName: '日本語',
    ttsLocales: ['ja-JP'],
  );

  /// Long enough that it must wrap onto several lines on any phone screen.
  const longEntry = Entry(
    english:
        'I would like to ask whether it is possible to change the reservation '
        'for tomorrow evening, if that is not too much trouble.',
    target:
        '明日の夕方の予約を変更することが可能かどうかお伺いしたいのですが、'
        'ご迷惑でなければよろしいでしょうか。',
    roman:
        'asu no yūgata no yoyaku o henkō suru koto ga kanō ka dō ka oukagai '
        'shitai no desu ga, gomeiwaku de nakereba yoroshii deshō ka.',
  );

  Widget wrap(Entry entry) => MaterialApp(
    home: LearnScreen(
      lesson: Lesson(
        id: 'l',
        title: 'Long sentences',
        entriesPerSession: 0,
        entries: [entry],
      ),
      tts: TtsService(ja, displayName: 'Japanese'),
      stats: QuizStatsService()..setCourseScope('ja'),
      settings: SettingsService(),
    ),
  );

  testWidgets('introduction card fits a long sentence without overflowing', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(longEntry));
    await tester.pump();

    expect(find.text('New word'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('introduction card fits a long sentence with a note', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        const Entry(
          english:
              'Could you tell me where the nearest station with a coin locker '
              'is, please?',
          target: '一番近いコインロッカーのある駅はどこですか、教えていただけますか。',
          roman:
              'ichiban chikai koinrokkā no aru eki wa doko desu ka, '
              'oshiete itadakemasu ka.',
          note:
              'Very polite. Drop the ending for a more casual version with '
              'friends.',
        ),
      ),
    );
    await tester.pump();

    expect(find.text('New word'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('short entries still render fully', (tester) async {
    await tester.pumpWidget(
      wrap(const Entry(english: 'rice', target: 'ভাত', roman: 'bhaat')),
    );
    await tester.pump();

    expect(find.text('New word'), findsOneWidget);
    expect(find.text('rice'), findsOneWidget);
    expect(find.text('ভাত'), findsOneWidget);
    expect(find.text('bhaat'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long sentence fits on a small phone screen', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(longEntry));
    await tester.pump();

    expect(find.text('New word'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  /// A lesson with enough words that a session asks plenty of questions.
  Lesson multiWordLesson() => Lesson(
    id: 'l',
    title: 'Words',
    entriesPerSession: 0,
    entries: [
      for (var i = 0; i < 10; i++)
        Entry(english: 'word $i', target: '語$i', roman: 'go$i'),
    ],
  );

  /// Taps through a whole Learn session and reports whether any card asked the
  /// learner to listen to a word ("What did you hear?"), and whether the session
  /// ran to the end — so a broken driver can't pass the check by doing nothing.
  Future<({bool heard, bool finished})> playSession(
    WidgetTester tester,
    SettingsService settings,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: LearnScreen(
          lesson: multiWordLesson(),
          tts: _VoiceAvailableTts(ja, displayName: 'Japanese'),
          stats: QuizStatsService()..setCourseScope('ja'),
          settings: settings,
        ),
      ),
    );
    await tester.pump();

    var heard = false;
    var finished = false;
    for (var step = 0; step < 500; step++) {
      if (find.text('Well done!').evaluate().isNotEmpty) {
        finished = true;
        break;
      }
      if (find.text('What did you hear?').evaluate().isNotEmpty) heard = true;

      if (find.text('Got it').evaluate().isNotEmpty) {
        await tester.tap(find.text('Got it'));
      } else if (find.text('Next').evaluate().isNotEmpty) {
        await tester.tap(find.text('Next'));
      } else if (find.byType(OutlinedButton).evaluate().isNotEmpty) {
        await tester.tap(find.byType(OutlinedButton).first);
      } else {
        break;
      }
      await tester.pump();
    }
    return (heard: heard, finished: finished);
  }

  testWidgets('no sound questions when they are switched off', (tester) async {
    final settings = SettingsService();
    await settings.setSoundQuestions(false);

    final session = await playSession(tester, settings);

    expect(session.finished, isTrue);
    expect(session.heard, isFalse);
  });

  testWidgets('sound questions appear when they are left on', (tester) async {
    final settings = SettingsService();

    final session = await playSession(tester, settings);

    expect(session.finished, isTrue);
    expect(session.heard, isTrue);
  });
}

import 'dart:math';

import 'package:jangla/models/content_models.dart';
import 'package:jangla/models/quiz_models.dart';
import 'package:jangla/services/learn_session.dart';
import 'package:flutter_test/flutter_test.dart';

List<Entry> _makeEntries(int n) => List.generate(
      n,
      (i) => Entry(english: 'e$i', target: 'b$i', roman: 'r$i'),
    );

Lesson _makeLesson({int totalEntries = 10, int perSession = 0}) => Lesson(
      id: 'test',
      title: 'Test',
      entriesPerSession: perSession,
      entries: _makeEntries(totalEntries),
    );

/// Drives a session to completion with every answer correct, reporting which
/// entries were introduced and which were quizzed, in order.
///
/// [revisited] lists the questions that were asked about a word that had already
/// reached full mastery — the refreshers, as opposed to the questions that
/// teach a word.
({
  List<String> introductions,
  List<String> quizzes,
  List<String> revisited,
  SessionComplete done,
})
_runCorrect(LearnSession session, {int maxLoops = 500}) {
  final introductions = <String>[];
  final quizzes = <String>[];
  final revisited = <String>[];
  LearnAction? action;

  for (var loops = 0; loops < maxLoops; loops++) {
    action = session.nextAction();
    if (action is SessionComplete) break;
    if (action is ShowIntroduction) {
      introductions.add(action.entry.english);
      session.completeIntroduction();
    } else if (action is ShowQuiz) {
      final word = session.words[action.wordIndex];
      quizzes.add(action.entry.english);
      // A word that is already fully mastered and not waiting on a scheduled
      // review can only have been asked by the refresher rotation.
      if (word.phase == WordPhase.learned && !word.hasScheduledReview) {
        revisited.add(action.entry.english);
      }
      session.answerQuiz(action.wordIndex, action.entry);
    }
  }

  return (
    introductions: introductions,
    quizzes: quizzes,
    revisited: revisited,
    done: action! as SessionComplete,
  );
}

void main() {
  test('first action is an introduction of a new word', () {
    final session = LearnSession(_makeLesson());
    final action = session.nextAction();
    expect(action, isA<ShowIntroduction>());
    expect((action as ShowIntroduction).isRetry, false);
  });

  test('after 2 introductions, third action is a quiz on the first word', () {
    final session = LearnSession(_makeLesson());
    expect(session.nextAction(), isA<ShowIntroduction>());
    session.completeIntroduction();
    expect(session.nextAction(), isA<ShowIntroduction>());
   session.completeIntroduction();
    final action = session.nextAction();
    expect(action, isA<ShowQuiz>());
  });

  test('wrong answer triggers re-introduction then re-quiz', () {
    final session = LearnSession(_makeLesson());
    session.nextAction();
    session.completeIntroduction();
    session.nextAction();
    session.completeIntroduction();
    final quiz = session.nextAction() as ShowQuiz;
    final wrongDistractor = quiz.options
        .firstWhere((e) => e.key != quiz.entry.key);
    final outcome = session.answerQuiz(quiz.wordIndex, wrongDistractor);
    expect(outcome, QuizOutcome.wrong);
    final reIntro = session.nextAction();
    expect(reIntro, isA<ShowIntroduction>());
    expect((reIntro as ShowIntroduction).isRetry, true);
    session.completeIntroduction();
    expect(session.nextAction(), isA<ShowQuiz>());
  });

  test('correct answer marks word as learned', () {
    final session = LearnSession(_makeLesson());
    session.nextAction();
    session.completeIntroduction();
    session.nextAction();
    session.completeIntroduction();
    final quiz = session.nextAction() as ShowQuiz;
    session.answerQuiz(quiz.wordIndex, quiz.entry);
    expect(session.words[quiz.wordIndex].phase, WordPhase.learned);
  });

  test('quiz offers the shared option count with exactly 1 correct', () {
    final session = LearnSession(_makeLesson(totalEntries: 10));
    session.nextAction();
    session.completeIntroduction();
    session.nextAction();
    session.completeIntroduction();
    final quiz = session.nextAction() as ShowQuiz;
    expect(quiz.options.length, quizOptionCount);
    final correctCount =
        quiz.options.where((e) => e.key == quiz.entry.key).length;
    expect(correctCount, 1);
  });

  test('quiz distractors can come from words outside the study batch', () {
    final study = _makeLesson(totalEntries: 2);
    final extra = List.generate(
      10,
      (i) => Entry(english: 'x$i', target: 'y$i', roman: 'z$i'),
    );
    final session = LearnSession(
      study,
      random: Random(1),
      distractorPool: [...study.entries, ...extra],
    );

    session.nextAction();
    session.completeIntroduction();
    session.nextAction();
    session.completeIntroduction();
    final quiz = session.nextAction() as ShowQuiz;

    expect(quiz.options.length, quizOptionCount);
    // Only one study word is left as a candidate, so the rest of the options
    // must come from the wider distractor pool.
    expect(quiz.options.where(extra.contains), isNotEmpty);
  });

  test('session completes when all words are learned', () {
    final session = LearnSession(_makeLesson(totalEntries: 3));
    LearnAction? action;
    int loops = 0;
    while (loops < 200) {
      loops++;
      action = session.nextAction();
      if (action is SessionComplete) break;
      if (action is ShowIntroduction) {
        session.completeIntroduction();
      } else if (action is ShowQuiz) {
        session.answerQuiz(action.wordIndex, action.entry);
      }
    }
    expect(action, isA<SessionComplete>());
    final done = action as SessionComplete;
    expect(done.results.where((w) => w.phase == WordPhase.learned).length,
        done.results.length);
  });

  test('shuffle: false introduces new words in lesson order', () {
    final session = LearnSession(
      _makeLesson(totalEntries: 5),
      shuffle: false,
    );

    final introduced = <String>[];
    LearnAction? action;
    int loops = 0;
    while (loops < 200) {
      loops++;
      action = session.nextAction();
      if (action is SessionComplete) break;
      if (action is ShowIntroduction) {
        if (!action.isRetry) introduced.add(action.entry.english);
        session.completeIntroduction();
      } else if (action is ShowQuiz) {
        session.answerQuiz(action.wordIndex, action.entry);
      }
    }

    expect(introduced, ['e0', 'e1', 'e2', 'e3', 'e4']);
  });

  test('shuffle: true (default) may reorder the studied words', () {
    final session = LearnSession(
      _makeLesson(totalEntries: 5),
      random: Random(3),
    );

    final introduced = <String>[];
    LearnAction? action;
    int loops = 0;
    while (loops < 200) {
      loops++;
      action = session.nextAction();
      if (action is SessionComplete) break;
      if (action is ShowIntroduction) {
        if (!action.isRetry) introduced.add(action.entry.english);
        session.completeIntroduction();
      } else if (action is ShowQuiz) {
        session.answerQuiz(action.wordIndex, action.entry);
      }
    }

    expect(introduced.toSet(), {'e0', 'e1', 'e2', 'e3', 'e4'});
    expect(introduced, isNot(['e0', 'e1', 'e2', 'e3', 'e4']));
  });

  test('empty lesson returns SessionComplete immediately', () {
    final lesson = Lesson(
      id: 'x',
      title: 'X',
      entriesPerSession: 0,
      entries: [],
    );
    final session = LearnSession(lesson);
    expect(session.nextAction(), isA<SessionComplete>());
  });

  test('skipQuiz defers the word rather than forcing an immediate retry', () {
    final session = LearnSession(_makeLesson());
    session.nextAction();
    session.completeIntroduction();
    session.nextAction();
    session.completeIntroduction();
    final quiz = session.nextAction() as ShowQuiz;
    final wordIdx = quiz.wordIndex;
    session.skipQuiz(wordIdx);
    // Word is now deferred with a review scheduled, so the engine continues
    // with other words instead of looping.
    expect(session.words[wordIdx].phase, WordPhase.deferred);
    expect(session.words[wordIdx].hasScheduledReview, isTrue);
    // Next action should NOT be a retry introduction — it should
    // introduce a new word or continue the session.
    final action = session.nextAction();
    // It can be ShowIntroduction(isRetry: false) or ShowQuiz on another
    // word, but NOT an introduction with isRetry == true for this word.
    if (action is ShowIntroduction) {
      expect(action.isRetry, false);
    }
  });

  group('refresher questions on already mastered words', () {
    /// Learn's shape: [mastered] words at the front of the lesson have already
    /// stuck, so only the rest are studied and the mastered ones are offered to
    /// the session as the review pool. The whole lesson still supplies the quiz
    /// options, so a mastered word can also appear as a distractor.
    LearnSession build({
      int mastered = 2,
      int unlearned = 10,
      int seed = 7,
      bool withReviewPool = true,
    }) {
      final full = _makeLesson(totalEntries: mastered + unlearned);
      final study = Lesson(
        id: 'test',
        title: 'Test',
        entriesPerSession: 0,
        entries: full.entries.sublist(mastered),
      );

      return LearnSession(
        study,
        random: Random(seed),
        shuffle: false,
        distractorPool: full.entries,
        reviewPool: withReviewPool
            ? full.entries.sublist(0, mastered)
            : const <Entry>[],
      );
    }

    /// True for the entries that had already been mastered before the session.
    bool wasMastered(String english) => english == 'e0' || english == 'e1';

    test('a mastered word is asked again without ever being introduced', () {
      final run = _runCorrect(build());

      // The words being learned are introduced in order, as before.
      expect(run.introductions.toSet(), {for (var i = 2; i < 12; i++) 'e$i'});
      expect(run.introductions, isNot(contains('e0')));
      expect(run.introductions, isNot(contains('e1')));

      // …and the mastered words turn up as questions of their own (they share
      // the rotation with the study words that master during the session).
      final refreshers = run.revisited.where(wasMastered).toList();
      expect(refreshers, isNotEmpty);
      expect(refreshers.toSet().difference({'e0', 'e1'}), isEmpty);
    });

    test('without a review pool mastered words only appear as options', () {
      final run = _runCorrect(build(withReviewPool: false));

      expect(run.revisited.where(wasMastered), isEmpty);
      expect(run.quizzes.where(wasMastered), isEmpty);
      expect(run.quizzes.toSet(), {for (var i = 2; i < 12; i++) 'e$i'});
    });

    test('refreshers stay a small share of the questions asked', () {
      final run = _runCorrect(build());

      expect(run.revisited, isNotEmpty);
      expect(run.revisited.length * 4, lessThanOrEqualTo(run.quizzes.length));
    });

    test('the same word is not asked twice in a row as a refresher', () {
      final run = _runCorrect(build());

      for (var i = 1; i < run.revisited.length; i++) {
        expect(run.revisited[i], isNot(run.revisited[i - 1]));
      }
    });

    test('a missed refresher sends the word back through the retry', () {
      final session = build();

      ShowQuiz? refresher;
      for (var loops = 0; loops < 500 && refresher == null; loops++) {
        final action = session.nextAction();
        if (action is SessionComplete) break;
        if (action is ShowIntroduction) {
          session.completeIntroduction();
          continue;
        }
        final quiz = action as ShowQuiz;
        if (wasMastered(quiz.entry.english)) {
          refresher = quiz;
          break;
        }
        session.answerQuiz(quiz.wordIndex, quiz.entry);
      }
      expect(refresher, isNotNull);

      final quiz = refresher!;
      final wrong =
          quiz.options.firstWhere((entry) => entry.key != quiz.entry.key);
      expect(session.answerQuiz(quiz.wordIndex, wrong), QuizOutcome.wrong);

      final next = session.nextAction();
      expect(next, isA<ShowIntroduction>());
      expect((next as ShowIntroduction).isRetry, isTrue);
      expect(next.entry.english, quiz.entry.english);
    });

    test('a word mastered during the session is asked again now and then', () {
      final run = _runCorrect(
        LearnSession(
          _makeLesson(totalEntries: 12),
          random: Random(3),
          shuffle: false,
        ),
      );

      // Every word of this lesson is studied from scratch, so a question about
      // a word that has already reached full mastery is a refresher — the first
      // words, mastered early, are the ones that come back.
      final studied = {for (var i = 0; i < 12; i++) 'e$i'};
      expect(run.revisited, isNotEmpty);
      expect(run.revisited.toSet().difference(studied), isEmpty);
      expect(
        run.done.results.every((word) => word.phase == WordPhase.learned),
        isTrue,
      );
    });

    test('refresher words stay out of the session totals', () {
      final session = build();
      expect(session.totalWords, 10);
      expect(session.learnedCount, 0);

      final run = _runCorrect(session);

      expect(run.done.results.length, 10);
      expect(
        run.done.results.map((word) => word.entry.english),
        isNot(contains('e0')),
      );
      // A correct refresher leaves the word where it was: mastered, not queued
      // for another in-session review of its own.
      expect(session.learnedCount, 10);
    });
  });
}
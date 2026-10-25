import 'package:flutter_test/flutter_test.dart';
import 'package:jangla/models/content_models.dart';
import 'package:jangla/services/quiz_stats_service.dart';

void main() {
  Entry entry(String english) =>
      Entry(english: english, target: 'x', roman: 'r');

  Lesson lesson(String id, List<Entry> entries) =>
      Lesson(id: id, title: id, entriesPerSession: 0, entries: entries);

  final day1 = DateTime(2026, 1, 1, 9);
  final day2 = DateTime(2026, 1, 2, 9);
  final day3 = DateTime(2026, 1, 3, 9);
  final day4 = DateTime(2026, 1, 4, 9);

  group('dayOf', () {
    test('is stable across times on the same local day', () {
      expect(
        QuizStatsService.dayOf(day1),
        QuizStatsService.dayOf(DateTime(2026, 1, 1, 23, 59)),
      );
      expect(QuizStatsService.dayOf(day2) - QuizStatsService.dayOf(day1), 1);
    });
  });

  group('scheduling', () {
    test('an unseen entry is not due', () {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');

      expect(stats.isDue('l', e, now: day1), isFalse);
      expect(stats.dueCount([lesson('l', [e])], now: day1), 0);
    });

    test('a correct answer schedules the next review one day out', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      await stats.record('l', e, true, now: day1);

      expect(stats.statFor('l', e).box, 1);
      expect(stats.statFor('l', e).dueDay, QuizStatsService.dayOf(day2));
      expect(stats.isDue('l', e, now: day1), isFalse);
      expect(stats.isDue('l', e, now: day2), isTrue);
    });

    test('consecutive correct answers grow the interval', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      await stats.record('l', e, true, now: day1); // box 1 -> due next day
      await stats.record('l', e, true, now: day2); // box 2 -> due in 3 days

      expect(stats.statFor('l', e).box, 2);
      expect(stats.statFor('l', e).dueDay, QuizStatsService.dayOf(day2) + 3);
    });

    test('a wrong answer resets the box, lapses, and leaves it due', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      await stats.record('l', e, true, now: day1);
      await stats.record('l', e, true, now: day2);
      await stats.record('l', e, false, now: day3);

      final stat = stats.statFor('l', e);
      expect(stat.box, 0);
      expect(stat.lapses, 1);
      expect(stat.wrong, 1);
      expect(stats.isDue('l', e, now: day3), isTrue);
    });
  });

  group('dueEntries', () {
    test('returns only due entries, most overdue first, capped by limit',
        () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final a = entry('a');
      final b = entry('b');
      final c = entry('c');
      final chapter = lesson('l', [a, b, c]);

      await stats.record('l', a, true, now: day1); // due day2
      await stats.record('l', b, true, now: day2); // due day3 (c stays unseen)

      expect(stats.dueCount([chapter], now: day1), 0);
      expect(stats.dueCount([chapter], now: day4), 2);

      final due = stats.dueEntries([chapter], now: day4);
      expect(due.map((item) => item.entry.english).toList(), ['a', 'b']);
      expect(due.first.lessonId, 'l');

      final limited = stats.dueEntries([chapter], limit: 1, now: day4);
      expect(limited.length, 1);
      expect(limited.single.entry.english, 'a');
    });
  });

  group('language scope', () {
    test('the same lesson id in two languages keeps separate stats', () async {
      final stats = QuizStatsService();
      final e = entry('hello');

      stats.setCourseScope('ja');
      await stats.record('greetings', e, true, now: day1);

      stats.setCourseScope('bn');
      expect(stats.isDue('greetings', e, now: day2), isFalse);
      expect(stats.statFor('greetings', e).attempts, 0);

      stats.setCourseScope('ja');
      expect(stats.isDue('greetings', e, now: day2), isTrue);
    });
  });

  group('mastery', () {
    test('an unanswered lesson has no progress', () {
      final stats = QuizStatsService()..setCourseScope('ja');
      final m = stats.mastery(
        lesson('l', [entry('a'), entry('b')]),
        now: day1,
      );

      expect(m.total, 2);
      expect(m.learned, 0);
      expect(m.unseen, 2);
      expect(m.progress, 0.0);
      expect(m.isComplete, isFalse);
      expect(m.isStarted, isFalse);
    });

    test('three correct answers mark an entry learned', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      final chapter = lesson('l', [e]);

      await stats.record('l', e, true, now: day1); // box 1
      await stats.record('l', e, true, now: day2); // box 2
      expect(stats.mastery(chapter, now: day2).learned, 0);
      expect(stats.mastery(chapter, now: day2).learning, 1);

      await stats.record('l', e, true, now: day3); // box 3 -> learned
      final m = stats.mastery(chapter, now: day3);
      expect(m.learned, 1);
      expect(m.progress, 1.0);
      expect(m.isComplete, isTrue);
    });

    test('a wrong answer keeps the entry in the learning bucket and due',
        () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      await stats.record('l', e, false, now: day1);

      final m = stats.mastery(lesson('l', [e]), now: day1);
      expect(m.learned, 0);
      expect(m.learning, 1);
      expect(m.unseen, 0);
      expect(m.due, 1);
      expect(m.isStarted, isTrue);
    });
  });

  group('newEntries', () {
    test('entriesPerSession of 0 returns every unlearned entry', () {
      final stats = QuizStatsService()..setCourseScope('ja');
      final chapter = lesson('l', [entry('a'), entry('b'), entry('c')]);

      expect(stats.newEntries(chapter).length, 3);
    });

    test('shuffle: false keeps the lesson order', () {
      final stats = QuizStatsService()..setCourseScope('ja');
      final chapter = lesson('l', [entry('a'), entry('b'), entry('c')]);

      final picked = stats.newEntries(chapter, shuffle: false);
      expect(picked.map((e) => e.english), ['a', 'b', 'c']);
    });

    test('shuffle: false still caps at entriesPerSession from the front', () {
      final stats = QuizStatsService()..setCourseScope('ja');
      final chapter = Lesson(
        id: 'l',
        title: 'l',
        entriesPerSession: 2,
        entries: [entry('a'), entry('b'), entry('c')],
      );

      final picked = stats.newEntries(chapter, shuffle: false);
      expect(picked.map((e) => e.english), ['a', 'b']);
    });

    test('a partially practised word is still returned', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      await stats.record('l', e, true, now: day1); // box 1, not mastered

      expect(stats.newEntries(lesson('l', [e])), [e]);
    });

    test('learned entries are never reintroduced', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final unlearned = [entry('new1'), entry('new2')];
      final learned = [entry('old1'), entry('old2'), entry('old3')];

      // Three correct answers on separate days marks an entry as learned.
      for (final e in learned) {
        await stats.record('l', e, true, now: day1);
        await stats.record('l', e, true, now: day2);
        await stats.record('l', e, true, now: day3);
      }

      final chapter = lesson('l', [...unlearned, ...learned]);

      final picked = stats.newEntries(chapter);
      expect(picked.length, 2);
      expect(picked.where(learned.contains), isEmpty);
      expect(picked.where(unlearned.contains).length, 2);
    });

    test('a session full of unlearned words wastes no slot on a learned word',
        () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final unlearned = [entry('n1'), entry('n2'), entry('n3')];
      final old = entry('old');
      await stats.record('l', old, true, now: day1);
      await stats.record('l', old, true, now: day2);
      await stats.record('l', old, true, now: day3);

      final chapter = Lesson(
        id: 'l',
        title: 'l',
        entriesPerSession: 2,
        entries: [...unlearned, old],
      );

      final picked = stats.newEntries(chapter);
      expect(picked.length, 2);
      expect(picked.contains(old), isFalse);
      expect(picked.where(unlearned.contains).length, 2);
    });

    test('a fully learned lesson has nothing new to learn', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      for (final day in [day1, day2, day3]) {
        await stats.record('l', e, true, now: day);
      }

      final chapter = Lesson(
        id: 'l',
        title: 'l',
        entriesPerSession: 5,
        entries: [e],
      );

      expect(stats.newEntries(chapter), isEmpty);
    });
  });

  group('masteredEntries', () {
    test('returns the learned entries in lesson order', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final old = entry('old');
      final partiallyLearned = entry('partial');
      final unseen = entry('unseen');

      // Three correct answers on separate days is what marks an entry learned.
      for (final day in [day1, day2, day3]) {
        await stats.record('l', old, true, now: day);
      }
      await stats.record('l', partiallyLearned, true, now: day1);

      final chapter = lesson('l', [old, partiallyLearned, unseen]);

      expect(stats.masteredEntries(chapter), [old]);
      expect(stats.isMastered('l', old), isTrue);
      expect(stats.isMastered('l', partiallyLearned), isFalse);
      expect(stats.isMastered('l', unseen), isFalse);
    });

    test('a wrong answer un-masters an entry again', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      for (final day in [day1, day2, day3]) {
        await stats.record('l', e, true, now: day);
      }
      expect(stats.masteredEntries(lesson('l', [e])), [e]);

      await stats.record('l', e, false, now: day4);

      expect(stats.masteredEntries(lesson('l', [e])), isEmpty);
    });

    test('is scoped to the course, like the rest of the progress', () async {
      final stats = QuizStatsService()..setCourseScope('ja');
      final e = entry('a');
      for (final day in [day1, day2, day3]) {
        await stats.record('l', e, true, now: day);
      }

      stats.setCourseScope('es');

      expect(stats.masteredEntries(lesson('l', [e])), isEmpty);
    });
  });
}

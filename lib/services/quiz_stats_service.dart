import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/content_models.dart';
import 'course_id.dart';

/// Right/wrong tally plus the spaced-repetition state for a single entry.
class EntryStat {
  /// Times answered correctly / incorrectly.
  int correct;
  int wrong;

  /// Leitner box index; higher boxes wait longer before the next review.
  int box;

  /// Local calendar day (see [QuizStatsService.dayOf]) the entry is next due.
  /// `0` means the entry has never been scheduled for review.
  int dueDay;

  /// Times the entry was missed after having been scheduled.
  int lapses;

  EntryStat({
    this.correct = 0,
    this.wrong = 0,
    this.box = 0,
    this.dueDay = 0,
    this.lapses = 0,
  });

  int get attempts => correct + wrong;

  bool get isScheduled => dueDay > 0;

  Map<String, dynamic> toJson() => {
        'c': correct,
        'w': wrong,
        'b': box,
        'd': dueDay,
        'l': lapses,
      };

  factory EntryStat.fromJson(Map<String, dynamic> json) => EntryStat(
        correct: (json['c'] ?? 0) as int,
        wrong: (json['w'] ?? 0) as int,
        box: (json['b'] ?? 0) as int,
        dueDay: (json['d'] ?? 0) as int,
        lapses: (json['l'] ?? 0) as int,
      );
}

/// One entry that is due for review, together with the lesson it came from.
/// The lesson id is what results are recorded against, so the schedule stays
/// attached to the original lesson even when reviewing from a mixed session.
class ReviewItem {
  final String lessonId;
  final Entry entry;

  const ReviewItem({required this.lessonId, required this.entry});
}

/// Progress through a lesson, derived from the review schedule.
class LessonMastery {
  /// Total entries in the lesson.
  final int total;

  /// Entries on a long review interval — the ones that have stuck.
  final int learned;

  /// Entries that have been practised but are not yet [learned].
  final int learning;

  /// Entries that have never been answered.
  final int unseen;

  /// Entries due for review today.
  final int due;

  const LessonMastery({
    required this.total,
    required this.learned,
    required this.learning,
    required this.unseen,
    required this.due,
  });

  /// Fraction of the lesson learned (0..1).
  double get progress => total == 0 ? 0 : learned / total;

  bool get isComplete => total > 0 && learned == total;

  bool get isStarted => learned > 0 || learning > 0;
}

/// Persists per-entry results and the spaced-repetition schedule, and answers
/// "what is due today?" across every lesson the learner has started.
///
/// Stats are scoped to the active language: the same lesson id exists in more
/// than one content file (e.g. `greetings_goodbyes` in Bengali and Japanese),
/// so without the scope the two languages would share data.
class QuizStatsService {
  /// v2 adds the language scope and review scheduling. v1 data is ignored.
  static const String _prefsKey = 'quiz_stats_v2';

  /// Days until the next review for each Leitner box.
  static const List<int> _intervalDays = [0, 1, 3, 7, 16, 35];

  /// Box at which an entry counts as learned (a 7-day-or-longer interval).
  static const int masteredBox = 3;

  final Map<String, EntryStat> _stats = {};
  SharedPreferences? _prefs;
  String _language = '';

  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final raw = _prefs?.getString(_prefsKey);
      if (raw != null) {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        map.forEach((key, value) {
          _stats[key] = EntryStat.fromJson(value as Map<String, dynamic>);
        });
      }
      if (_migrateLegacyScopes()) await _persist();
    } catch (_) {
      // Start with empty stats if storage is unavailable.
    }
  }

  /// Selects which course's stats are read and written (the course id).
  void setCourseScope(String id) {
    _language = id;
  }

  /// Moves a course's progress to a new scope. Used when a course is renamed,
  /// because a course's id is derived from its name.
  Future<void> renameCourseScope(String oldId, String newId) async {
    if (oldId == newId) return;
    final prefix = '$oldId::';
    final keys = _stats.keys.where((k) => k.startsWith(prefix)).toList();
    for (final key in keys) {
      final value = _stats.remove(key);
      if (value == null) continue;
      _stats.putIfAbsent('$newId::${key.substring(prefix.length)}', () => value);
    }
    if (_language == oldId) _language = newId;
    await _persist();
  }

  /// One-time remap of the scopes the bundled courses used before their ids
  /// were derived from names, so existing progress is carried over.
  bool _migrateLegacyScopes() {
    var changed = false;
    for (final alias in legacyCourseIdAliases.entries) {
      final prefix = '${alias.key}::';
      final keys = _stats.keys.where((k) => k.startsWith(prefix)).toList();
      for (final key in keys) {
        final value = _stats.remove(key);
        if (value == null) continue;
        final target = '${alias.value}::${key.substring(prefix.length)}';
        _stats.putIfAbsent(target, () => value);
        changed = true;
      }
    }
    return changed;
  }

  /// Maps a [date] to a stable day number for its local calendar date.
  static int dayOf(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  String _keyFor(String lessonId, Entry entry) =>
      '$_language::$lessonId::${entry.english}';

  EntryStat statFor(String lessonId, Entry entry) =>
      _stats[_keyFor(lessonId, entry)] ?? EntryStat();

  /// Records one graded answer and reschedules the entry. A correct answer
  /// moves it up a box (review further out); a wrong answer drops it to box 0
  /// and leaves it due, so it surfaces again on the next review.
  Future<void> record(
    String lessonId,
    Entry entry,
    bool correct, {
    DateTime? now,
  }) async {
    final stat = _stats.putIfAbsent(_keyFor(lessonId, entry), EntryStat.new);
    final today = dayOf(now ?? DateTime.now());

    if (correct) {
      stat.correct++;
      stat.box = (stat.box + 1).clamp(0, _intervalDays.length - 1);
      stat.dueDay = today + _intervalDays[stat.box];
    } else {
      stat.wrong++;
      stat.lapses++;
      stat.box = 0;
      stat.dueDay = today;
    }

    await _persist();
  }

  /// Progress through [lesson] based on the review schedule: how much of it has
  /// stuck ([LessonMastery.learned]) and how much is due today.
  LessonMastery mastery(Lesson lesson, {DateTime? now}) {
    final today = dayOf(now ?? DateTime.now());
    var learned = 0;
    var learning = 0;
    var unseen = 0;
    var due = 0;

    for (final entry in lesson.entries) {
      final stat = _stats[_keyFor(lesson.id, entry)];
      if (stat == null || !stat.isScheduled) {
        unseen++;
        continue;
      }
      if (stat.dueDay <= today) due++;
      if (stat.box >= masteredBox) {
        learned++;
      } else {
        learning++;
      }
    }

    return LessonMastery(
      total: lesson.entries.length,
      learned: learned,
      learning: learning,
      unseen: unseen,
      due: due,
    );
  }

  /// True when the entry has been scheduled and is due on or before [now].
  bool isDue(String lessonId, Entry entry, {DateTime? now}) {
    final stat = _stats[_keyFor(lessonId, entry)];
    if (stat == null || !stat.isScheduled) return false;
    return stat.dueDay <= dayOf(now ?? DateTime.now());
  }

  /// How many entries across [lessons] are due today.
  int dueCount(Iterable<Lesson> lessons, {DateTime? now}) =>
      _collectDue(lessons, now: now).length;

  /// Due entries across [lessons], most overdue first, capped at [limit].
  List<ReviewItem> dueEntries(
    Iterable<Lesson> lessons, {
    int limit = 15,
    DateTime? now,
  }) =>
      _collectDue(lessons, now: now).take(limit).toList();

  List<ReviewItem> _collectDue(Iterable<Lesson> lessons, {DateTime? now}) {
    final today = dayOf(now ?? DateTime.now());
    final items = <ReviewItem>[];
    final seen = <String>{};

    for (final lesson in lessons) {
      for (final entry in lesson.entries) {
        final stat = _stats[_keyFor(lesson.id, entry)];
        if (stat == null || !stat.isScheduled || stat.dueDay > today) continue;
        // The same entry can exist in more than one lesson; review it once.
        if (!seen.add(entry.key)) continue;
        items.add(ReviewItem(lessonId: lesson.id, entry: entry));
      }
    }

    items.sort((a, b) {
      final sa = _stats[_keyFor(a.lessonId, a.entry)]!;
      final sb = _stats[_keyFor(b.lessonId, b.entry)]!;
      final byDue = sa.dueDay.compareTo(sb.dueDay);
      if (byDue != 0) return byDue;
      final byBox = sa.box.compareTo(sb.box);
      if (byBox != 0) return byBox;
      return sb.wrong.compareTo(sa.wrong);
    });

    return items;
  }

  /// True when the entry has stuck: it has a review schedule and has reached
  /// [masteredBox]. Such entries are never reintroduced by [newEntries]; Learn
  /// re-asks a few of them occasionally through [masteredEntries].
  bool isMastered(String lessonId, Entry entry) {
    final stat = _stats[_keyFor(lessonId, entry)];
    return stat != null && stat.isScheduled && stat.box >= masteredBox;
  }

  /// The mastered entries of [lesson], in lesson order.
  ///
  /// Recognizing a word among the quiz options is not the same as recalling it,
  /// so Learn hands these to `LearnSession` as its `reviewPool` to ask one now
  /// and then as a question of its own.
  List<Entry> masteredEntries(Lesson lesson) => [
    for (final entry in lesson.entries)
      if (isMastered(lesson.id, entry)) entry,
  ];

  /// Entries that still need to be learned in the next Learn session.
  ///
  /// Only words that have not been mastered yet are returned — never answered,
  /// or still below [masteredBox] — so a lesson stops reintroducing words that
  /// have already stuck. The lesson's `entriesPerSession` caps the batch, where
  /// `0` means the whole remaining pool. Learned words are handled by Daily
  /// Review instead — and by the occasional refresher question Learn asks via
  /// [masteredEntries].
  ///
  /// Pass `shuffle: false` to keep the lesson's authored order, which is what
  /// Learn does so new words are introduced in document order.
  List<Entry> newEntries(
    Lesson lesson, {
    Random? random,
    bool shuffle = true,
  }) {
    final pool = <Entry>[];
    for (final entry in lesson.entries) {
      if (!isMastered(lesson.id, entry)) pool.add(entry);
    }

    if (shuffle) pool.shuffle(random ?? Random());

    final cap = lesson.entriesPerSession <= 0
        ? pool.length
        : min(lesson.entriesPerSession, pool.length);
    return pool.take(cap).toList();
  }

  Future<void> _persist() async {
    try {
      final map = _stats.map((key, value) => MapEntry(key, value.toJson()));
      await _prefs?.setString(_prefsKey, jsonEncode(map));
    } catch (_) {
      // Ignore write failures; stats remain in memory for this session.
    }
  }
}

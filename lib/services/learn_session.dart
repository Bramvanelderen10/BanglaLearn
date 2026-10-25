import 'dart:math';

import '../models/content_models.dart';
import '../models/quiz_models.dart';

enum WordPhase { new_, introduced, needsRetry, learned, deferred }

enum RetryState { introduction, quiz }

enum QuizOutcome { correct, wrong }

class LearnWord {
  LearnWord({required this.entry, this.isReview = false});

  final Entry entry;

  /// True when the word had already been mastered before this session and is
  /// only here to be re-asked now and then (a "refresher", see
  /// [LearnSession.reviewPool]). Such a word is never introduced, and getting it
  /// right keeps it mastered instead of scheduling an in-session review.
  final bool isReview;

  WordPhase phase = WordPhase.new_;

  int timesIntroduced = 0;
  int timesQuizzed = 0;
  int timesCorrect = 0;
  int timesWrong = 0;

  int correctStreak = 0;
  int wrongStreak = 0;

  int? _reviewInterval;
  int? _actionsUntilReview;

  bool get reviewDue =>
      phase == WordPhase.learned &&
      _actionsUntilReview != null &&
      _actionsUntilReview! <= 0;

  bool get hasScheduledReview =>
      _reviewInterval != null && _actionsUntilReview != null;

  int? get actionsUntilReview => _actionsUntilReview;

  void tickReview() {
    if (!hasScheduledReview || _actionsUntilReview! <= 0) return;

    _actionsUntilReview = _actionsUntilReview! - 1;
  }

  void scheduleReview(int interval) {
    if (interval <= 0) {
      throw ArgumentError.value(
        interval,
        'interval',
        'Review interval must be greater than zero.',
      );
    }

    _reviewInterval = interval;
    _actionsUntilReview = interval;
  }

  void markFullyLearned() {
    phase = WordPhase.learned;
    _reviewInterval = null;
    _actionsUntilReview = null;
  }
}

// ---------------------------------------------------------------------------
// Actions returned by the learning engine.
// ---------------------------------------------------------------------------

sealed class LearnAction {
  const LearnAction();
}

class ShowIntroduction extends LearnAction {
  const ShowIntroduction({required this.entry, required this.isRetry});

  final Entry entry;
  final bool isRetry;
}

class ShowQuiz extends LearnAction {
  const ShowQuiz({
    required this.entry,
    required this.wordIndex,
    required this.direction,
    required this.options,
  });

  final Entry entry;
  final int wordIndex;
  final QuizDirection direction;
  final List<Entry> options;
}

class SessionComplete extends LearnAction {
  const SessionComplete({
    required this.results,
    required this.totalIntroductions,
    required this.totalQuizzes,
    required this.totalWrong,
    required this.lessonId,
  });

  final List<LearnWord> results;
  final int totalIntroductions;
  final int totalQuizzes;
  final int totalWrong;
  final String lessonId;
}

// ---------------------------------------------------------------------------
// Pure-Dart engine that drives the interleaved introduce-test-retry loop.
// ---------------------------------------------------------------------------

class LearnSession {
  LearnSession(
    this.lesson, {
    Random? random,
    bool allowAudio = false,
    bool shuffle = true,
    List<Entry>? distractorPool,

    /// Words the learner has already mastered that are only re-asked now and
    /// then, so that recognising a familiar face among the quiz options never
    /// stands in for actually recalling it (see [_addReviewWords]).
    List<Entry>? reviewPool,
  }) : _rng = random ?? Random(),
       _allowAudio = allowAudio,
       _distractorPool = distractorPool {
    // When [shuffle] is true the studied words and the order they are
    // introduced in are both randomised. Learn passes false so new words are
    // introduced in the order they appear in the content file.
    final entries =
        shuffle
            ? lesson.sessionEntries(_rng)
            : lesson.sessionEntriesInOrder();

    _words = entries.map((entry) => LearnWord(entry: entry)).toList();

    if (_words.isNotEmpty) {
      _newPool = List<int>.generate(_words.length, (index) => index);
      if (shuffle) _newPool.shuffle(_rng);
    } else {
      _newPool = [];
    }

    _addReviewWords(reviewPool ?? const []);
    _reviewCountdown = _reviewGapMin + _rng.nextInt(_reviewGapSpread);
  }

  /// Appends the words that were already mastered before this session, which
  /// Learn may re-ask at random intervals (study words join the rotation as
  /// they reach full mastery, see [_addRefresherIndex]).
  ///
  /// They are kept out of [_newPool] (so they are never introduced) and start
  /// out [WordPhase.learned], so the only thing that can happen to them is the
  /// occasional refresher question. A word that is already being studied is
  /// skipped, which makes passing a whole list that overlaps the session safe.
  void _addReviewWords(List<Entry> pool) {
    if (_words.isEmpty) return;

    final present = _words.map((word) => word.entry.key).toSet();

    for (final entry in pool) {
      if (!present.add(entry.key)) continue;
      _addRefresherIndex(_words.length);
      _words.add(LearnWord(entry: entry, isReview: true)..markFullyLearned());
    }
  }

  final Lesson lesson;
  final Random _rng;

  /// When false (e.g. no target-language voice is installed), audio-prompt
  /// questions are never generated because they would be silent.
  final bool _allowAudio;

  /// Entries quiz distractors are drawn from. Defaults to the studied lesson's
  /// own entries, but Learn passes the full lesson so a focused batch of new
  /// words is still mixed with words the learner already knows.
  final List<Entry>? _distractorPool;

  late final List<LearnWord> _words;

  List<LearnWord> get words => List.unmodifiable(_words);

  int get totalWords => _words.where((word) => !word.isReview).length;

  int get learnedCount => _words
      .where((word) => !word.isReview && word.phase == WordPhase.learned)
      .length;

  late final List<int> _newPool;

  final List<int> _introBuffer = [];
  final List<int> _retryBuffer = [];

  /// Indexes into [_words] of the fully mastered words: both the ones that were
  /// already mastered before this session and the ones that reached mastery
  /// while studying. They are asked again every few actions so that recognising
  /// a familiar face among the quiz options never stands in for recalling it.
  final List<int> _reviewIndices = [];

  /// Actions left before the next refresher question.
  int _reviewCountdown = 0;

  /// The word the last refresher asked, so the same one is not asked twice in a
  /// row while other mastered words are still waiting.
  int? _lastReviewIndex;

  /// A refresher question is asked every [_reviewGapMin]..[_reviewGapMin] +
  /// [_reviewGapSpread] - 1 actions. The gap is randomised so a refresher never
  /// becomes predictable — and stays sparse enough that the words still being
  /// learned remain the point of the session.
  static const int _reviewGapMin = 6;
  static const int _reviewGapSpread = 6;

  RetryState _retryState = RetryState.introduction;

  int _totalIntroductions = 0;
  int _totalQuizzes = 0;
  int _totalWrong = 0;

  LearnAction nextAction() {
    if (_words.isEmpty || totalWords == 0) {
      return _complete();
    }

    final retryAction = _nextRetryAction();
    if (retryAction != null) {
      return retryAction;
    }

    if (_reviewCountdown > 0) {
      _reviewCountdown--;
    }

    final refresherQuiz = _nextRefresherQuiz();
    if (refresherQuiz != null) {
      return refresherQuiz;
    }

    final bufferedQuiz = _nextBufferedQuiz();
    if (bufferedQuiz != null) {
      return bufferedQuiz;
    }

    final reviewQuiz = _nextDueReview();
    if (reviewQuiz != null) {
      return reviewQuiz;
    }

    final introduction = _nextIntroduction();
    if (introduction != null) {
      return introduction;
    }

    final remainingQuiz = _nextRemainingQuiz();
    if (remainingQuiz != null) {
      return remainingQuiz;
    }

    final finalReview = _nextFinalReview();
    if (finalReview != null) {
      return finalReview;
    }

    return _complete();
  }

  // -------------------------------------------------------------------------
  // Action selection
  // -------------------------------------------------------------------------

  LearnAction? _nextRetryAction() {
    if (_retryBuffer.isEmpty) return null;

    final index = _retryBuffer.first;
    final word = _words[index];

    return switch (_retryState) {
      RetryState.introduction => ShowIntroduction(
        entry: word.entry,
        isRetry: true,
      ),
      RetryState.quiz => _buildQuiz(index),
    };
  }

  /// Adds [index] to the refresher rotation unless it is already there.
  ///
  /// Study words join as soon as they reach full mastery — the words introduced
  /// first are the ones that get mastered first, and without this they would
  /// only be seen again as quiz options, which rewards recognition instead of
  /// recall.
  void _addRefresherIndex(int index) {
    if (!_reviewIndices.contains(index)) _reviewIndices.add(index);
  }

  /// A refresher question on a word that was already mastered, asked every few
  /// actions rather than every time.
  ///
  /// Recognizing a word among the multiple-choice options is not the same as
  /// recalling it, so mastered words are occasionally put back on the question
  /// side. The cadence is deliberately sparse ([_reviewGapMin]..[_reviewGapMin]
  /// + [_reviewGapSpread] - 1 actions) so the words still being learned stay the
  /// focus of the session.
  ShowQuiz? _nextRefresherQuiz() {
    if (_reviewIndices.isEmpty || _reviewCountdown > 0) return null;

    final index = _pickRefresherWord();
    if (index == null) return null;

    _reviewCountdown = _reviewGapMin + _rng.nextInt(_reviewGapSpread);
    _lastReviewIndex = index;

    return _buildQuiz(index);
  }

  /// A mastered word that is idle — not mid-retry and not already waiting on a
  /// scheduled in-session review — preferring one other than the word the last
  /// refresher asked.
  int? _pickRefresherWord() {
    final idle = _reviewIndices
        .where(
          (index) =>
              _words[index].phase == WordPhase.learned &&
              !_words[index].hasScheduledReview,
        )
        .toList();

    if (idle.isEmpty) return null;

    if (idle.length > 1 && _lastReviewIndex != null) {
      idle.remove(_lastReviewIndex);
    }

    return idle[_rng.nextInt(idle.length)];
  }

  ShowQuiz? _nextBufferedQuiz() {
    if (_introBuffer.length < 2) return null;

    final index = _introBuffer.removeAt(0);
    return _buildQuiz(index);
  }

  ShowQuiz? _nextDueReview() {
    for (var index = 0; index < _words.length; index++) {
      if (_words[index].reviewDue) {
        return _buildQuiz(index);
      }
    }

    return null;
  }

  ShowIntroduction? _nextIntroduction() {
    if (_newPool.isEmpty) return null;

    final index = _newPool.removeAt(0);
    final word = _words[index];

    word.phase = WordPhase.introduced;
    word.timesIntroduced++;

    _introBuffer.add(index);
    _totalIntroductions++;

    _tickReviews();

    return ShowIntroduction(entry: word.entry, isRetry: false);
  }

  ShowQuiz? _nextRemainingQuiz() {
    if (_introBuffer.isEmpty) return null;

    final index = _introBuffer.removeAt(0);
    return _buildQuiz(index);
  }

  ShowQuiz? _nextFinalReview() {
    for (var index = 0; index < _words.length; index++) {
      final word = _words[index];

      if (word.phase == WordPhase.deferred && word.reviewDue) {
        return _buildQuiz(index);
      }
    }

    return null;
  }

  // -------------------------------------------------------------------------
  // Session completion
  // -------------------------------------------------------------------------

  SessionComplete _complete() {
    return SessionComplete(
      // Refresher words are not part of what this session set out to teach, so
      // they are kept out of the results (and the "words learned" tally).
      results: List.unmodifiable(_words.where((word) => !word.isReview)),
      totalIntroductions: _totalIntroductions,
      totalQuizzes: _totalQuizzes,
      totalWrong: _totalWrong,
      lessonId: lesson.id,
    );
  }

  // -------------------------------------------------------------------------
  // Introduction handling
  // -------------------------------------------------------------------------

  void completeIntroduction() {
    _tickReviews();

    if (_retryBuffer.isNotEmpty && _retryState == RetryState.introduction) {
      _retryState = RetryState.quiz;
    }
  }

  // -------------------------------------------------------------------------
  // Quiz handling
  // -------------------------------------------------------------------------

  QuizOutcome answerQuiz(int wordIndex, Entry selected) {
    _validateWordIndex(wordIndex);

    final word = _words[wordIndex];
    final isCorrect = selected.key == word.entry.key;

    _totalQuizzes++;
    word.timesQuizzed++;

    if (isCorrect) {
      _handleCorrectAnswer(wordIndex);
      return QuizOutcome.correct;
    }

    _handleWrongAnswer(wordIndex);
    return QuizOutcome.wrong;
  }

  void _handleCorrectAnswer(int wordIndex) {
    final word = _words[wordIndex];

    word.timesCorrect++;
    word.correctStreak++;
    word.wrongStreak = 0;

    word.phase = WordPhase.learned;

    if (word.isReview) {
      // A refresher on a word that was already mastered: getting it right puts
      // it back where it was instead of scheduling another in-session review,
      // which would re-ask it over and over.
      word.markFullyLearned();
    } else {
      switch (word.correctStreak) {
        case 1:
          word.scheduleReview(4);
        case 2:
          word.scheduleReview(8);
        default:
          word.markFullyLearned();
          // A study word that just reached full mastery joins the refresher
          // rotation: the words introduced first are mastered first, and
          // without this they would only ever be seen again as quiz options.
          _addRefresherIndex(wordIndex);
      }
    }

    _retryBuffer.remove(wordIndex);

    _tickReviews();
  }

  void _handleWrongAnswer(int wordIndex) {
    final word = _words[wordIndex];

    word.timesWrong++;
    word.wrongStreak++;
    word.correctStreak = 0;

    _totalWrong++;

    _retryBuffer.remove(wordIndex);

    if (word.wrongStreak >= 2) {
      _deferWord(wordIndex);
    } else {
      word.phase = WordPhase.needsRetry;
      _retryBuffer.add(wordIndex);
      _retryState = RetryState.introduction;
    }

    _tickReviews();
  }

  void _deferWord(int wordIndex) {
    final word = _words[wordIndex];

    word.phase = WordPhase.deferred;
    word.scheduleReview(2);

    _tickReviews();
  }

  void skipQuiz(int wordIndex) {
    _validateWordIndex(wordIndex);

    final word = _words[wordIndex];

    word.correctStreak = 0;
    word.wrongStreak = 0;
    word.phase = WordPhase.deferred;

    word.scheduleReview(2);

    _tickReviews();
  }

  // -------------------------------------------------------------------------
  // Quiz generation
  // -------------------------------------------------------------------------

  ShowQuiz _buildQuiz(int wordIndex) {
    _validateWordIndex(wordIndex);

    final word = _words[wordIndex];
    final correct = word.entry;

    final distractors = _buildDistractors(correct);

    final options = [correct, ...distractors]..shuffle(_rng);

    return ShowQuiz(
      entry: correct,
      wordIndex: wordIndex,
      direction: _pickDirection(),
      options: options,
    );
  }

  /// Picks how the question is asked. Audio prompts are only used when the
  /// caller allows them, because without a real voice they would be silent —
  /// and because the learner can switch sound questions off.
  QuizDirection _pickDirection() {
    final pool = quizDirectionPool(allowAudio: _allowAudio);
    return pool[_rng.nextInt(pool.length)];
  }

  List<Entry> _buildDistractors(Entry correct) {
    final distractors = <Entry>[];
    final usedKeys = <String>{correct.key};

    final pool =
        List<Entry>.from(_distractorPool ?? lesson.entries)
          ..removeWhere((entry) => entry.key == correct.key)
          ..shuffle(_rng);

    for (final entry in pool) {
      if (distractors.length >= quizOptionCount - 1) break;

      if (usedKeys.add(entry.key)) {
        distractors.add(entry);
      }
    }

    // If the lesson doesn't contain enough unique entries, use session words
    // as a fallback.
    if (distractors.length < 3) {
      for (final word in _words) {
        if (distractors.length >= 3) break;

        if (usedKeys.add(word.entry.key)) {
          distractors.add(word.entry);
        }
      }
    }

    return distractors;
  }

  // -------------------------------------------------------------------------
  // Review handling
  // -------------------------------------------------------------------------

  void _tickReviews() {
    for (final word in _words) {
      word.tickReview();
    }
  }

  // -------------------------------------------------------------------------
  // Validation
  // -------------------------------------------------------------------------

  void _validateWordIndex(int wordIndex) {
    if (wordIndex < 0 || wordIndex >= _words.length) {
      throw RangeError.index(wordIndex, _words, 'wordIndex');
    }
  }
}

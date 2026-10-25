import 'dart:math';

import 'package:flutter/material.dart';

import '../../models/content_models.dart';
import '../../models/quiz_models.dart';
import '../../services/answer_matching.dart';
import '../../services/quiz_stats_service.dart';
import '../../services/settings_service.dart';
import '../../services/tts_service.dart';

/// The two question formats.
enum QuestionKind { multipleChoice, typing }

/// A single prepared question: the target entry, how it is asked, and the
/// multiple-choice options (only used for [QuestionKind.multipleChoice]).
class _Question {
  final Entry entry;
  final QuestionKind kind;
  final QuizDirection direction;
  final List<Entry> options;

  _Question({
    required this.entry,
    required this.kind,
    required this.direction,
    required this.options,
  });
}

class QuizScreen extends StatefulWidget {
  final Lesson lesson;
  final TtsService tts;
  final QuizStatsService stats;

  /// App preferences; its `soundQuestions` flag decides whether audio-only
  /// questions may be asked at all.
  final SettingsService settings;

  const QuizScreen({
    super.key,
    required this.lesson,
    required this.tts,
    required this.stats,
    required this.settings,
  });

  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> {
  final Random _random = Random();
  final TextEditingController _typedController = TextEditingController();

  late List<_Question> _questions;
  int _index = 0;
  int _score = 0;

  bool _answered = false;
  bool _wasCorrect = false;
  Entry? _selectedOption;

  @override
  void initState() {
    super.initState();
    _questions = _buildQuestions();
    _schedulePromptAudio();
  }

  /// Plays the prompt for audio questions, after the frame, so `TtsService` is
  /// never called during build.
  void _schedulePromptAudio() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _playPrompt();
    });
  }

  /// True when a question may be asked as audio only: the learner has not
  /// switched sound questions off and a real voice for the language is
  /// installed, so the card would actually be audible.
  bool get _allowAudio =>
      widget.settings.soundQuestions && widget.tts.voiceAvailable;

  void _playPrompt() {
    if (_questions.isEmpty) return;
    if (!_current.direction.isAudio) return;
    if (!_allowAudio) return;
    widget.tts.speak(
      _current.entry.target,
      pronunciation: _current.entry.ttsText,
    );
  }

  /// Picks how the question is asked. Audio prompts are only used when the
  /// learner allows sound questions and a real voice for the language is
  /// installed, otherwise the card would be silent.
  QuizDirection _pickDirection() {
    final pool = quizDirectionPool(allowAudio: _allowAudio);
    return pool[_random.nextInt(pool.length)];
  }

  @override
  void dispose() {
    _typedController.dispose();
    super.dispose();
  }

  List<_Question> _buildQuestions() {
    final entries = widget.lesson.sessionEntries(_random);
    return entries.map(_makeQuestion).toList();
  }

  _Question _makeQuestion(Entry entry) {
    final direction = _pickDirection();
    // Audio prompts stay multiple choice: writing the roman for something you
    // only heard is a far harder task than recognising it.
    final kind =
        direction.isAudio || _random.nextBool()
            ? QuestionKind.multipleChoice
            : QuestionKind.typing;

    final distractors =
        List<Entry>.from(widget.lesson.entries)
          ..remove(entry)
          ..shuffle(_random);
    final options = [entry, ...distractors.take(quizOptionCount - 1)]
      ..shuffle(_random);

    return _Question(
      entry: entry,
      kind: kind,
      direction: direction,
      options: options,
    );
  }

  _Question get _current => _questions[_index];

  /// The text a typed answer is compared against for the current direction.
  /// Without a romanization (Latin-script languages) the target text is what
  /// has to be typed.
  String get _expectedTyped =>
      _current.direction == QuizDirection.enToTarget
          ? (_current.entry.hasRoman
                ? _current.entry.roman
                : _current.entry.target)
          : _current.entry.english;

  void _answer(bool correct, {Entry? selected}) {
    setState(() {
      _answered = true;
      _wasCorrect = correct;
      _selectedOption = selected;
      if (correct) _score++;
    });
    widget.stats.record(widget.lesson.id, _current.entry, correct);
    widget.tts.speak(
      _current.entry.target,
      pronunciation: _current.entry.ttsText,
    );
  }

  void _choose(Entry option) {
    if (_answered) return;
    _answer(option == _current.entry, selected: option);
  }

  void _submitTyped() {
    if (_answered) return;
    if (_typedController.text.trim().isEmpty) return;

    _answer(isTypedAnswerCorrect(_typedController.text, _expectedTyped));
  }

  void _next() {
    if (_index < _questions.length - 1) {
      setState(() {
        _index++;
        _answered = false;
        _wasCorrect = false;
        _selectedOption = null;
        _typedController.clear();
      });
      _schedulePromptAudio();
    } else {
      _showResult();
    }
  }

  void _restart() {
    setState(() {
      _questions = _buildQuestions();
      _index = 0;
      _score = 0;
      _answered = false;
      _wasCorrect = false;
      _selectedOption = null;
      _typedController.clear();
    });
    _schedulePromptAudio();
  }

  void _showResult() {
    showDialog<void>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Quiz complete'),
            content: Text('You scored $_score / ${_questions.length}'),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  Navigator.pop(context);
                },
                child: const Text('Done'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  _restart();
                },
                child: const Text('Retry'),
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.lesson.title} · Quiz')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(value: (_index + 1) / _questions.length),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Score: $_score',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Shuffled',
                    style: TextStyle(color: Colors.grey[600]),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _prompt(),
                      const SizedBox(height: 20),
                      if (_current.kind == QuestionKind.multipleChoice)
                        ..._current.options.map(_optionTile)
                      else
                        _typingArea(),
                    ],
                  ),
                ),
              ),
              _bottomBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _prompt() {
    final entry = _current.entry;
    final isTyping = _current.kind == QuestionKind.typing;
    final direction = _current.direction;
    final String instruction;
    if (direction.isAudio) {
      instruction = 'What did you hear?';
    } else if (direction == QuizDirection.enToTarget) {
      instruction =
          isTyping
              ? (entry.hasRoman
                    ? 'Type the pronunciation (roman) for:'
                    : 'Type the ${widget.tts.languageName} for:')
              : 'What is the ${widget.tts.languageName} for:';
    } else {
      instruction =
          isTyping ? 'Type the English for:' : 'What is the English for:';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(instruction, style: TextStyle(color: Colors.grey[600])),
        const SizedBox(height: 8),
        if (direction.isAudio)
          _audioPrompt()
        else if (direction == QuizDirection.enToTarget)
          Text(
            entry.english,
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      entry.target,
                      style: const TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed:
                        () => widget.tts.speak(
                          entry.target,
                          pronunciation: entry.ttsText,
                        ),
                    icon: const Icon(Icons.volume_up),
                    tooltip: 'Listen',
                  ),
                ],
              ),
              if (entry.hasRoman)
                Text(
                  entry.roman,
                  style: const TextStyle(
                    fontSize: 20,
                    fontStyle: FontStyle.italic,
                    color: Colors.teal,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  /// Prompt for an audio-only question: no text, just a large replay button.
  /// The audio is auto-played when the card appears.
  Widget _audioPrompt() {
    return Row(
      children: [
        IconButton.filled(
          iconSize: 40,
          onPressed: _playPrompt,
          icon: const Icon(Icons.volume_up),
          tooltip: 'Play again',
        ),
        const SizedBox(width: 12),
        Text('Play again', style: TextStyle(color: Colors.grey[600])),
      ],
    );
  }

  Widget _optionTile(Entry option) {
    final isAnswer = option == _current.entry;
    Color? color;
    if (_answered) {
      if (isAnswer) {
        color = Colors.green.shade100;
      } else if (option == _selectedOption) {
        color = Colors.red.shade100;
      }
    }

    final showTarget = _current.direction.answerInTarget;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: color ?? Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _choose(option),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                showTarget
                    ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          option.target,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (option.hasRoman)
                          Text(
                            option.roman,
                            style: const TextStyle(
                              fontStyle: FontStyle.italic,
                              color: Colors.teal,
                            ),
                          ),
                      ],
                    )
                    : Text(
                      option.english,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
          ),
        ),
      ),
    );
  }

  Widget _typingArea() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _typedController,
          enabled: !_answered,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitTyped(),
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            labelText: 'Your answer',
            hintText: 'Type in roman letters',
          ),
        ),
        if (_answered) ...[
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _wasCorrect ? Colors.green.shade100 : Colors.red.shade100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _wasCorrect ? 'Correct!' : 'Not quite',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  'Answer: $_expectedTyped',
                  style: const TextStyle(fontSize: 18),
                ),
                Text(
                  _current.entry.hasRoman
                      ? '${_current.entry.target} · ${_current.entry.roman}'
                      : _current.entry.target,
                  style: const TextStyle(
                    fontStyle: FontStyle.italic,
                    color: Colors.teal,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _bottomBar() {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child:
          _answered
              ? FilledButton(
                onPressed: _next,
                child: Text(_index < _questions.length - 1 ? 'Next' : 'Finish'),
              )
              : _current.kind == QuestionKind.typing
              ? FilledButton(
                onPressed: _submitTyped,
                child: const Text('Check answer'),
              )
              : const SizedBox.shrink(),
    );
  }
}

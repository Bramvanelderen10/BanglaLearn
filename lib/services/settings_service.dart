import 'package:shared_preferences/shared_preferences.dart';

/// User preferences that are not tied to a single course, persisted in
/// `shared_preferences`.
///
/// There is one setting so far: whether a session may ask questions that play
/// the word instead of writing it ("What did you hear?"). Those cards need a
/// target-language voice *and* a quiet moment, so the learner can switch them
/// off — on a train, for example — and everything else keeps working.
class SettingsService {
  /// Absent means "on", so an existing install keeps the behaviour it had
  /// before the setting existed.
  static const String _soundQuestionsKey = 'sound_questions_v1';

  SharedPreferences? _prefs;
  bool _soundQuestions = true;

  /// Whether questions may be asked as audio only. A real voice for the
  /// language is still required on top of this (`TtsService.voiceAvailable`),
  /// otherwise the card would be silent.
  bool get soundQuestions => _soundQuestions;

  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _soundQuestions = _prefs?.getBool(_soundQuestionsKey) ?? true;
    } catch (_) {
      // Keep the defaults if storage is unavailable.
    }
  }

  Future<void> setSoundQuestions(bool value) async {
    if (_soundQuestions == value) return;
    _soundQuestions = value;
    try {
      await _prefs?.setBool(_soundQuestionsKey, value);
    } catch (_) {
      // Ignore write failures; the choice still applies to this session.
    }
  }
}

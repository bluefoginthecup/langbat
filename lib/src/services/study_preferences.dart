import 'package:shared_preferences/shared_preferences.dart';

import 'app_path_service.dart';

class StudyPreferences {
  StudyPreferences._(this._prefs, String? uid)
      : _prefix = uid == null ? '' : 'langbat.account.$uid.';

  final SharedPreferences _prefs;
  final String _prefix;

  static Future<StudyPreferences> getInstance({String? uid}) async {
    final owner = uid ?? AppPathService.activeUserId;
    return StudyPreferences._(await SharedPreferences.getInstance(), owner);
  }

  static bool isSynced(String key) =>
      key.startsWith('flashcardReadingRoutine.') ||
      const {
        'themeMode',
        'flashcardAdvancedReading',
        'flashcardReadingTemplates',
        'flashcardKeepScreenAwake',
        'flashcardFontSize',
        'fontSize',
        'shuffleEnabled',
        'timerMinutes',
        'frontLanguage',
        'backLanguage',
        'ttsSpeed',
        'readingMode',
        'repeatCount',
        'cardIntervalSeconds',
        'photoTtsReadingMode',
        'photoTtsRepeatCount',
        'photoTtsShuffleEnabled',
        'photoTtsSpeed',
        'photoTtsCardIntervalSeconds',
        'photoTtsFrontLanguage',
        'photoTtsBackLanguage',
        'photoTtsAutoPlay',
        'photoTtsElevenLabsFrontVoiceId',
        'photoTtsElevenLabsBackVoiceId',
        'photoTtsElevenLabsModelId',
        'photoTtsElevenLabsStartOffsetMs',
        'photoTtsUseElevenLabs',
      }.contains(key);

  Set<String> getKeys() => _prefs
      .getKeys()
      .where((key) => key.startsWith(_prefix))
      .map((key) => key.substring(_prefix.length))
      .toSet();

  Object? get(String key) => _prefs.get('$_prefix$key');
  String? getString(String key) => _prefs.getString('$_prefix$key');
  int? getInt(String key) => _prefs.getInt('$_prefix$key');
  double? getDouble(String key) => _prefs.getDouble('$_prefix$key');
  bool? getBool(String key) => _prefs.getBool('$_prefix$key');
  Future<bool> setString(String key, String value) =>
      _prefs.setString('$_prefix$key', value);
  Future<bool> setInt(String key, int value) =>
      _prefs.setInt('$_prefix$key', value);
  Future<bool> setDouble(String key, double value) =>
      _prefs.setDouble('$_prefix$key', value);
  Future<bool> setBool(String key, bool value) =>
      _prefs.setBool('$_prefix$key', value);
  Future<bool> remove(String key) => _prefs.remove('$_prefix$key');

  Future<bool> setValue(String key, Object? value) => switch (value) {
        String value => setString(key, value),
        bool value => setBool(key, value),
        int value => setInt(key, value),
        double value => setDouble(key, value),
        null => remove(key),
        _ => throw const FormatException('Invalid setting value'),
      };

  static Future<void> importLegacy(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString('langbat.legacySettingsOwner');
    if (owner != null && owner != uid) return;
    if (!await prefs.setString('langbat.legacySettingsOwner', uid)) {
      throw StateError('기존 설정의 계정 연결을 저장하지 못했습니다.');
    }
    final target = StudyPreferences._(prefs, uid);
    for (final key in prefs.getKeys()) {
      if (!isSynced(key) &&
          !key.startsWith('flashcardStudyProgress.') &&
          !key.startsWith('photoTts') &&
          !key.endsWith('VoiceName') &&
          !key.endsWith('VoiceLocale')) continue;
      if (target.get(key) == null &&
          !await target.setValue(key, prefs.get(key))) {
        throw StateError('설정을 가져오지 못했습니다.');
      }
    }
  }
}

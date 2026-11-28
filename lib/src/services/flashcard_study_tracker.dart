import 'package:flutter/foundation.dart';

import '../repos/study_repository.dart';

class FlashcardStudyTracker {
  FlashcardStudyTracker({
    required this.cardCount,
    required this.persist,
    DateTime Function()? now,
    Duration Function()? elapsed,
  })  : _now = now ?? DateTime.now,
        _elapsed = elapsed ?? _startClock();

  final int cardCount;
  final Future<void> Function(List<FlashcardStudyDelta> days) persist;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  final _days = <String, FlashcardStudyDelta>{};
  Future<void> _writes = Future.value();
  ({int token, DateTime start, Duration tick})? _activity;
  int _token = 0;
  int _nextCard = 0;

  static Duration Function() _startClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  int beginActivity() {
    pause();
    final token = ++_token;
    _activity = (token: token, start: _now(), tick: _elapsed());
    return token;
  }

  void finishActivity(int token) {
    if (_activity?.token == token) pause();
  }

  void pause() {
    final activity = _activity;
    if (activity == null) return;
    _activity = null;
    final end = activity.start.add(_elapsed() - activity.tick);
    var cursor = activity.start;
    while (cursor.isBefore(end)) {
      final midnight = DateTime(cursor.year, cursor.month, cursor.day + 1);
      final boundary = midnight.isBefore(end) ? midnight : end;
      _add(studyDayKey(cursor), activeTime: boundary.difference(cursor));
      cursor = boundary;
    }
  }

  void resetPass() => _nextCard = 0;

  int get nextCard => _nextCard;

  void restorePass(int nextCard) {
    _nextCard = nextCard >= 0 && nextCard < cardCount ? nextCard : 0;
  }

  bool finishCard(int index, {required bool listened}) {
    if (!listened || (index != 0 && index != _nextCard)) {
      resetPass();
      return false;
    }
    _nextCard = index + 1;
    if (_nextCard == cardCount) {
      _add(studyDayKey(_now()), completedPasses: 1);
      resetPass();
      return true;
    }
    return false;
  }

  void _add(
    String day, {
    Duration activeTime = Duration.zero,
    int completedPasses = 0,
  }) {
    final previous = _days[day];
    _days[day] = (
      day: day,
      activeTime: (previous?.activeTime ?? Duration.zero) + activeTime,
      completedPasses: (previous?.completedPasses ?? 0) + completedPasses,
    );
  }

  Future<void> flush() => _writes = _writes.then((_) async {
        final ready = _days.values
            .where((day) =>
                day.completedPasses > 0 || day.activeTime.inMilliseconds > 0)
            .toList();
        if (ready.isEmpty) return;
        for (final day in ready) {
          _days.remove(day.day);
        }
        try {
          await persist(ready);
        } catch (error) {
          for (final day in ready) {
            _add(day.day,
                activeTime: day.activeTime,
                completedPasses: day.completedPasses);
          }
          debugPrint('Failed to store flashcard study activity: $error');
        }
      });
}

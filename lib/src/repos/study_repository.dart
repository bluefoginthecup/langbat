import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';

typedef FlashcardStudyDelta = ({
  String day,
  int completedPasses,
  Duration activeTime,
});

String studyDayKey(DateTime localDate) =>
    localDate.toIso8601String().substring(0, 10);

class StudyRepository {
  StudyRepository({AppDatabase? db}) : db = db ?? AppDatabase();

  final AppDatabase db;
  static const _uuid = Uuid();

  Stream<List<FlashcardStudyDay>> watchFlashcardStudyMonth(DateTime month) {
    final start = studyDayKey(DateTime(month.year, month.month));
    final end = studyDayKey(DateTime(month.year, month.month + 1));
    final query = db.select(db.flashcardStudyDays)
      ..where((row) =>
          row.day.isBiggerOrEqualValue(start) & row.day.isSmallerThanValue(end))
      ..orderBy([(row) => OrderingTerm.asc(row.setTitle)]);
    return query.watch();
  }

  Future<void> recordFlashcardStudy({
    required String setId,
    required String setTitle,
    required List<FlashcardStudyDelta> days,
  }) =>
      db.transaction(() async {
        final table = db.flashcardStudyDays;
        for (final day in days) {
          await db.customStatement(
            'INSERT INTO flashcard_study_events VALUES (?, ?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              day.day,
              setId,
              setTitle,
              day.completedPasses,
              day.activeTime.inMilliseconds,
            ],
          );
          final previous = await (db.select(table)
                ..where(
                    (row) => row.day.equals(day.day) & row.setId.equals(setId)))
              .getSingleOrNull();
          await db.into(table).insertOnConflictUpdate(
                FlashcardStudyDaysCompanion.insert(
                  day: day.day,
                  setId: setId,
                  setTitle: setTitle,
                  completedPasses: Value(
                      (previous?.completedPasses ?? 0) + day.completedPasses),
                  activeMilliseconds: Value(
                      (previous?.activeMilliseconds ?? 0) +
                          day.activeTime.inMilliseconds),
                ),
              );
        }
      });

  Future<void> addPointLog({
    required int amount,
    required String type,
    String description = '',
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final id = _uuid.v4();
    await db.transaction(() async {
      await db.into(db.pointLogs).insert(
            PointLogsCompanion.insert(
              id: id,
              amount: amount,
              type: type,
              description: Value(description),
              createdAt: now,
            ),
          );
      if (type == '플래시카드 학습' && amount > 0) {
        await db.customStatement(
          'INSERT INTO sync_point_awards VALUES (?, ?, ?)',
          [id, amount, description],
        );
      }
    });
  }

  Future<int> totalPoints() async {
    final amount = db.pointLogs.amount.sum();
    final query = db.selectOnly(db.pointLogs)..addColumns([amount]);
    final row = await query.getSingle();
    return row.read(amount) ?? 0;
  }

  Future<String> startSession({String? setId}) async {
    final id = _uuid.v4();
    await db.into(db.studySessions).insert(
          StudySessionsCompanion.insert(
            id: id,
            setId: Value(setId),
            startedAt: DateTime.now().toUtc().toIso8601String(),
          ),
        );
    return id;
  }

  Future<void> finishSession({
    required String sessionId,
    required int cardsSeen,
    required int pointsEarned,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await (db.update(db.studySessions)
          ..where((tbl) => tbl.id.equals(sessionId)))
        .write(
      StudySessionsCompanion(
        endedAt: Value(now),
        cardsSeen: Value(cardsSeen),
        pointsEarned: Value(pointsEarned),
      ),
    );
  }
}

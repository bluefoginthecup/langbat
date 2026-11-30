import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../services/app_path_service.dart';

part 'app_database.g.dart';

class Terms extends Table {
  TextColumn get id => text()();
  TextColumn get type => text()(); // word | verb | sentence
  TextColumn get frontText => text()();
  TextColumn get backText => text().withDefault(const Constant(''))();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get frontLanguage => text().withDefault(const Constant('es-ES'))();
  TextColumn get backLanguage => text().withDefault(const Constant('ko-KR'))();
  TextColumn get imagePath => text().nullable()();
  TextColumn get audioFrontPath => text().nullable()();
  TextColumn get audioBackPath => text().nullable()();
  TextColumn get tagsJson => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  List<Index> get indexes => [
        Index('idx_terms_type', 'type'),
        Index('idx_terms_front_text', 'frontText'),
        Index('idx_terms_deleted_at', 'deletedAt'),
      ];
}

class FlashcardSets extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  List<Index> get indexes => [
        Index('idx_flashcard_sets_created_at', 'createdAt'),
        Index('idx_flashcard_sets_deleted_at', 'deletedAt'),
      ];
}

class FlashcardSetItems extends Table {
  TextColumn get id => text()();
  TextColumn get setId =>
      text().references(FlashcardSets, #id, onDelete: KeyAction.cascade)();
  TextColumn get termId =>
      text().references(Terms, #id, onDelete: KeyAction.cascade)();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};

  List<Index> get indexes => [
        Index('idx_flashcard_set_items_set_id', 'setId'),
        Index('idx_flashcard_set_items_term_id', 'termId'),
      ];
}

class StudySessions extends Table {
  TextColumn get id => text()();
  TextColumn get setId => text().nullable()();
  TextColumn get startedAt => text()();
  TextColumn get endedAt => text().nullable()();
  IntColumn get cardsSeen => integer().withDefault(const Constant(0))();
  IntColumn get pointsEarned => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

class StudyEvents extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(StudySessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get termId => text().nullable()();
  TextColumn get result => text().withDefault(const Constant('seen'))();
  TextColumn get shownAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

class FlashcardStudyDays extends Table {
  TextColumn get day => text()();
  TextColumn get setId => text()();
  TextColumn get setTitle => text()();
  IntColumn get completedPasses => integer().withDefault(const Constant(0))();
  IntColumn get activeMilliseconds =>
      integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {day, setId};
}

class PointLogs extends Table {
  TextColumn get id => text()();
  IntColumn get amount => integer()();
  TextColumn get type => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

class GardenCells extends Table {
  TextColumn get id => text()();
  IntColumn get row => integer()();
  IntColumn get col => integer()();
  TextColumn get itemType => text()();
  IntColumn get growth => integer().withDefault(const Constant(0))();
  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

class InventoryItems extends Table {
  TextColumn get itemType => text()();
  IntColumn get count => integer().withDefault(const Constant(0))();
  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {itemType};
}

class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {key};
}

class MediaFiles extends Table {
  TextColumn get id => text()();
  TextColumn get ownerType => text()();
  TextColumn get ownerId => text()();
  TextColumn get role => text()(); // image | audio_front | audio_back
  TextColumn get relativePath => text()();
  IntColumn get sizeBytes => integer().withDefault(const Constant(0))();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    Terms,
    FlashcardSets,
    FlashcardSetItems,
    StudySessions,
    StudyEvents,
    FlashcardStudyDays,
    PointLogs,
    GardenCells,
    InventoryItems,
    AppSettings,
    MediaFiles,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase._(AppPathService paths) : super(_openConnection(paths));
  AppDatabase.forTesting(QueryExecutor executor) : super(executor);

  static AppDatabase? _instance;

  static AppDatabase get instance =>
      _instance ??= AppDatabase._(const AppPathService().pinned);

  static Future<void> switchUser(String? uid) async {
    if (uid == AppPathService.activeUserId) return;
    final previous = _instance;
    _instance = null;
    AppPathService.setActiveUserId(uid);
    await previous?.close();
  }

  factory AppDatabase() => instance;

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (migrator, from, to) async {
          if (from < 2) await migrator.createTable(flashcardStudyDays);
        },
        beforeOpen: (_) async {
          final history = await customSelect(
            "SELECT name FROM sqlite_master WHERE name = 'flashcard_study_history'",
          ).getSingleOrNull();
          if (history == null) {
            await transaction(() async {
              await customStatement('''
                CREATE TABLE flashcard_study_history (
                  id TEXT PRIMARY KEY, day TEXT NOT NULL, set_id TEXT NOT NULL,
                  set_title TEXT NOT NULL, completed_passes INTEGER NOT NULL,
                  active_milliseconds INTEGER NOT NULL
                )
              ''');
              await customStatement('''
                INSERT INTO flashcard_study_history
                SELECT day || ':' || set_id, day, set_id, set_title,
                  completed_passes, active_milliseconds FROM flashcard_study_days
              ''');
            });
          }
          await customStatement('''
            CREATE TABLE IF NOT EXISTS flashcard_study_events (
              id TEXT PRIMARY KEY, day TEXT NOT NULL, set_id TEXT NOT NULL,
              set_title TEXT NOT NULL, completed_passes INTEGER NOT NULL,
              active_milliseconds INTEGER NOT NULL
            )
          ''');
          await customStatement('''
            CREATE TABLE IF NOT EXISTS sync_point_awards (
              id TEXT PRIMARY KEY, amount INTEGER NOT NULL,
              description TEXT NOT NULL
            )
          ''');
        },
      );
}

LazyDatabase _openConnection(AppPathService paths) {
  return LazyDatabase(() async {
    final file = await paths.databaseFile();
    final parent = file.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    return NativeDatabase(File(file.path));
  });
}

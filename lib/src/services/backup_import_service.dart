import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import 'app_path_service.dart';
import 'backup_hash_service.dart';
import 'cloud_backup_service.dart';
import 'full_backup_service.dart';

const _mediaRoots = [
  AppPathService.termImagesRelativeRoot,
  AppPathService.generatedAudioRelativeRoot,
];

typedef BackupContents = ({int terms, int sets, int history});
typedef BackupSelection = ({bool terms, bool sets, bool history});

class BackupImportService {
  const BackupImportService({
    required this.cloud,
    required this.db,
    this.paths,
  });

  final CloudBackupService cloud;
  final AppDatabase db;
  final AppPathService? paths;

  Future<bool> import(
    CloudBackupEntry backup, {
    required Future<BackupSelection?> Function(BackupContents contents) confirm,
  }) async {
    final work = await Directory.systemTemp.createTemp('langbat_restore_');
    final paths = this.paths ?? AppPathService.forUser(backup.uid);
    try {
      final zip = File(p.join(work.path, 'backup.zip'));
      await cloud.download(backup, zip);
      final args = (work.path, backup.id, backup.hash, db.schemaVersion);
      final contents = await Isolate.run(() => _verify(args));
      _checkAccount(backup.uid);
      final selection = await confirm(contents);
      if (selection == null ||
          (!selection.terms && !selection.sets && !selection.history)) {
        return false;
      }
      _checkAccount(backup.uid);
      await _copyLearningData(work, paths, backup.uid, selection);
      return true;
    } finally {
      await work.delete(recursive: true);
    }
  }

  void _checkAccount(String uid) {
    if (cloud.authService.uid != uid || AppPathService.activeUserId != uid) {
      throw const CloudBackupException('로그인 계정이 변경됐습니다.');
    }
  }

  Future<void> _copyLearningData(Directory work, AppPathService paths,
      String uid, BackupSelection selection) async {
    final source = sqlite.sqlite3
        .open(p.join(work.path, 'langbat.db'), mode: sqlite.OpenMode.readOnly);
    final copiedFiles = <File>[];
    final termIds = <String, String>{};
    final setIds = <String, String>{};
    const uuid = Uuid();
    try {
      final setRows = selection.sets
          ? source
              .select('SELECT * FROM flashcard_sets WHERE deleted_at IS NULL')
              .toList()
          : <sqlite.Row>[];
      final validSets = setRows.map((row) => row['id']).toSet();
      final members = selection.sets
          ? source
              .select('SELECT * FROM flashcard_set_items')
              .where((row) => validSets.contains(row['set_id']))
              .toList()
          : <sqlite.Row>[];
      final requiredTerms = members.map((row) => row['term_id']).toSet();
      final importedTerms = <Map<String, dynamic>>[];
      for (final row
          in source.select('SELECT * FROM terms WHERE deleted_at IS NULL')) {
        if (!selection.terms && !requiredTerms.contains(row['id'])) continue;
        final newId = uuid.v4();
        final oldId = row['id'] as String;
        termIds[oldId] = newId;
        final values = <String, dynamic>{...row, 'id': newId};
        final copiedPaths = <String, String>{};
        for (final root in _mediaRoots) {
          if (!_safeName(oldId) || oldId.contains('/')) continue;
          final sourceDir = Directory(p.join(work.path, root, oldId));
          if (!await sourceDir.exists()) continue;
          await for (final file
              in sourceDir.list(recursive: true, followLinks: false)) {
            if (file is! File) continue;
            final suffix = p.split(p.relative(file.path, from: sourceDir.path));
            final oldPath = p.posix.joinAll([root, oldId, ...suffix]);
            final newPath = p.posix.joinAll([root, newId, ...suffix]);
            final destination = await paths.resolveAppFile(newPath);
            await destination.parent.create(recursive: true);
            await file.copy(destination.path);
            copiedFiles.add(destination);
            copiedPaths[oldPath] = newPath;
          }
        }
        for (final column in [
          'image_path',
          'audio_front_path',
          'audio_back_path'
        ]) {
          final old = row[column] as String?;
          if (old == null || old.isEmpty) continue;
          final normalized = _relativeMediaPath(old);
          if (normalized == null) {
            values[column] = null;
          } else if (copiedPaths.containsKey(normalized)) {
            values[column] = copiedPaths[normalized];
          } else {
            final parts = normalized.split('/');
            final sourceFile = File(p.joinAll([work.path, ...parts]));
            if (!await sourceFile.exists()) {
              values[column] = null;
              continue;
            }
            final newPath =
                p.posix.join(parts.first, newId, '${column}_${parts.last}');
            final destination = await paths.resolveAppFile(newPath);
            await destination.parent.create(recursive: true);
            await sourceFile.copy(destination.path);
            copiedFiles.add(destination);
            values[column] = newPath;
          }
        }
        importedTerms.add(values);
      }
      _checkAccount(uid);
      await db.transaction(() async {
        for (final row in importedTerms) {
          await _insert('terms', row, {db.terms});
        }
        for (final row in setRows) {
          final id = uuid.v4();
          setIds[row['id'] as String] = id;
          await _insert(
              'flashcard_sets', {...row, 'id': id}, {db.flashcardSets});
        }
        for (final row in members) {
          final term = termIds[row['term_id']];
          final set = setIds[row['set_id']];
          if (term == null || set == null) continue;
          await _insert(
              'flashcard_set_items',
              {...row, 'id': uuid.v4(), 'set_id': set, 'term_id': term},
              {db.flashcardSetItems});
        }
        if (selection.history) await _copyHistory(source);
        _checkAccount(uid);
      });
    } catch (_) {
      for (final file in copiedFiles) {
        if (await file.exists()) await file.delete();
      }
      rethrow;
    } finally {
      source.dispose();
    }
  }

  Future<void> _copyHistory(sqlite.Database source) async {
    final hasHistory = _hasTable(source, 'flashcard_study_history');
    final hasEvents = _hasTable(source, 'flashcard_study_events');
    if (!hasHistory && !_hasTable(source, 'flashcard_study_days')) return;
    final baseline = source.select(hasHistory
        ? 'SELECT * FROM flashcard_study_history'
        : "SELECT day || ':' || set_id AS id, * FROM flashcard_study_days");
    for (final row in baseline) {
      if (!hasHistory) {
        final existing = await (db.select(db.flashcardStudyDays)
              ..where((item) =>
                  item.day.equals(row['day'] as String) &
                  item.setId.equals(row['set_id'] as String)))
            .getSingleOrNull();
        if (existing != null) continue;
      }
      await _copyStudyRecord('flashcard_study_history', row);
    }
    if (hasEvents) {
      for (final row in source.select('SELECT * FROM flashcard_study_events')) {
        await _copyStudyRecord('flashcard_study_events', row);
      }
    }
  }

  Future<void> _copyStudyRecord(String table, sqlite.Row row) async {
    final values = [
      for (final column in [
        'day',
        'set_id',
        'set_title',
        'completed_passes',
        'active_milliseconds'
      ])
        Variable(row[column]),
    ];
    final written = await db.customUpdate(
      'INSERT OR IGNORE INTO $table '
      '(id, day, set_id, set_title, completed_passes, active_milliseconds) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      variables: [Variable(row['id']), ...values],
    );
    if (written == 0) return;
    await db.customUpdate(
        '''
      INSERT INTO flashcard_study_days
        (day, set_id, set_title, completed_passes, active_milliseconds)
      VALUES (?, ?, ?, ?, ?) ON CONFLICT(day, set_id) DO UPDATE SET
        completed_passes = completed_passes + excluded.completed_passes,
        active_milliseconds = active_milliseconds + excluded.active_milliseconds
      ''',
        variables: values,
        updates: {db.flashcardStudyDays});
  }

  Future<void> _insert(
    String table,
    Map<String, dynamic> row,
    Set<TableInfo> updates,
  ) async {
    final columns = updates.single.columnsByName.keys;
    await db.customInsert(
      'INSERT INTO $table (${columns.join(', ')}) '
      'VALUES (${List.filled(columns.length, '?').join(', ')})',
      variables: [for (final column in columns) Variable(row[column])],
      updates: updates,
    );
  }
}

String? _relativeMediaPath(String path) {
  final parts = path.replaceAll('\\', '/').split('/');
  final index = parts.indexWhere(_mediaRoots.contains);
  if (index == -1 || index == parts.length - 1) return null;
  final relative = parts.skip(index).join('/');
  return _safeName(relative) ? relative : null;
}

bool _safeName(String path) =>
    !path.contains(RegExp(r'[\\:\x00]')) &&
    path
        .split('/')
        .every((part) => part.isNotEmpty && part != '.' && part != '..');

bool _hasTable(sqlite.Database db, String table) => db.select(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
    [table]).isNotEmpty;

Future<BackupContents> _verify((String, String, String, int) args) async {
  final (work, id, expectedHash, supportedSchema) = args;
  final input = InputFileStream(p.join(work, 'backup.zip'));
  const hashes = BackupHashService();
  try {
    final archive = ZipDecoder().decodeStream(input);
    final entry = archive.find('manifest.json');
    if (entry == null ||
        !entry.isFile ||
        entry.isSymbolicLink ||
        entry.size > 20 * 1024 * 1024) {
      throw const FormatException('백업 목록 정보가 올바르지 않아요.');
    }
    final manifest =
        jsonDecode(utf8.decode(entry.content)) as Map<String, dynamic>;
    final schema = manifest['dbSchemaVersion'];
    final content = {
      for (final key in ['database', 'termImages', 'generatedAudio'])
        key: manifest[key],
    };
    if (manifest['app'] != 'langbat' ||
        manifest['backupId'] != id ||
        manifest['backupFormatVersion'] !=
            FullBackupService.backupFormatVersion ||
        schema is! int ||
        schema < 1 ||
        schema > supportedSchema ||
        manifest['contentHash'] != expectedHash ||
        hashes.hashManifestContent(content) != expectedHash) {
      throw const FormatException('지원하지 않거나 손상된 백업이에요.');
    }
    final files = <String>{};
    var total = 0;
    for (final (records, root) in [
      ([content['database']], null),
      (content['termImages'] as List, _mediaRoots[0]),
      (content['generatedAudio'] as List, _mediaRoots[1]),
    ]) {
      for (final record in records.cast<Map<String, dynamic>>()) {
        final name = record['relativePath'] as String;
        if (!_safeName(name) ||
            !files.add(name) ||
            (root == null
                ? name != 'langbat.db'
                : !name.startsWith('$root/'))) {
          throw const FormatException('백업 파일 경로가 올바르지 않아요.');
        }
        final item = archive.find(name);
        if (item == null ||
            !item.isFile ||
            item.isSymbolicLink ||
            item.size != record['sizeBytes']) {
          throw const FormatException('백업 파일이 누락되거나 손상됐어요.');
        }
        final target = File(p.joinAll([work, ...name.split('/')]));
        await target.parent.create(recursive: true);
        final output = OutputFileStream(target.path);
        try {
          item.writeContent(output);
        } finally {
          await output.close();
        }
        final actual = await hashes.hashFile(file: target, relativePath: name);
        if (actual.sha256 != record['sha256'] ||
            actual.sizeBytes != item.size) {
          throw const FormatException('백업 파일 검증에 실패했어요.');
        }
        total += actual.sizeBytes;
      }
    }
    if (total != manifest['totalSizeBytes'])
      throw const FormatException('백업 크기가 달라요.');
    final db = sqlite.sqlite3
        .open(p.join(work, 'langbat.db'), mode: sqlite.OpenMode.readOnly);
    try {
      if (db.userVersion != schema ||
          db.select('PRAGMA quick_check').single.values.first != 'ok') {
        throw const FormatException('백업 데이터베이스가 손상됐어요.');
      }
      return (
        terms: db
            .select('SELECT COUNT(*) FROM terms WHERE deleted_at IS NULL')
            .single
            .values
            .first as int,
        sets: db
            .select(
                'SELECT COUNT(*) FROM flashcard_sets WHERE deleted_at IS NULL')
            .single
            .values
            .first as int,
        history: _hasTable(db, 'flashcard_study_days')
            ? db
                .select('SELECT COUNT(*) FROM flashcard_study_days')
                .single
                .values
                .first as int
            : 0,
      );
    } finally {
      db.dispose();
    }
  } finally {
    await input.close();
  }
}

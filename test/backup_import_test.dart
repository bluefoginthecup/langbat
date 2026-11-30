import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:langbat/src/db/app_database.dart';
import 'package:langbat/src/repos/study_repository.dart';
import 'package:langbat/src/services/app_path_service.dart';
import 'package:langbat/src/services/auth_service.dart';
import 'package:langbat/src/services/backup_hash_service.dart';
import 'package:langbat/src/services/backup_import_service.dart';
import 'package:langbat/src/services/cloud_backup_service.dart';
import 'package:path/path.dart' as p;

class _Auth implements AuthService {
  @override
  String get uid => 'owner';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Source extends CloudBackupService {
  _Source(this.zip) : super(authService: _Auth());
  final File zip;

  @override
  Future<void> download(CloudBackupEntry backup, File destination) async {
    await zip.copy(destination.path);
  }
}

class _Paths extends AppPathService {
  _Paths(this.root);
  final Directory root;
  @override
  Future<Directory> userSupportDirectory({bool create = true}) async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the verified ZIP adds copies without deleting existing learning data',
      () async {
    final working =
        await Directory.systemTemp.createTemp('langbat_backup_test_');
    addTearDown(() => working.delete(recursive: true));
    AppPathService.setActiveUserId('owner');
    addTearDown(() => AppPathService.setActiveUserId(null));
    final source = AppDatabase.forTesting(NativeDatabase.memory());
    const stamp = '2026-11-30T01:00:00Z';
    await source.into(source.terms).insert(TermsCompanion.insert(
          id: 'original',
          type: 'word',
          frontText: 'hola',
          createdAt: stamp,
          updatedAt: stamp,
        ));
    await StudyRepository(db: source).recordFlashcardStudy(
      setId: 'archive-set',
      setTitle: '보관된 세트',
      days: [
        (
          day: '2026-11-30',
          completedPasses: 1,
          activeTime: const Duration(minutes: 2)
        )
      ],
    );
    final rawDb = File(p.join(working.path, 'langbat.db'));
    final schema = source.schemaVersion;
    await source
        .customStatement("VACUUM INTO '${rawDb.path.replaceAll("'", "''")}'");
    await source.close();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.into(db.terms).insert(TermsCompanion.insert(
          id: 'existing',
          type: 'word',
          frontText: 'gracias',
          createdAt: stamp,
          updatedAt: stamp,
        ));
    const id = 'backup1';
    const hashes = BackupHashService();
    final fileHash =
        await hashes.hashFile(file: rawDb, relativePath: 'langbat.db');
    final content = {
      'database': fileHash.toJson(),
      'termImages': [],
      'generatedAudio': []
    };
    final hash = hashes.hashManifestContent(content);
    final manifest = await File(p.join(working.path, 'manifest.json'))
        .writeAsString(jsonEncode({
      'app': 'langbat',
      'backupId': id,
      'backupFormatVersion': 1,
      'dbSchemaVersion': schema,
      'contentHash': hash,
      'totalSizeBytes': fileHash.sizeBytes,
      ...content,
    }));
    final zip = File(p.join(working.path, 'backup.zip'));
    final encoder = ZipFileEncoder()..create(zip.path);
    await encoder.addFile(rawDb, 'langbat.db');
    await encoder.addFile(manifest, 'manifest.json');
    await encoder.close();
    final importer = BackupImportService(
        cloud: _Source(zip), db: db, paths: _Paths(working));
    final entry = CloudBackupEntry(
        uid: 'owner', id: id, path: '', createdAt: DateTime.now(), hash: hash);
    expect(
        await importer.import(entry, confirm: (contents) async {
          expect(contents.terms, 1);
          expect(contents.sets, 0);
          expect(contents.history, 1);
          return null;
        }),
        isFalse);
    expect(await db.select(db.terms).get(), hasLength(1));
    expect(
        await importer.import(entry,
            confirm: (_) async => (terms: true, sets: false, history: true)),
        isTrue);
    final rows = await db.select(db.terms).get();
    expect(
        rows.map((row) => row.frontText), unorderedEquals(['hola', 'gracias']));
    expect(rows.any((row) => row.id == 'original'), isFalse);
    expect(
        await importer.import(entry,
            confirm: (_) async => (terms: false, sets: false, history: true)),
        isTrue);
    expect((await db.select(db.flashcardStudyDays).getSingle()).completedPasses,
        1);
  });
}

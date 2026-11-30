import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';
import 'app_path_service.dart';
import 'study_preferences.dart';
import 'sync_device_service.dart';

typedef SyncRow = Map<String, dynamic>;

class AccountSyncService {
  AccountSyncService({
    required this.db,
    required this.uid,
    SyncDeviceService? device,
    AppPathService? paths,
  })  : device = device ?? SyncDeviceService(uid),
        _paths = paths ?? AppPathService.forUser(uid);

  final AppDatabase db;
  static AccountSyncService? current;
  final String uid;
  final SyncDeviceService device;
  final AppPathService _paths;
  final _assetHashes = <String, ({DateTime modified, int size, String hash})>{};
  final status = ValueNotifier<String>('동기화 대기 중');
  final preferenceRevision = ValueNotifier<int>(0);
  Timer? _timer;
  Future<void>? _running;
  bool _closed = false;
  bool _prepared = false;
  int _pauses = 0;
  static const _uuid = Uuid();
  static const _keys = {
    'assets': 'path',
    'terms': 'id',
    'flashcard_sets': 'id',
    'flashcard_set_items': 'id',
    'set_order': 'id',
    'study_sessions': 'id',
    'study_events': 'id',
    'flashcard_study_events': 'id',
    'flashcard_study_history': 'id',
    'point_logs': 'id',
    'app_settings': 'key',
    'media_files': 'id',
    'preferences': 'key',
  };

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 20), (_) => sync());
    unawaited(sync());
  }

  void stop() {
    _closed = true;
    _timer?.cancel();
  }

  Future<void> sync() {
    if (_closed || _pauses != 0) return Future.value();
    return _running ??= _synchronize().whenComplete(() => _running = null);
  }

  Future<T> whilePaused<T>(Future<T> Function() work) async {
    _pauses++;
    try {
      await _running;
      return await work();
    } finally {
      _pauses--;
      unawaited(sync());
    }
  }

  Future<void> _synchronize() async {
    try {
      final identity = await device.credentials();
      if (_closed) return;
      if (identity == null) {
        status.value = '이 기기를 연결하면 동기화가 시작돼요.';
        return;
      }
      await _prepareDatabase();
      status.value = '동기화 중';
      final prefs = await StudyPreferences.getInstance(uid: uid);
      await _pull(prefs);
      for (final table in _keys.keys) {
        if (_closed) return;
        await _pushTable(table, prefs);
      }
      await _sendPointAwards();
      await _pull(prefs);
      if (_closed) return;
      await device.request('finish');
      final pendingConflicts = await db
          .customSelect('SELECT COUNT(*) AS count FROM sync_conflicts')
          .getSingle();
      if (!_closed) {
        final count = pendingConflicts.read<int>('count');
        status.value = count == 0 ? '동기화 완료' : '확인이 필요한 변경 ${count}건';
      }
    } catch (error) {
      if (!_closed)
        status.value = error is SyncException
            ? error.toString()
            : '동기화를 완료하지 못했어요. 다시 시도합니다.';
    }
  }

  Future<void> _prepareDatabase() async {
    if (_prepared) return;
    await db.transaction(() async {
      await db.customStatement('''
        CREATE TABLE IF NOT EXISTS sync_baseline (
          table_name TEXT NOT NULL, row_key TEXT NOT NULL,
          value TEXT, revision INTEGER NOT NULL,
          PRIMARY KEY (table_name, row_key)
        )
      ''');
      await db.customStatement('''
        CREATE TABLE IF NOT EXISTS sync_outbox (
          table_name TEXT NOT NULL, row_key TEXT NOT NULL,
          change_json TEXT NOT NULL, PRIMARY KEY (table_name, row_key)
        )
      ''');
      await db.customStatement('''
        CREATE TABLE IF NOT EXISTS sync_checkpoint (
          id INTEGER PRIMARY KEY CHECK (id = 1), revision INTEGER NOT NULL
        )
      ''');
      await db.customStatement('''
        CREATE TABLE IF NOT EXISTS sync_conflicts (
          revision INTEGER PRIMARY KEY, table_name TEXT NOT NULL,
          row_key TEXT NOT NULL, details TEXT NOT NULL
        )
      ''');
    });
    _prepared = true;
  }

  Future<List<SyncRow>> conflicts() async {
    await _prepareDatabase();
    return (await db
            .customSelect(
              'SELECT * FROM sync_conflicts ORDER BY revision DESC',
            )
            .get())
        .map((row) => row.data)
        .toList();
  }

  Future<void> resolve(SyncRow conflict, {required bool keepLocal}) async {
    final prefs = await StudyPreferences.getInstance(uid: uid);
    final table = conflict['table_name'] as String;
    final key = conflict['row_key'] as String;
    final details = jsonDecode(conflict['details'] as String) as SyncRow;
    await db.transaction(() async {
      final baseline = await _baseline(table, key);
      final current = await _readRow(table, key, prefs);
      if (!mapEquals(_decode(baseline?['value']), current)) {
        throw StateError('이 항목을 먼저 동기화해 주세요.');
      }
      final selected = details[keepLocal ? 'local' : 'remote'] as SyncRow?;
      final other = details[keepLocal ? 'remote' : 'local'] as SyncRow?;
      final base = details['base'] as SyncRow?;
      final value = selected == null || other == null || current == null
          ? selected
          : <String, dynamic>{
              ...current,
              for (final field in selected.keys)
                if (selected[field] != base?[field] &&
                    other[field] != base?[field])
                  field: selected[field],
            };
      if (value != null &&
          selected != null &&
          (selected['deleted_at'] != null || other?['deleted_at'] != null)) {
        value['deleted_at'] = selected['deleted_at'];
      }
      await _writeRow(table, key, value, prefs);
      await db.customStatement('DELETE FROM sync_conflicts WHERE revision = ?',
          [conflict['revision']]);
    });
    await sync();
  }

  Future<void> _pull(StudyPreferences prefs) async {
    while (!_closed) {
      final checkpoint = await db
          .customSelect(
            'SELECT revision FROM sync_checkpoint WHERE id = 1',
          )
          .getSingleOrNull();
      final response = await device.request('pull', {
        'cursor': checkpoint?.read<int>('revision') ?? 0,
      });
      final events = (response['events'] as List).cast<SyncRow>();
      for (final event in events) {
        if (_closed) return;
        await db.transaction(() async {
          await _apply(event, prefs);
          await db.customStatement(
            'INSERT OR REPLACE INTO sync_checkpoint VALUES (1, ?)',
            [event['revision']],
          );
        });
      }
      if (events.length < 100) return;
    }
  }

  Future<void> _pushTable(String table, StudyPreferences prefs) async {
    final rowKeys = <String>{
      if (table == 'preferences')
        ...prefs.getKeys().where(StudyPreferences.isSynced)
      else if (table == 'assets')
        ...await _listAssets()
      else
        ...((await db
                .customSelect(
                  'SELECT ${_keys[table]} AS id FROM ${table == 'set_order' ? 'flashcard_sets' : table}',
                )
                .get())
            .map((row) => row.read<String>('id'))),
      ...((await db.customSelect(
        'SELECT row_key FROM sync_baseline WHERE table_name = ? AND value IS NOT NULL '
        'UNION SELECT row_key FROM sync_outbox WHERE table_name = ?',
        variables: [Variable(table), Variable(table)],
      ).get())
          .map((row) => row.read<String>('row_key'))),
    };
    final batch = <SyncRow>[];
    var bytes = 0;
    for (final key in rowKeys) {
      if (_closed) return;
      final change = await db.transaction(() async {
        final pending = await _pending(table, key);
        if (pending != null) return pending;
        final baseline = _decode((await _baseline(table, key))?['value']);
        final local = await _readRow(table, key, prefs);
        if (mapEquals(baseline, local)) return null;
        return _queue(table, key, baseline, local);
      });
      if (change == null || _closed) continue;
      if (table == 'assets' && change['value'] != null) {
        final value = change['value'] as SyncRow;
        if (!await _uploadAsset(key, value['sha256'] as String)) {
          await db.customStatement(
            'DELETE FROM sync_outbox WHERE table_name = ? AND row_key = ?',
            [table, key],
          );
          continue;
        }
      }
      final changeBytes = utf8.encode(jsonEncode(change)).length + 1;
      if (batch.isNotEmpty &&
          (batch.length == 25 || bytes + changeBytes > 900000)) {
        await _push(batch, prefs);
        bytes = 0;
      }
      batch.add(change);
      bytes += changeBytes;
    }
    if (batch.isNotEmpty && !_closed) await _push(batch, prefs);
  }

  Future<void> _push(List<SyncRow> batch, StudyPreferences prefs) async {
    final response = await device.request('push', {'changes': batch});
    if (_closed) return;
    final events = (response['events'] as List).cast<SyncRow>();
    await db.transaction(() async {
      for (final event in events) {
        await _apply(event, prefs);
      }
    });
    batch.clear();
  }

  Future<void> _apply(SyncRow event, StudyPreferences prefs) async {
    final table = event['table'] as String;
    final key = event['key'] as String;
    if (!_keys.containsKey(table)) throw StateError('Unsupported sync table');
    final revision = event['revision'] as int;
    final baseline = await _baseline(table, key);
    if ((baseline?['revision'] as int? ?? 0) >= revision) return;
    final pending = await _pending(table, key);
    final own = pending != null && pending['id'] == event['opId'];
    final value = event['value'] as SyncRow?;
    final current = await _readRow(table, key, prefs);
    final old = _decode(baseline?['value']);

    if (own) {
      final submitted = pending['value'] as SyncRow?;
      if (mapEquals(current, submitted)) {
        await _writeRow(table, key, value, prefs);
      } else if (current != null && submitted != null && value != null) {
        await _writeRow(
            table,
            key,
            {
              ...value,
              for (final field in current.keys)
                if (current[field] != submitted[field]) field: current[field],
            },
            prefs);
      }
      await db.customStatement(
        'DELETE FROM sync_outbox WHERE table_name = ? AND row_key = ?',
        [table, key],
      );
      if (event['conflict'] != null) {
        await db.customStatement(
            'INSERT OR IGNORE INTO sync_conflicts VALUES (?, ?, ?, ?)',
            [revision, table, key, jsonEncode(event['conflict'])]);
      }
    } else {
      if (pending != null) return;
      final localChanged = table == 'set_order'
          ? _orderChanged(old, current)
          : !mapEquals(current, old);
      if (localChanged && !mapEquals(current, value)) {
        await _queue(table, key, old, current);
        return;
      }
      await _writeRow(table, key, value, prefs);
    }
    await db.customStatement(
      'INSERT OR REPLACE INTO sync_baseline VALUES (?, ?, ?, ?)',
      [table, key, value == null ? null : jsonEncode(value), revision],
    );
  }

  SyncRow? _decode(Object? json) =>
      json == null ? null : jsonDecode(json as String) as SyncRow;

  bool _orderChanged(SyncRow? old, SyncRow? current) {
    if (old == null || current == null) return !mapEquals(old, current);
    final before = (jsonDecode(old['items'] as String) as List).cast<String>();
    final after =
        (jsonDecode(current['items'] as String) as List).cast<String>();
    final common = before.toSet().intersection(after.toSet());
    return !listEquals(before.where(common.contains).toList(),
        after.where(common.contains).toList());
  }

  Future<SyncRow> _queue(
      String table, String key, SyncRow? base, SyncRow? value) async {
    final change = {
      'table': table,
      'key': key,
      'id': _uuid.v4(),
      'base': base,
      'value': value,
    };
    await db.customStatement(
      'INSERT INTO sync_outbox VALUES (?, ?, ?)',
      [table, key, jsonEncode(change)],
    );
    return change;
  }

  Future<SyncRow?> _baseline(String table, String key) async =>
      (await db.customSelect(
        'SELECT * FROM sync_baseline WHERE table_name = ? AND row_key = ?',
        variables: [Variable(table), Variable(key)],
      ).getSingleOrNull())
          ?.data;

  Future<SyncRow?> _pending(String table, String key) async =>
      _decode((await db.customSelect(
        'SELECT change_json FROM sync_outbox WHERE table_name = ? AND row_key = ?',
        variables: [Variable(table), Variable(key)],
      ).getSingleOrNull())
          ?.read<String>('change_json'));

  Future<SyncRow?> _readRow(
      String table, String key, StudyPreferences prefs) async {
    if (table == 'preferences') {
      final value = prefs.get(key);
      return value == null ? null : {'key': key, 'payload': jsonEncode(value)};
    }
    if (table == 'assets') {
      final file = await _asset(key);
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      final previous = _assetHashes[key];
      final hash =
          previous?.modified == stat.modified && previous?.size == stat.size
              ? previous!.hash
              : (await sha256.bind(file.openRead()).first).toString();
      _assetHashes[key] =
          (modified: stat.modified, size: stat.size, hash: hash);
      return {'path': key, 'sha256': hash};
    }
    if (table == 'set_order') {
      final exists = await (db.select(db.flashcardSets)
            ..where((set) => set.id.equals(key)))
          .getSingleOrNull();
      if (exists == null) return null;
      final order = await (db.select(db.flashcardSetItems)
            ..where((item) => item.setId.equals(key))
            ..orderBy([
              (item) => OrderingTerm.asc(item.sortOrder),
              (item) => OrderingTerm.asc(item.id)
            ]))
          .get();
      return {
        'id': key,
        'items': jsonEncode(order.map((item) => item.id).toList())
      };
    }
    final row = (await db.customSelect(
      'SELECT * FROM $table WHERE ${_keys[table]} = ?',
      variables: [Variable(key)],
    ).getSingleOrNull())
        ?.data;
    if (row != null && table == 'flashcard_set_items') {
      return {...row, 'sort_order': 0};
    }
    return row == null ? null : _normalizeMediaPaths(table, row);
  }

  Future<void> _writeRow(
      String table, String key, SyncRow? value, StudyPreferences prefs) async {
    if (value != null) value = _normalizeMediaPaths(table, value);
    if (table == 'preferences') {
      if (!StudyPreferences.isSynced(key))
        throw StateError('Unsupported setting');
      final payload =
          value == null ? null : jsonDecode(value['payload'] as String);
      if (prefs.get(key) != payload) {
        if (!await prefs.setValue(key, payload))
          throw StateError('Setting write failed');
        preferenceRevision.value++;
      }
      return;
    }
    if (table == 'assets') {
      await _restoreAsset(key, value);
      return;
    }
    if (table == 'set_order') {
      if (value == null) return;
      final ordered =
          (jsonDecode(value['items'] as String) as List).cast<String>();
      final existing = await (db.select(db.flashcardSetItems)
            ..where((item) => item.setId.equals(key))
            ..orderBy([
              (item) => OrderingTerm.asc(item.sortOrder),
              (item) => OrderingTerm.asc(item.id)
            ]))
          .get();
      final ids = {for (final item in existing) item.id};
      final combined = {...ordered.where(ids.contains), ...ids}.toList();
      for (var index = 0; index < combined.length; index++) {
        await (db.update(db.flashcardSetItems)
              ..where((item) => item.id.equals(combined[index])))
            .write(FlashcardSetItemsCompanion(sortOrder: Value(index)));
      }
      return;
    }
    final primary = _keys[table]!;
    final info =
        db.allTables.where((item) => item.actualTableName == table).firstOrNull;
    final updates = info == null ? {db.flashcardStudyDays} : {info};
    if (value == null) {
      if (table == 'flashcard_study_events' ||
          table == 'flashcard_study_history') return;
      await db.customUpdate('DELETE FROM $table WHERE $primary = ?',
          variables: [Variable(key)], updates: updates);
      return;
    }
    final columns = info?.columnsByName.keys.toSet() ??
        {
          'id',
          'day',
          'set_id',
          'set_title',
          'completed_passes',
          'active_milliseconds'
        };
    if (!setEquals(columns, value.keys.toSet()) || value[primary] != key) {
      throw StateError('Invalid sync record');
    }
    final variables = [for (final column in columns) Variable(value[column])];
    final parameters = List.filled(columns.length, '?').join(', ');
    if (table == 'flashcard_study_events') {
      final inserted = await db.customUpdate(
        'INSERT OR IGNORE INTO $table (${columns.join(', ')}) VALUES ($parameters)',
        variables: variables,
      );
      if (inserted != 0) {
        await db.customUpdate(
          '''
          INSERT INTO flashcard_study_days
            (day, set_id, set_title, completed_passes, active_milliseconds)
          VALUES (?, ?, ?, ?, ?) ON CONFLICT(day, set_id) DO UPDATE SET
            set_title = excluded.set_title,
            completed_passes = completed_passes + excluded.completed_passes,
            active_milliseconds = active_milliseconds + excluded.active_milliseconds
          ''',
          variables: [
            for (final field in [
              'day',
              'set_id',
              'set_title',
              'completed_passes',
              'active_milliseconds'
            ])
              Variable(value[field]),
          ],
          updates: updates,
        );
      }
      return;
    }
    if (table == 'flashcard_study_history') {
      final previous = await (db.customSelect(
        'SELECT * FROM flashcard_study_history WHERE id = ?',
        variables: [Variable(key)],
      )).getSingleOrNull();
      final counts = ['completed_passes', 'active_milliseconds'];
      await db.customUpdate(
        '''
        INSERT INTO flashcard_study_days
          (day, set_id, set_title, completed_passes, active_milliseconds)
        VALUES (?, ?, ?, ?, ?) ON CONFLICT(day, set_id) DO UPDATE SET
          set_title = excluded.set_title,
          completed_passes = completed_passes + excluded.completed_passes,
          active_milliseconds = active_milliseconds + excluded.active_milliseconds
        ''',
        variables: [
          for (final field in ['day', 'set_id', 'set_title'])
            Variable(value[field]),
          for (final field in counts)
            Variable((value[field] as int) - (previous?.read<int>(field) ?? 0)),
        ],
        updates: updates,
      );
    }
    if (table == 'flashcard_set_items') {
      final order = await db.customSelect(
        'SELECT COALESCE(MAX(sort_order) + 1, 0) AS position '
        'FROM flashcard_set_items WHERE set_id = ?',
        variables: [Variable(value['set_id'] as String)],
      ).getSingle();
      variables[columns.toList().indexOf('sort_order')] =
          Variable(order.read<int>('position'));
    }
    final assignments = columns
        .where((column) =>
            column != primary &&
            (table != 'flashcard_set_items' || column != 'sort_order'))
        .map((column) => '$column = excluded.$column')
        .join(', ');
    await db.customUpdate(
      'INSERT INTO $table (${columns.join(', ')}) VALUES ($parameters) '
      'ON CONFLICT($primary) DO UPDATE SET $assignments',
      variables: variables,
      updates: updates,
    );
  }

  Future<void> _sendPointAwards() async {
    final awards =
        await db.customSelect('SELECT * FROM sync_point_awards').get();
    for (final award in awards) {
      if (_closed) return;
      await device.request('award', {'award': award.data});
      if (_closed) return;
      await db.customStatement('DELETE FROM sync_point_awards WHERE id = ?',
          [award.read<String>('id')]);
    }
  }

  Future<Set<String>> _listAssets() async {
    final root = await _paths.userSupportDirectory();
    final files = <String>{};
    for (final name in [
      AppPathService.termImagesRelativeRoot,
      AppPathService.generatedAudioRelativeRoot
    ]) {
      final folder = Directory(p.join(root.path, name));
      if (!await folder.exists()) continue;
      await for (final item
          in folder.list(recursive: true, followLinks: false)) {
        if (item is File && !item.path.endsWith('.tmp')) {
          files.add(
              p.posix.joinAll(p.split(p.relative(item.path, from: root.path))));
        }
      }
    }
    return files;
  }

  Future<File> _asset(String key) async {
    final parts = key.split('/');
    if (parts.length < 2 ||
        ![
          AppPathService.termImagesRelativeRoot,
          AppPathService.generatedAudioRelativeRoot
        ].contains(parts.first) ||
        parts.any((part) =>
            part.isEmpty ||
            part == '.' ||
            part == '..' ||
            part.contains(RegExp(r'[\\:\x00]')))) {
      throw const FormatException('Invalid asset path');
    }
    return _paths.resolveAppFile(key);
  }

  SyncRow _normalizeMediaPaths(String table, SyncRow row) {
    final fields = switch (table) {
      'terms' => ['image_path', 'audio_front_path', 'audio_back_path'],
      'media_files' => ['relative_path'],
      _ => const <String>[],
    };
    if (fields.isEmpty) return row;
    String? normalize(Object? value) {
      if (value is! String) return null;
      final parts = value.replaceAll('\\', '/').split('/');
      final index = parts.indexWhere((part) => const [
            AppPathService.termImagesRelativeRoot,
            AppPathService.generatedAudioRelativeRoot,
          ].contains(part));
      if (index < 0 || index == parts.length - 1) return null;
      final relative = parts.skip(index);
      if (relative.any((part) =>
          part.isEmpty ||
          part == '.' ||
          part == '..' ||
          part.contains(RegExp(r'[\\:\x00]')))) return null;
      return relative.join('/');
    }

    return {
      ...row,
      for (final field in fields)
        field: normalize(row[field]) ?? (table == 'media_files' ? '' : null),
    };
  }

  Future<bool> _uploadAsset(String key, String digest) async {
    final result = await device
        .request('assetUrl', {'digest': digest, 'direction': 'write'});
    if (result['exists'] == true) return true;
    final file = await _asset(key);
    if (!await file.exists()) return false;
    final bytes = await file.readAsBytes();
    if (sha256.convert(bytes).toString() != digest) return false;
    final response = await http
        .put(
          Uri.parse(result['url'] as String),
          headers: {
            'Content-Type': 'application/octet-stream',
            'x-goog-if-generation-match': '0',
          },
          body: bytes,
        )
        .timeout(const Duration(minutes: 2));
    if (response.statusCode != 200 && response.statusCode != 412) {
      throw const SyncException('media-upload');
    }
    return true;
  }

  Future<void> _restoreAsset(String key, SyncRow? value) async {
    final file = await _asset(key);
    if (value == null) {
      if (await file.exists()) await file.delete();
      _assetHashes.remove(key);
      return;
    }
    final digest = value['sha256'] as String;
    if (await file.exists() &&
        (await sha256.bind(file.openRead()).first).toString() == digest) {
      return;
    }
    final result = await device
        .request('assetUrl', {'digest': digest, 'direction': 'read'});
    final response = await http
        .get(Uri.parse(result['url'] as String))
        .timeout(const Duration(minutes: 2));
    if (response.statusCode != 200 ||
        sha256.convert(response.bodyBytes).toString() != digest) {
      throw const SyncException('media-download');
    }
    final work = await _paths.userSupportDirectory();
    final temp = await work.createTemp('download_');
    try {
      await file.parent.create(recursive: true);
      final received = await File(p.join(temp.path, 'asset'))
          .writeAsBytes(response.bodyBytes, flush: true);
      await received.rename(file.path);
      _assetHashes.remove(key);
    } finally {
      await temp.delete(recursive: true);
    }
  }
}

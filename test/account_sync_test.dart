import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:langbat/src/db/app_database.dart';
import 'package:langbat/src/services/account_sync_service.dart';
import 'package:langbat/src/services/app_path_service.dart';
import 'package:langbat/src/services/study_preferences.dart';
import 'package:langbat/src/services/sync_device_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Paths extends AppPathService {
  _Paths(this.folder);
  final Directory folder;
  @override
  Future<Directory> userSupportDirectory({bool create = true}) async => folder;
}

class _Backend {
  final events = <SyncRow>[];
  final receipts = <String, SyncRow>{};
  bool loseNextPushResponse = false;
}

class _Device extends SyncDeviceService {
  _Device(super.uid, this.backend);
  final _Backend backend;

  @override
  Future<Map<String, String>?> credentials() async => {'deviceId': uid};

  @override
  Future<SyncRow> request(
    String action, [
    Map<String, Object?> fields = const {},
    Map<String, String>? identity,
  ]) async {
    if (action == 'finish') return {'ok': true};
    if (action == 'pull') {
      final cursor = fields['cursor'] as int;
      return {
        'events': backend.events
            .where((event) => (event['revision'] as int) > cursor)
            .toList()
      };
    }
    if (action != 'push') throw StateError('Unexpected action $action');
    final results = <SyncRow>[];
    for (final change in (fields['changes'] as List).cast<SyncRow>()) {
      final id = change['id'] as String;
      results.add(backend.receipts.putIfAbsent(id, () {
        final event = <String, dynamic>{
          'revision': backend.events.length + 1,
          'table': change['table'],
          'key': change['key'],
          'value': change['value'],
          'opId': id,
        };
        backend.events.add(event);
        return event;
      }));
    }
    if (backend.loseNextPushResponse) {
      backend.loseNextPushResponse = false;
      throw TimeoutException('Server committed before the response was lost');
    }
    return {'events': results};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'replay after a lost response keeps one edit and brings playback preferences to the second device',
      () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('langbat_sync_test_');
    addTearDown(() => root.delete(recursive: true));
    final first = AppDatabase.forTesting(NativeDatabase.memory());
    final second = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(first.close);
    addTearDown(second.close);
    final backend = _Backend()..loseNextPushResponse = true;
    final phone = AccountSyncService(
        db: first,
        uid: 'phone',
        device: _Device('phone', backend),
        paths: _Paths(root));
    final tablet = AccountSyncService(
        db: second,
        uid: 'tablet',
        device: _Device('tablet', backend),
        paths: _Paths(root));
    const date = '2026-11-30T01:00:00Z';
    await first.into(first.terms).insert(TermsCompanion.insert(
          id: 'card',
          type: 'word',
          frontText: 'hola',
          createdAt: date,
          updatedAt: date,
        ));
    final settings = await StudyPreferences.getInstance(uid: 'phone');
    await settings.setInt('repeatCount', 4);
    await settings.setString(
        'flashcardReadingRoutine.set-id', jsonEncode(['front', 'back']));
    await settings.setString('photoTtsElevenLabsApiKey', 'local key');

    await phone.sync();
    expect(backend.events.where((event) => event['table'] == 'terms'),
        hasLength(1));
    await phone.sync();
    expect(phone.status.value, '동기화 완료');
    expect(backend.events.where((event) => event['table'] == 'terms'),
        hasLength(1));
    await tablet.sync();
    expect(tablet.status.value, '동기화 완료');
    expect((await second.select(second.terms).getSingle()).frontText, 'hola');
    final received = await StudyPreferences.getInstance(uid: 'tablet');
    expect(received.getInt('repeatCount'), 4);
    expect(jsonDecode(received.getString('flashcardReadingRoutine.set-id')!),
        ['front', 'back']);
    expect(received.getString('photoTtsElevenLabsApiKey'), isNull);
  });
}

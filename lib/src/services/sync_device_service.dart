import 'dart:convert';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

class SyncException implements Exception {
  const SyncException(this.code);
  final String code;

  @override
  String toString() => switch (code) {
        'reauthenticate' => '기기를 추가하려면 다시 로그인해 주세요.',
        'device-limit' => '최대 3대까지 연결할 수 있어요. 이전 기기 관리에서 한 대를 해제해 주세요.',
        'device-disconnected' => '이 기기의 연결이 해제됐어요.',
        'invalid-name' => '기기 이름을 1~60자로 입력해 주세요.',
        'sign-in' => '다시 로그인해 주세요.',
        _ => '클라우드 연결을 확인해 주세요. ($code)',
      };
}

class SyncDeviceService {
  const SyncDeviceService(this.uid);
  final String uid;
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      resetOnError: true,
      sharedPreferencesName: 'langbat_device_credentials',
    ),
    iOptions:
        IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
    mOptions:
        MacOsOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );

  String get _key => 'langbat.sync.device.$uid';

  Future<Map<String, String>?> credentials() async {
    final value = await _storage.read(key: _key);
    if (value == null) return null;
    return Map<String, String>.from(jsonDecode(value) as Map);
  }

  Future<void> register(String name) async {
    final existing = await credentials();
    final random = Random.secure();
    final identity = existing ??
        {
          'deviceId': const Uuid().v4(),
          'secret': List.generate(32,
                  (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
              .join(),
        };
    if (existing == null) {
      await _storage.write(key: _key, value: jsonEncode(identity));
    }
    try {
      await request(
          'register',
          {
            'name': name,
            'platform': defaultTargetPlatform.name,
          },
          identity);
    } on SyncException catch (error) {
      if (error.code == 'device-disconnected') await forget();
      rethrow;
    }
  }

  Future<void> forget() => _storage.delete(key: _key);

  Future<Map<String, dynamic>> recover(String action,
          [Map<String, Object?> fields = const {}]) =>
      request(action, fields, {'deviceId': const Uuid().v4()});

  Future<Map<String, dynamic>> request(
    String action, [
    Map<String, Object?> fields = const {},
    Map<String, String>? identity,
  ]) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user?.uid != uid) throw const SyncException('sign-in');
    final token = await user!.getIdToken();
    if (token == null || FirebaseAuth.instance.currentUser?.uid != uid) {
      throw const SyncException('sign-in');
    }
    final device = identity ?? await credentials();
    if (device == null) throw const SyncException('device-disconnected');
    final project = Firebase.app().options.projectId;
    const endpoint = String.fromEnvironment('LANGBAT_SYNC_URL');
    final uri = Uri.parse(endpoint.isEmpty
        ? 'https://asia-northeast3-$project.cloudfunctions.net/langbatSync'
        : endpoint);
    final response = await http
        .post(uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({...fields, ...device, 'action': action}))
        .timeout(const Duration(seconds: 30));
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw const SyncException('sign-in');
    }
    if ((response.headers['content-type'] ?? '').contains('application/json')) {
      final result =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (response.statusCode == 200) return result;
      throw SyncException(
          result['error'] as String? ?? 'http-${response.statusCode}');
    }
    throw SyncException('http-${response.statusCode}');
  }
}

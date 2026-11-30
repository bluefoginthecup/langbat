import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';

import 'auth_service.dart';
import 'full_backup_service.dart';

class CloudBackupEntry {
  const CloudBackupEntry({
    required this.uid,
    required this.id,
    required this.path,
    required this.createdAt,
    required this.hash,
  });
  final String uid;
  final String id;
  final String path;
  final DateTime createdAt;
  final String hash;
}

class CloudBackupException implements Exception {
  const CloudBackupException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => cause == null ? message : '$message ($cause)';
}

class CloudBackupResult {
  const CloudBackupResult({
    required this.backupId,
    required this.storagePath,
    required this.zipFile,
    required this.totalSizeBytes,
  });

  final String backupId;
  final String storagePath;
  final File zipFile;
  final int totalSizeBytes;
}

class CloudBackupService {
  const CloudBackupService({
    required this.authService,
    this.fullBackupService = const FullBackupService(),
  });

  final AuthService authService;
  final FullBackupService fullBackupService;

  Future<List<CloudBackupEntry>> listBackups() async {
    final uid = authService.uid;
    if (uid == null) throw const CloudBackupException('로그인 후 이용해 주세요.');
    final result = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('backups')
        .where('status', isEqualTo: 'ready')
        .get(const GetOptions(source: Source.server));
    final backups = <CloudBackupEntry>[];
    for (final doc in result.docs) {
      final data = doc.data();
      final path = data['storagePath'];
      final date = data['createdAt'];
      final hash = data['contentHash'];
      if (data['app'] != 'langbat' ||
          data['uid'] != uid ||
          data['backupId'] != doc.id ||
          path is! String ||
          date is! Timestamp ||
          hash is! String) continue;
      final parts = path.split('/');
      if (parts.length != 5 ||
          parts[0] != 'users' ||
          parts[1] != uid ||
          parts[2] != 'backups' ||
          parts[3] != doc.id ||
          !RegExp(r'^langbat_backup_\d{8}-\d{6}(?:_[0-9a-f]{8})?\.zip$')
              .hasMatch(parts.last)) continue;
      backups.add(CloudBackupEntry(
          uid: uid,
          id: doc.id,
          path: path,
          createdAt: date.toDate(),
          hash: hash));
    }
    return backups..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<void> download(CloudBackupEntry backup, File destination) async {
    if (authService.uid != backup.uid) {
      throw const CloudBackupException('로그인 계정이 변경됐습니다.');
    }
    await FirebaseStorage.instance.ref(backup.path).writeToFile(destination);
    if (authService.uid != backup.uid) {
      throw const CloudBackupException('로그인 계정이 변경됐습니다.');
    }
  }

  Future<CloudBackupResult> uploadFullBackup() async {
    final uid = authService.uid;
    if (uid == null) {
      throw const CloudBackupException('로그인 후 클라우드 백업을 사용할 수 있습니다.');
    }
    if (Firebase.apps.isEmpty) {
      throw const CloudBackupException('Firebase 초기화가 완료되지 않았습니다.');
    }

    final backup = await fullBackupService.createBackup();
    final manifest = backup.manifest;
    final backupId = manifest['backupId']?.toString() ?? '';
    if (backupId.isEmpty) {
      throw const CloudBackupException('백업 ID를 만들지 못했습니다.');
    }

    final fileName = backup.zipFile.uri.pathSegments.last;
    final storagePath = 'users/$uid/backups/$backupId/$fileName';
    final totalSizeBytes = manifest['totalSizeBytes'] is int
        ? manifest['totalSizeBytes'] as int
        : await backup.zipFile.length();

    final docRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('backups')
        .doc(backupId);

    try {
      await docRef.set({
        'app': 'langbat',
        'uid': uid,
        'backupId': backupId,
        'status': 'uploading',
        'storagePath': storagePath,
        'backupFormatVersion': manifest['backupFormatVersion'],
        'dbSchemaVersion': manifest['dbSchemaVersion'],
        'contentHash': manifest['contentHash'],
        'totalSizeBytes': totalSizeBytes,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      await FirebaseStorage.instance.ref(storagePath).putFile(
            backup.zipFile,
            SettableMetadata(
              contentType: 'application/zip',
              customMetadata: {
                'app': 'langbat',
                'backupId': backupId,
              },
            ),
          );

      await docRef.set({
        'status': 'ready',
        'uploadedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      return CloudBackupResult(
        backupId: backupId,
        storagePath: storagePath,
        zipFile: backup.zipFile,
        totalSizeBytes: totalSizeBytes,
      );
    } catch (e) {
      try {
        await docRef.set({
          'status': 'failed',
          'errorMessage': e.toString(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      } catch (_) {
        // 권한/네트워크 오류에서는 실패 기록도 막힐 수 있으므로 원인을 그대로 전달한다.
      }
      throw CloudBackupException('클라우드 백업 업로드에 실패했습니다.', e);
    }
  }
}

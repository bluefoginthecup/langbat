import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AppPathService {
  static const termImagesRelativeRoot = 'term_images';
  static const generatedAudioRelativeRoot = 'generated_audio';
  static const backupsRelativeRoot = 'backups';
  static String? _activeUserId;

  const AppPathService() : _userId = null;
  const AppPathService.forUser(String userId) : _userId = userId;

  final String? _userId;

  static String? get activeUserId => _activeUserId;

  AppPathService get pinned {
    return _userId == null ? AppPathService.forUser(_activeUserId ?? '') : this;
  }

  static void setActiveUserId(String? userId) {
    _activeUserId = userId;
  }

  Future<Directory> appSupportDirectory() {
    return getApplicationSupportDirectory();
  }

  Future<Directory> userSupportDirectory({bool create = true}) async {
    final uid = _userId ?? _activeUserId;
    final root = await appSupportDirectory();
    final folder = uid == null || uid.isEmpty
        ? 'local'
        : 'account_${sha256.convert(utf8.encode(uid))}';
    final dir = Directory(p.join(root.path, 'users', folder));
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> legacySupportDirectory() async {
    final root = await appSupportDirectory();
    return Directory(p.join(root.path, 'users', 'local'));
  }

  Future<File> databaseFile() async {
    final dir = await userSupportDirectory();
    return File(p.join(dir.path, 'langbat.db'));
  }

  Future<Directory> termImagesRoot() async {
    final dir = await userSupportDirectory();
    final images = Directory(p.join(dir.path, termImagesRelativeRoot));
    if (!await images.exists()) {
      await images.create(recursive: true);
    }
    return images;
  }

  Future<Directory> generatedAudioRoot() async {
    final dir = await userSupportDirectory();
    final audio = Directory(p.join(dir.path, generatedAudioRelativeRoot));
    if (!await audio.exists()) {
      await audio.create(recursive: true);
    }
    return audio;
  }

  Future<Directory> backupsRoot() async {
    final dir = await userSupportDirectory();
    final backups = Directory(p.join(dir.path, backupsRelativeRoot));
    if (!await backups.exists()) {
      await backups.create(recursive: true);
    }
    return backups;
  }

  Future<File> resolveAppFile(String storedPath) async {
    if (p.isAbsolute(storedPath)) {
      return File(storedPath);
    }

    final dir = await userSupportDirectory();
    return File(p.joinAll([dir.path, ...p.posix.split(storedPath)]));
  }

  Future<String> normalizeToRelativePath(String absoluteOrRelativePath) async {
    if (!p.isAbsolute(absoluteOrRelativePath)) {
      return p.posix.joinAll(p.split(absoluteOrRelativePath));
    }

    final dir = await userSupportDirectory();
    if (p.equals(absoluteOrRelativePath, dir.path) ||
        p.isWithin(dir.path, absoluteOrRelativePath)) {
      return p.posix.joinAll(
        p.split(p.relative(absoluteOrRelativePath, from: dir.path)),
      );
    }

    return absoluteOrRelativePath;
  }
}

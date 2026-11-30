import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:langbat/src/db/app_database.dart';
import 'package:langbat/src/services/account_sync_service.dart';
import 'package:langbat/src/services/auth_service.dart';
import 'package:langbat/src/services/backup_import_service.dart';
import 'package:langbat/src/services/cloud_backup_service.dart';

class CloudRestoreScreen extends StatefulWidget {
  const CloudRestoreScreen({super.key});

  @override
  State<CloudRestoreScreen> createState() => _CloudRestoreScreenState();
}

class _CloudRestoreScreenState extends State<CloudRestoreScreen> {
  final _cloud = CloudBackupService(authService: AuthService());
  late Future<List<CloudBackupEntry>> _list = _cloud.listBackups();
  bool _restoring = false;

  Future<void> _restore(CloudBackupEntry backup) async {
    if (_restoring) return;
    setState(() => _restoring = true);
    final sync = AccountSyncService.current;
    final importer = BackupImportService(cloud: _cloud, db: AppDatabase());
    try {
      Future<bool> run() => importer.import(backup, confirm: _select);
      final restored = sync == null ? await run() : await sync.whilePaused(run);
      if (mounted && restored) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('백업에서 학습 데이터를 가져왔어요.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              error is FormatException || error is CloudBackupException
                  ? error.toString()
                  : '백업을 가져오지 못했어요. 파일과 연결 상태를 확인해 주세요.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<BackupSelection?> _select(BackupContents contents) async {
    if (!mounted) return null;
    var terms = contents.terms > 0;
    var sets = contents.sets > 0;
    var history = contents.history > 0;
    return showDialog<BackupSelection>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: const Text('가져올 데이터를 선택하세요'),
          content: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CheckboxListTile(
                title: Text('학습 항목 ${contents.terms}개'),
                value: terms,
                onChanged: contents.terms == 0
                    ? null
                    : (value) => change(() => terms = value == true),
              ),
              CheckboxListTile(
                title: Text('플래시카드 세트 ${contents.sets}개'),
                subtitle: const Text('세트에 속한 카드도 가져옵니다.'),
                value: sets,
                onChanged: contents.sets == 0
                    ? null
                    : (value) => change(() => sets = value == true),
              ),
              CheckboxListTile(
                title: Text('학습 기록 ${contents.history}건'),
                value: history,
                onChanged: contents.history == 0
                    ? null
                    : (value) => change(() => history = value == true),
              ),
              const Text('항목과 세트는 사본으로 추가됩니다. 정원과 포인트는 유지돼요.'),
            ],
          )),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('취소')),
            FilledButton(
              onPressed: terms || sets || history
                  ? () => Navigator.pop(
                      context, (terms: terms, sets: sets, history: history))
                  : null,
              child: const Text('가져오기'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('클라우드 백업 복원')),
        body: SafeArea(
          child: Column(
            children: [
              if (_restoring) const LinearProgressIndicator(),
              Expanded(
                child: FutureBuilder(
                  future: _list,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Center(
                          child: FilledButton(
                        onPressed: () =>
                            setState(() => _list = _cloud.listBackups()),
                        child: const Text('백업 목록 다시 불러오기'),
                      ));
                    }
                    final backups = snapshot.data ?? [];
                    if (backups.isEmpty)
                      return const Center(child: Text('완료된 백업이 없어요.'));
                    return ListView(
                      children: [
                        for (final backup in backups)
                          ListTile(
                            leading: const Icon(Icons.cloud_download_outlined),
                            title: Text(DateFormat('yyyy.MM.dd HH:mm')
                                .format(backup.createdAt.toLocal())),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: _restoring ? null : () => _restore(backup),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
}

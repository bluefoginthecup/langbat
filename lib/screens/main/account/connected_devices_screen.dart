import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:langbat/src/services/account_sync_service.dart';
import 'package:langbat/src/services/sync_device_service.dart';

class ConnectedDevicesScreen extends StatefulWidget {
  const ConnectedDevicesScreen({super.key, required this.sync});

  final AccountSyncService sync;

  @override
  State<ConnectedDevicesScreen> createState() => _ConnectedDevicesScreenState();
}

class _ConnectedDevicesScreenState extends State<ConnectedDevicesScreen> {
  List<SyncRow> _devices = [];
  List<SyncRow> _conflicts = [];
  String? _currentId;
  String? _error;
  bool _busy = true;
  bool _recovering = false;
  SyncDeviceService get _service => widget.sync.device;

  @override
  void initState() {
    super.initState();
    widget.sync.status.addListener(_refreshConflicts);
    _run(() async {});
  }

  @override
  void dispose() {
    widget.sync.status.removeListener(_refreshConflicts);
    super.dispose();
  }

  Future<void> _refreshConflicts() async {
    if (_busy || !widget.sync.status.value.startsWith('확인이 필요한 변경')) return;
    try {
      final conflicts = await widget.sync.conflicts();
      if (mounted) setState(() => _conflicts = conflicts);
    } catch (_) {
      if (mounted) setState(() => _error = '충돌 목록을 다시 불러와 주세요.');
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      final identity = await _service.credentials();
      if (_recovering) {
        final data = await _service.recover('recoverDevices');
        _devices = (data['devices'] as List).cast<SyncRow>();
      } else if (identity == null) {
        _currentId = null;
        _devices = [];
      } else {
        final data = await _service.request('devices');
        _currentId = identity['deviceId'];
        _devices = (data['devices'] as List).cast<SyncRow>();
      }
      _conflicts = await widget.sync.conflicts();
    } catch (error) {
      if (error is SyncException && error.code == 'device-disconnected') {
        _currentId = null;
        _devices = [];
      }
      _error = error is SyncException || error is StateError
          ? error.toString()
          : '요청을 완료하지 못했어요. 다시 시도해 주세요.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _name({String? existing}) async {
    var name = existing ?? '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(existing == null ? '이 기기 연결' : '기기 이름 변경'),
        content: TextFormField(
          initialValue: name,
          autofocus: true,
          maxLength: 60,
          onChanged: (value) => name = value,
          decoration: const InputDecoration(labelText: '기기 이름'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(
            onPressed: () {
              if (name.trim().isNotEmpty) Navigator.pop(context, name.trim());
            },
            child: const Text('저장'),
          ),
        ],
      ),
    );
  }

  Future<void> _register() async {
    final name = await _name();
    if (!mounted || name == null) return;
    final existing = await widget.sync.db
        .customSelect(
          'SELECT (SELECT COUNT(*) FROM terms) + '
          '(SELECT COUNT(*) FROM flashcard_sets) + '
          '(SELECT COUNT(*) FROM flashcard_study_days) AS count',
        )
        .getSingle();
    if (!mounted) return;
    if (existing.read<int>('count') > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('이 기기의 학습 데이터를 연결할까요?'),
          content: const Text('이 기기에 저장된 학습 데이터와 재생 설정을 현재 계정의 다른 기기와 동기화합니다.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('취소')),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('연결'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    await _run(() async {
      await _service.register(name);
      _recovering = false;
      unawaited(widget.sync.sync());
    });
  }

  Future<void> _rename(SyncRow item) async {
    final name = await _name(existing: item['name'] as String);
    if (!mounted || name == null) return;
    await _run(() async {
      await _service.request('rename', {'target': item['id'], 'name': name});
    });
  }

  Future<void> _revoke(SyncRow item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('기기 연결을 해제할까요?'),
        content: Text('${item['name']} 기기의 클라우드 동기화가 중단됩니다.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('연결 해제'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(() async {
      if (_recovering) {
        await _service.recover('recoverRevoke', {'target': item['id']});
      } else {
        await _service.request('revoke', {'target': item['id']});
      }
      if (item['id'] == _currentId) {
        await _service.forget();
        await widget.sync.sync();
      }
    });
  }

  Future<void> _resolve(SyncRow item) async {
    final details = jsonDecode(item['details'] as String) as SyncRow;
    String describe(Object? data) {
      if (data is! Map || data['deleted_at'] != null) return '삭제됨';
      final fields = {
        for (final key in data.keys)
          if (!const {'id', 'key', 'created_at', 'updated_at', 'deleted_at'}
              .contains(key))
            key: data[key],
      };
      return const JsonEncoder.withIndent('  ').convert(fields);
    }

    final keepLocal = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('어떤 변경을 남길까요?'),
        content: SingleChildScrollView(
            child: Text(
          '서버 변경\n${describe(details['remote'])}\n\n'
          '기기에서 올린 변경\n${describe(details['local'])}',
        )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('나중에')),
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('서버 변경')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('올린 변경')),
        ],
      ),
    );
    if (!mounted || keepLocal == null) return;
    await _run(() => widget.sync.resolve(item, keepLocal: keepLocal));
  }

  String _lastSync(SyncRow item) {
    final time = item['lastSyncAt'];
    if (time is! String) return '동기화 기록 없음';
    return DateFormat('yyyy.MM.dd HH:mm')
        .format(DateTime.parse(time).toLocal());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('연결된 기기')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('연결된 기기 ${_devices.length}/3'),
              const SizedBox(height: 8),
              ValueListenableBuilder(
                valueListenable: widget.sync.status,
                builder: (_, status, __) => Text(status),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
              for (final item in _devices)
                ListTile(
                  leading: const Icon(Icons.devices),
                  title: Text(
                      '${item['name']}${item['id'] == _currentId ? ' · 현재 기기' : ''}'),
                  subtitle: Text(_lastSync(item)),
                  trailing: PopupMenuButton<String>(
                    enabled: !_busy,
                    onSelected: (value) =>
                        value == 'rename' ? _rename(item) : _revoke(item),
                    itemBuilder: (_) => [
                      if (!_recovering)
                        const PopupMenuItem(
                            value: 'rename', child: Text('이름 변경')),
                      const PopupMenuItem(
                          value: 'revoke', child: Text('연결 해제')),
                    ],
                  ),
                ),
              if (_currentId == null) ...[
                FilledButton(
                    onPressed: _busy ? null : _register,
                    child: const Text('이 기기 연결')),
                if (!_recovering)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() async => _recovering = true),
                    child: const Text('이전 기기 관리'),
                  ),
              ] else
                OutlinedButton(
                  onPressed: _busy ? null : () => _run(widget.sync.sync),
                  child: const Text('지금 동기화'),
                ),
              for (final item in _conflicts)
                ListTile(
                  leading: const Icon(Icons.sync_problem),
                  title: const Text('동시에 변경된 항목'),
                  subtitle: Text(switch (item['table_name']) {
                    'terms' => '학습 항목',
                    'flashcard_sets' || 'flashcard_set_items' => '플래시카드 세트',
                    'set_order' => '카드 순서',
                    'preferences' || 'app_settings' => '설정',
                    'flashcard_study_history' => '이전 학습 기록',
                    'assets' || 'media_files' => '사진 또는 음성',
                    _ => '학습 데이터',
                  }),
                  onTap: _busy ? null : () => _resolve(item),
                ),
            ],
          ),
        ),
      );
}

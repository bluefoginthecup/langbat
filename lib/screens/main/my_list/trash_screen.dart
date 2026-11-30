import 'package:drift/drift.dart'
    show BooleanExpressionOperators, QueryRow, Value;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:langbat/src/db/app_database.dart';

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  final _db = AppDatabase();
  final _selected = <(String, String)>{};
  bool _working = false;
  late final _items = _db.customSelect(
    "SELECT id, type, front_text AS title, deleted_at FROM terms "
    "WHERE deleted_at IS NOT NULL UNION ALL "
    "SELECT id, 'set' AS type, title, deleted_at FROM flashcard_sets "
    "WHERE deleted_at IS NOT NULL ORDER BY deleted_at DESC",
    readsFrom: {_db.terms, _db.flashcardSets},
  ).watch();

  (String, String) _key(QueryRow row) =>
      (row.read<String>('type'), row.read<String>('id'));

  Future<void> _apply({required bool restore}) async {
    if (_working || _selected.isEmpty) return;
    if (!restore) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('선택한 항목을 영구 삭제할까요?'),
          content: const Text('연결된 다른 기기에도 삭제가 반영됩니다.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('취소')),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('영구 삭제'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    final sets = [
      for (final (type, id) in _selected)
        if (type == 'set') id
    ];
    final terms = [
      for (final (type, id) in _selected)
        if (type != 'set') id
    ];
    setState(() => _working = true);
    try {
      await _db.transaction(() async {
        final now = DateTime.now().toUtc().toIso8601String();
        if (restore) {
          if (sets.isNotEmpty) {
            await (_db.update(_db.flashcardSets)
                  ..where((item) =>
                      item.id.isIn(sets) & item.deletedAt.isNotNull()))
                .write(FlashcardSetsCompanion(
                    deletedAt: const Value(null), updatedAt: Value(now)));
          }
          if (terms.isNotEmpty) {
            await (_db.update(_db.terms)
                  ..where((item) =>
                      item.id.isIn(terms) & item.deletedAt.isNotNull()))
                .write(TermsCompanion(
                    deletedAt: const Value(null), updatedAt: Value(now)));
          }
        } else {
          final affectedSets = (await (_db.select(_db.flashcardSets)
                    ..where((item) =>
                        item.id.isIn(sets) & item.deletedAt.isNotNull()))
                  .get())
              .map((row) => row.id)
              .toList();
          final affectedTerms = (await (_db.select(_db.terms)
                    ..where((item) =>
                        item.id.isIn(terms) & item.deletedAt.isNotNull()))
                  .get())
              .map((row) => row.id)
              .toList();
          await (_db.delete(_db.flashcardSetItems)
                ..where((item) =>
                    item.setId.isIn(affectedSets) |
                    item.termId.isIn(affectedTerms)))
              .go();
          await (_db.delete(_db.flashcardSets)
                ..where((item) => item.id.isIn(affectedSets)))
              .go();
          await (_db.delete(_db.terms)
                ..where((item) => item.id.isIn(affectedTerms)))
              .go();
        }
      });
      if (mounted) setState(_selected.clear);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('선택한 항목을 처리하지 못했어요.')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('휴지통'),
          actions: [
            IconButton(
              tooltip: '선택한 항목 복원',
              onPressed: _working || _selected.isEmpty
                  ? null
                  : () => _apply(restore: true),
              icon: const Icon(Icons.restore),
            ),
            IconButton(
              tooltip: '선택한 항목 영구 삭제',
              onPressed: _working || _selected.isEmpty
                  ? null
                  : () => _apply(restore: false),
              icon: const Icon(Icons.delete_forever_outlined),
            ),
          ],
        ),
        body: SafeArea(
            child: StreamBuilder(
          stream: _items,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(child: Text('휴지통을 불러오지 못했어요.'));
            }
            final items = snapshot.data;
            if (items == null)
              return const Center(child: CircularProgressIndicator());
            if (items.isEmpty) return const Center(child: Text('휴지통이 비어 있어요.'));
            return ListView(
              children: [
                for (final row in items)
                  CheckboxListTile(
                    title: Text(row.read<String>('title')),
                    subtitle: Text(DateFormat('yyyy.MM.dd HH:mm').format(
                      DateTime.parse(row.read<String>('deleted_at')).toLocal(),
                    )),
                    value: _selected.contains(_key(row)),
                    onChanged: _working
                        ? null
                        : (selected) => setState(() {
                              if (selected == true) {
                                _selected.add(_key(row));
                              } else {
                                _selected.remove(_key(row));
                              }
                            }),
                  ),
              ],
            );
          },
        )),
      );
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:langarden_common/data/plant_catalog.dart';

import 'garden_layout.dart';
import 'garden_store.dart';

class GardenScreen extends StatefulWidget {
  const GardenScreen({super.key, this.store});

  final GardenStore? store;

  @override
  State<GardenScreen> createState() => _GardenScreenState();
}

enum _PlacementAction { move, store, grow }

class _GardenScreenState extends State<GardenScreen> {
  late final GardenStore _store = widget.store ?? FirestoreGardenStore();
  final _zoneHistory = <GardenZone>[firstYard];
  GardenState? _garden;
  String? _loadError;
  String? _selectedType;
  String? _movingId;
  bool _saving = false;
  Timer? _refresh;

  GardenZone get _zone => _zoneHistory.last;

  @override
  void initState() {
    super.initState();
    _load();
    if (_store is FirestoreGardenStore) {
      _refresh = Timer.periodic(const Duration(seconds: 20), (_) {
        if (!_saving) unawaited(_load());
      });
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final state = await _store.load();
      if (mounted && !_saving) {
        setState(() {
          _garden = state;
          _loadError = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _loadError =
            error is GardenActionError ? error.message : '정원을 불러오지 못했어요.');
      }
    }
  }

  Future<bool> _save(
    void Function(GardenState) action,
    Map<String, Object?> command,
  ) async {
    if (_saving) return false;
    setState(() => _saving = true);
    try {
      final store = _store;
      final state = store is FirestoreGardenStore
          ? await store.command(command)
          : await store.update(action);
      if (mounted) setState(() => _garden = state);
      return mounted;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is GardenActionError
              ? error.message
              : '변경 사항을 저장하지 못했어요. 다시 시도해 주세요.'),
        ));
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _name(String type) => plantCatalog[type]?.displayName ?? type;

  void _select(String type, {String? movingId}) {
    setState(() {
      _selectedType = type;
      _movingId = movingId;
    });
  }

  void _clearSelection() {
    _selectedType = null;
    _movingId = null;
  }

  Future<void> _place(GardenSlot slot, String type) async {
    final zone = _zone;
    final movingId = _movingId;
    if (await _save(
            (state) => state.place(zone, slot, type, fromId: movingId), {
          'kind': 'place',
          'zoneId': zone.id,
          'slotId': slot.id,
          'type': type,
          'itemId': movingId
        }) &&
        mounted) {
      setState(_clearSelection);
    }
  }

  Future<void> _inventory() async {
    final garden = _garden!;
    final legacy = garden.placements.where((item) => item.isLegacy);
    final selection = await _sheet<({String type, String? movingId})>(
      '보관함',
      [
        for (final entry in plantCatalog.entries)
          ListTile(
            enabled: (garden.inventory[entry.key] ?? 0) > 0,
            leading: _thumbnail(entry.key),
            title: Text(entry.value.displayName),
            trailing: Text('${garden.inventory[entry.key] ?? 0}개'),
            onTap: (garden.inventory[entry.key] ?? 0) > 0
                ? () =>
                    Navigator.pop(context, (type: entry.key, movingId: null))
                : null,
          ),
        if (legacy.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
            child: Text('이전 정원 배치'),
          ),
          for (final item in legacy)
            ListTile(
              leading: _thumbnail(item.type, item.growth),
              title: Text(_name(item.type)),
              trailing: const Text('새 위치에 배치'),
              enabled:
                  _zone.slots.any((slot) => slot.items.contains(item.type)),
              onTap: _zone.slots.any((slot) => slot.items.contains(item.type))
                  ? () => Navigator.pop(
                      context, (type: item.type, movingId: item.id))
                  : null,
            ),
        ],
      ],
    );
    if (selection != null && mounted) {
      _select(selection.type, movingId: selection.movingId);
    }
  }

  Future<void> _shop() async {
    final points = _garden!.points;
    final type = await _sheet<String>('상점 · ${points}P', [
      for (final entry in plantCatalog.entries)
        ListTile(
          enabled: points >= entry.value.price,
          leading: _thumbnail(entry.key),
          title: Text(entry.value.displayName),
          trailing: Text('${entry.value.price}P'),
          onTap: points >= entry.value.price
              ? () => Navigator.pop(context, entry.key)
              : null,
        ),
    ]);
    if (type != null &&
        mounted &&
        await _save(
            (state) => state.buy(type), {'kind': 'buy', 'type': type})) {
      _select(type);
    }
  }

  Future<void> _editPlacement(GardenPlacement placement) async {
    final canGrow = plantCatalog.containsKey(placement.type) &&
        placement.growth >= 0 &&
        placement.growth < growthCosts.length;
    final action = await _sheet<_PlacementAction>(_name(placement.type), [
      ListTile(
        leading: const Icon(Icons.open_with),
        title: const Text('위치 옮기기'),
        onTap: () => Navigator.pop(context, _PlacementAction.move),
      ),
      ListTile(
        leading: const Icon(Icons.inventory_2_outlined),
        title: const Text('보관함으로 옮기기'),
        onTap: () => Navigator.pop(context, _PlacementAction.store),
      ),
      if (canGrow)
        ListTile(
          leading: const Icon(Icons.eco_outlined),
          title: const Text('성장시키기'),
          trailing: Text('${growthCosts[placement.growth]}P'),
          onTap: () => Navigator.pop(context, _PlacementAction.grow),
        ),
    ]);
    if (!mounted) return;
    switch (action) {
      case _PlacementAction.move:
        _select(placement.type, movingId: placement.id);
      case _PlacementAction.store:
        await _save((state) => state.putAway(placement.id), {
          'kind': 'store',
          'itemId': placement.id,
          'expectedType': placement.type,
          'expectedGrowth': placement.growth,
        });
      case _PlacementAction.grow:
        await _save((state) => state.grow(placement.id), {
          'kind': 'grow',
          'itemId': placement.id,
          'expectedType': placement.type,
          'expectedGrowth': placement.growth,
        });
      case null:
        break;
    }
  }

  Future<void> _openPassage(GardenPassage passage) async {
    final zone = await _sheet<GardenZone>('돌길 너머', [
      for (final destination in passage.destinations)
        ListTile(
          leading: const Icon(Icons.park_outlined),
          title: Text(destination.label),
          trailing: gardenZones.containsKey(destination.zoneId)
              ? const Icon(Icons.chevron_right)
              : const Text('준비 중'),
          onTap: gardenZones.containsKey(destination.zoneId)
              ? () => Navigator.pop(context, gardenZones[destination.zoneId])
              : null,
        ),
    ]);
    if (zone == null || !mounted) return;
    setState(() {
      _zoneHistory.add(zone);
      _clearSelection();
    });
  }

  Future<T?> _sheet<T>(String title, List<Widget> body) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .62,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child:
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
              ),
              ...body,
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(String type, [int growth = 0]) {
    final art = gardenItemArt(type, growth);
    return SizedBox(
      width: 44,
      height: 42,
      child: art == null
          ? const Icon(Icons.inventory_2_outlined)
          : Image.asset(art, fit: BoxFit.contain, excludeFromSemantics: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final garden = _garden;
    final selected = _selectedType;
    final canPlace = selected != null &&
        _zone.slots.any(
          (slot) =>
              slot.items.contains(selected) &&
              garden?.at(_zone.id, slot.id) == null,
        );
    return Scaffold(
      appBar: AppBar(
        title: const Text('나의 정원'),
        actions: [
          if (garden != null)
            Container(
              margin: const EdgeInsets.only(right: 16),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: scheme.secondaryContainer,
              ),
              child: Text(
                '${garden.points}P',
                style: TextStyle(
                  color: scheme.onSecondaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          children: [
            Row(
              children: [
                if (_zoneHistory.length > 1)
                  IconButton(
                    tooltip: '이전 구역',
                    onPressed: _saving
                        ? null
                        : () => setState(() {
                              _zoneHistory.removeLast();
                              _clearSelection();
                            }),
                    icon: const Icon(Icons.arrow_back),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_zone.title,
                      style: Theme.of(context).textTheme.titleLarge),
                ),
              ],
            ),
            Expanded(child: _map(garden, selected)),
            if (_loadError != null)
              Column(
                children: [
                  Text(_loadError!),
                  TextButton(
                    onPressed: () {
                      setState(() => _loadError = null);
                      _load();
                    },
                    child: const Text('다시 시도'),
                  ),
                ],
              )
            else if (garden == null || _saving)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              )
            else if (selected != null)
              Row(
                children: [
                  Expanded(
                    child: Text(canPlace
                        ? '${_name(selected)} 배치 위치를 선택하세요.'
                        : '이 구역에 놓을 빈자리가 없어요.'),
                  ),
                  TextButton(
                    onPressed: () => setState(_clearSelection),
                    child: const Text('취소'),
                  ),
                ],
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: garden == null || _saving ? null : _inventory,
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: const Text('보관함'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: garden == null || _saving ? null : _shop,
                    icon: const Icon(Icons.storefront_outlined),
                    label: const Text('상점'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _map(GardenState? garden, String? selected) {
    final zone = _zone;
    final slots = [...zone.slots]..sort((a, b) => a.y.compareTo(b.y));
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
            constraints.maxWidth, constraints.maxHeight * zone.aspectRatio);
        final height = width / zone.aspectRatio;
        return Center(
          child: SizedBox(
            width: width,
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(zone.background,
                      fit: BoxFit.cover, excludeFromSemantics: true),
                  if (garden != null)
                    for (final slot in slots)
                      if (garden.at(zone.id, slot.id) case final item?)
                        _sprite(item, slot, width, height, selected),
                  for (final passage in zone.passages)
                    _pin(
                      x: passage.x * width,
                      y: passage.y * height,
                      label: '돌길 너머',
                      icon: Icons.arrow_forward_rounded,
                      onTap: _saving ? null : () => _openPassage(passage),
                    ),
                  if (garden != null && selected != null)
                    for (final slot in slots)
                      if (slot.items.contains(selected) &&
                          garden.at(zone.id, slot.id) == null)
                        _pin(
                          x: slot.x * width,
                          y: slot.y * height,
                          label: slot.label,
                          icon: Icons.add_rounded,
                          onTap: _saving ? null : () => _place(slot, selected),
                        ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sprite(GardenPlacement item, GardenSlot slot, double width,
      double height, String? selected) {
    final art = gardenItemArt(item.type, item.growth);
    if (art == null) return const SizedBox.shrink();
    final scale = item.type == 'tree' ? 1 : 1 + .045 * item.growth.clamp(0, 3);
    final size = width * slot.width * scale;
    return Positioned(
      left: width * slot.x - size / 2,
      top: height * slot.y - size,
      width: size,
      height: size,
      child: Semantics(
        label: '${_name(item.type)} · ${slot.label}',
        button: true,
        child: GestureDetector(
          onTap:
              _saving || selected != null ? null : () => _editPlacement(item),
          behavior: HitTestBehavior.opaque,
          child: Opacity(
            opacity: item.id == _movingId ? .5 : 1,
            child: Image.asset(art,
                alignment: Alignment.bottomCenter,
                fit: BoxFit.contain,
                excludeFromSemantics: true),
          ),
        ),
      ),
    );
  }

  Widget _pin({
    required double x,
    required double y,
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      left: x - 24,
      top: y - 24,
      child: IconButton.filled(
        tooltip: label,
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor: scheme.surface,
          foregroundColor: scheme.primary,
          minimumSize: const Size.square(48),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        icon: Icon(icon, size: 20),
      ),
    );
  }
}

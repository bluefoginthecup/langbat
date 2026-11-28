import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:langbat/screens/main/garden/garden_layout.dart';
import 'package:langbat/screens/main/garden/garden_screen.dart';
import 'package:langbat/screens/main/garden/garden_store.dart';
import 'package:langbat/theme/langbat_theme.dart';

class _MemoryGardenStore implements GardenStore {
  Map<String, dynamic>? document;
  int points = 120;

  @override
  Future<GardenState> load() async =>
      GardenState.fromDocuments(document, points: points);

  @override
  Future<GardenState> update(void Function(GardenState) action) async {
    final state = await load();
    action(state);
    points = state.points;
    document = state.toDocument();
    return state;
  }
}

void main() {
  test('an old grid item can be moved without losing growth', () {
    final original = {
      'inventory': {'flower_pot': 2, 'rose': 1},
      'garden': [
        {'type': 'rose', 'row': 1, 'col': 3, 'growth': 2},
      ],
    };
    final state = GardenState.fromDocuments(original, points: 30);
    expect(state.inventory['rose'], 3);
    final legacy = state.placements.single;
    final slot = firstYard.slots.first;
    state.place(firstYard, slot, 'rose', fromId: legacy.id);
    expect(state.at(firstYard.id, slot.id)?.growth, 2);
    state.putAway(state.placements.single.id);

    final reloaded = GardenState.fromDocuments(state.toDocument(), points: 30);
    reloaded.place(firstYard, slot, 'rose');
    expect(reloaded.at(firstYard.id, slot.id)?.growth, 2);
    expect(reloaded.inventory['rose'], 3);
  });

  test('zone identifiers keep placements with the same slot ID independent',
      () {
    final state = GardenState.fromDocuments(null, points: 50)..buy('rose');
    final slot = firstYard.slots.first;
    final extension = GardenZone(
      id: 'greenhouse',
      title: '온실',
      background: firstYard.background,
      aspectRatio: firstYard.aspectRatio,
      slots: [slot],
      passages: [],
    );
    state.place(firstYard, slot, 'rose');
    state.place(extension, slot, 'rose');
    final reloaded = GardenState.fromDocuments(state.toDocument(), points: 0);
    expect(reloaded.at(firstYard.id, slot.id)?.type, 'rose');
    expect(reloaded.at(extension.id, slot.id)?.type, 'rose');
    expect(() => reloaded.buy('bench'), throwsA(isA<GardenActionError>()));
  });

  testWidgets(
      'places both decorations, reopens the yard, and shows future zones',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = _MemoryGardenStore();

    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(
        theme: langbatLightTheme,
        home: GardenScreen(store: store),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await open();
    await tap(find.text('보관함'));
    await tap(find.text('장미'));
    await tap(find.byTooltip('화단 왼쪽'));
    await tap(find.text('보관함'));
    await tap(find.text('벤치'));
    await tap(find.byTooltip('잔디 앞쪽'));
    expect((await store.load()).placements, hasLength(2));

    await tester.pumpWidget(const SizedBox());
    await open();
    expect(find.bySemanticsLabel('장미 · 화단 왼쪽'), findsOneWidget);
    expect(find.bySemanticsLabel('벤치 · 잔디 앞쪽'), findsOneWidget);

    await tap(find.byTooltip('돌길 너머'));
    expect(find.text('연못'), findsOneWidget);
    expect(find.text('온실'), findsOneWidget);
    expect(find.text('준비 중'), findsNWidgets(2));
  });
}

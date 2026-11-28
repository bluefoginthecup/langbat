import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:langarden_common/data/plant_catalog.dart';

import 'garden_layout.dart';

class GardenPlacement {
  const GardenPlacement(this.data);

  final Map<String, dynamic> data;

  String? get zoneId => data['zoneId'] as String?;
  String? get slotId => data['slotId'] as String?;
  String get type => gardenItemType(data['type'] as String? ?? '');
  int get growth => (data['growth'] as num?)?.toInt() ?? 0;
  bool get isLegacy => zoneId == null;
  String get id =>
      isLegacy ? "grid/${data['row']}/${data['col']}" : '$zoneId/$slotId';
}

class GardenState {
  GardenState.fromDocuments(Map<String, dynamic>? garden,
      {required this.points})
      : inventory = {
          if (garden == null) ...{'rose': 1, 'bench': 1},
        },
        _storedGrowth = {
          for (final entry
              in (garden?['storedGrowth'] as Map<String, dynamic>? ?? {})
                  .entries)
            entry.key: List<int>.from(entry.value as List),
        },
        placements = [
          for (final record in (garden?['garden'] as List? ?? const []))
            if (record is Map)
              GardenPlacement(Map<String, dynamic>.from(record)),
        ] {
    final holdings = garden?['inventory'] as Map? ?? const {};
    for (final entry in holdings.entries) {
      final type = gardenItemType(entry.key as String);
      inventory.update(
        type,
        (quantity) => quantity + (entry.value as num).toInt(),
        ifAbsent: () => (entry.value as num).toInt(),
      );
    }
  }

  int points;
  final Map<String, int> inventory;
  final Map<String, List<int>> _storedGrowth;
  final List<GardenPlacement> placements;

  GardenPlacement? at(String zoneId, String slotId) {
    final index = placements.indexWhere(
      (item) => item.zoneId == zoneId && item.slotId == slotId,
    );
    return index < 0 ? null : placements[index];
  }

  void buy(String type) {
    final cost = plantCatalog[type]!.price;
    _spend(cost);
    _addToInventory(type);
  }

  void place(GardenZone zone, GardenSlot slot, String type, {String? fromId}) {
    if (!slot.items.contains(type) || at(zone.id, slot.id) != null) {
      throw const GardenActionError('다른 배치 위치를 선택해 주세요.');
    }
    var growth = 0;
    if (fromId == null) {
      final quantity = inventory[type] ?? 0;
      if (quantity <= 0) throw const GardenActionError('보관 수량이 부족합니다.');
      inventory[type] = quantity - 1;
      final levels = _storedGrowth[type];
      if (levels != null && levels.isNotEmpty) {
        growth = levels.removeLast();
      }
    } else {
      final index = _placementIndex(fromId);
      if (placements[index].type != type) {
        throw const GardenActionError('배치할 아이템을 다시 선택해 주세요.');
      }
      growth = placements.removeAt(index).growth;
    }
    placements.add(GardenPlacement({
      'zoneId': zone.id,
      'slotId': slot.id,
      'type': type,
      'growth': growth,
    }));
  }

  void putAway(String id) {
    final item = placements.removeAt(_placementIndex(id));
    _addToInventory(item.type);
    if (item.growth > 0) {
      _storedGrowth.putIfAbsent(item.type, () => []).add(item.growth);
    }
  }

  void grow(String id) {
    final index = _placementIndex(id);
    final placement = placements[index];
    final growth = placement.growth;
    if (growth < 0 || growth >= growthCosts.length) {
      throw const GardenActionError('이미 마지막 성장 단계예요.');
    }
    _spend(growthCosts[growth]);
    placements[index] = GardenPlacement({
      ...placement.data,
      'growth': growth + 1,
    });
  }

  Map<String, dynamic> toDocument() => {
        'inventory': inventory,
        'storedGrowth': _storedGrowth,
        'garden': [for (final placement in placements) placement.data],
      };

  int _placementIndex(String id) {
    final index = placements.indexWhere((item) => item.id == id);
    if (index < 0) throw const GardenActionError('아이템을 다시 선택해 주세요.');
    return index;
  }

  void _addToInventory(String type) {
    inventory.update(type, (quantity) => quantity + 1, ifAbsent: () => 1);
  }

  void _spend(int cost) {
    if (points < cost) throw const GardenActionError('포인트가 부족해요.');
    points -= cost;
  }
}

class GardenActionError implements Exception {
  const GardenActionError(this.message);

  final String message;
}

abstract class GardenStore {
  Future<GardenState> load();
  Future<GardenState> update(void Function(GardenState) action);
}

class FirestoreGardenStore implements GardenStore {
  DocumentReference<Map<String, dynamic>> get _user {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw const GardenActionError('정원을 보려면 로그인해 주세요.');
    return FirebaseFirestore.instance.collection('users').doc(uid);
  }

  @override
  Future<GardenState> load() async {
    final user = _user;
    final garden = user.collection('gardens').doc('main');
    final docs = await Future.wait([garden.get(), user.get()]);
    return GardenState.fromDocuments(
      docs[0].data(),
      points: (docs[1].data()?['points'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<GardenState> update(void Function(GardenState) action) {
    final user = _user;
    final garden = user.collection('gardens').doc('main');
    return FirebaseFirestore.instance.runTransaction((transaction) async {
      final gardenDoc = await transaction.get(garden);
      final userDoc = await transaction.get(user);
      final points = (userDoc.data()?['points'] as num?)?.toInt() ?? 0;
      final state = GardenState.fromDocuments(gardenDoc.data(), points: points);
      action(state);
      if (gardenDoc.exists) {
        transaction.update(garden, state.toDocument());
      } else {
        transaction.set(garden, state.toDocument());
      }
      if (state.points != points) {
        transaction.set(
            user, {'points': state.points}, SetOptions(merge: true));
      }
      return state;
    });
  }
}

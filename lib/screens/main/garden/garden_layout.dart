import 'package:langarden_common/data/plant_catalog.dart';

class GardenSlot {
  const GardenSlot(this.id, this.label, this.x, this.y, this.width, this.items);

  final String id;
  final String label;
  final double x;
  final double y;
  final double width;
  final Set<String> items;
}

class GardenDestination {
  const GardenDestination(this.zoneId, this.label);

  final String zoneId;
  final String label;
}

class GardenPassage {
  const GardenPassage(this.x, this.y, this.destinations);

  final double x;
  final double y;
  final List<GardenDestination> destinations;
}

class GardenZone {
  const GardenZone({
    required this.id,
    required this.title,
    required this.background,
    required this.aspectRatio,
    required this.slots,
    required this.passages,
  });

  final String id;
  final String title;
  final String background;
  final double aspectRatio;
  final List<GardenSlot> slots;
  final List<GardenPassage> passages;
}

const firstYard = GardenZone(
  id: 'first_yard',
  title: '첫 마당',
  background: 'assets/garden/first_yard.webp',
  aspectRatio: 2 / 3,
  slots: [
    GardenSlot('bed_left', '화단 왼쪽', .55, .443, .24, {'rose'}),
    GardenSlot('bed_right', '화단 오른쪽', .77, .463, .26, {'rose'}),
    GardenSlot('lawn_back', '잔디 안쪽', .83, .627, .32, {'bench'}),
    GardenSlot('lawn_front', '잔디 앞쪽', .62, .802, .33, {'bench'}),
    GardenSlot('lawn_corner', '잔디 모퉁이', .86, .888, .26, {'rose', 'tree'}),
  ],
  passages: [
    GardenPassage(.317, .237, [
      GardenDestination('pond', '연못'),
      GardenDestination('greenhouse', '온실'),
    ]),
  ],
);

const gardenZones = {'first_yard': firstYard};

String gardenItemType(String type) => type == 'flower_pot' ? 'rose' : type;

String? gardenItemArt(String type, [int growth = 0]) {
  switch (type) {
    case 'rose':
      return 'assets/garden/rose.webp';
    case 'bench':
      return 'assets/garden/bench.webp';
    default:
      final stages = plantCatalog[type]?.stages;
      if (stages == null || stages.isEmpty) return null;
      return stages[growth.clamp(0, stages.length - 1)];
  }
}

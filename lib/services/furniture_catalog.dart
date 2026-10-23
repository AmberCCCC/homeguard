// Furniture catalogue for the AI Floor Plan (Use Cases 4.3.8 / 4.3.9).
//
// Every furniture type has a real-world footprint and height in metres,
// so the 2D plan and the 3D view can both draw it to scale. Sizes follow
// common residential furniture dimensions (the same ones used by the
// open-source house-planner project this plan's look is modelled on).

import '../models/models.dart';

class FurnitureDef {
  final String type;
  final String name;
  final String category; // bedroom | living | kitchen | bathroom | other
  final double w; // width along the item's front, metres
  final double d; // depth, back to front, metres
  final double h; // height, metres

  const FurnitureDef(this.type, this.name, this.category, this.w, this.d, this.h);
}

const List<FurnitureDef> kFurnitureCatalog = [
  FurnitureDef('bed-1600', 'Double bed', 'bedroom', 1.7, 2.1, 1.0),
  FurnitureDef('bed-900', 'Single bed', 'bedroom', 1.0, 2.1, 0.9),
  FurnitureDef('nightstand', 'Nightstand', 'bedroom', 0.45, 0.4, 0.55),
  FurnitureDef('wardrobe', 'Wardrobe', 'bedroom', 1.2, 0.6, 2.2),
  FurnitureDef('dresser', 'Dresser', 'bedroom', 1.0, 0.45, 0.85),
  FurnitureDef('sofa', 'Sofa', 'living', 2.2, 0.95, 0.85),
  FurnitureDef('armchair', 'Armchair', 'living', 0.85, 0.85, 0.85),
  FurnitureDef('coffee-table', 'Coffee table', 'living', 1.1, 0.6, 0.45),
  FurnitureDef('tv-stand', 'TV & stand', 'living', 1.6, 0.42, 1.3),
  FurnitureDef('bookcase', 'Bookcase', 'living', 0.8, 0.35, 2.0),
  FurnitureDef('plant', 'Plant', 'living', 0.45, 0.45, 1.2),
  FurnitureDef('kitchen-base', 'Kitchen cabinet', 'kitchen', 0.6, 0.6, 0.9),
  FurnitureDef('kitchen-sink', 'Kitchen sink', 'kitchen', 0.8, 0.6, 0.9),
  FurnitureDef('stove', 'Stove / hob', 'kitchen', 0.6, 0.6, 0.9),
  FurnitureDef('dishwasher', 'Dishwasher', 'kitchen', 0.6, 0.6, 0.9),
  FurnitureDef('fridge', 'Fridge', 'kitchen', 0.6, 0.65, 2.0),
  FurnitureDef('dining-4', 'Dining table (4)', 'kitchen', 1.2, 1.6, 0.75),
  FurnitureDef('chair', 'Chair', 'kitchen', 0.45, 0.52, 0.9),
  FurnitureDef('toilet', 'Toilet', 'bathroom', 0.38, 0.68, 0.78),
  FurnitureDef('washbasin', 'Washbasin', 'bathroom', 0.6, 0.46, 0.85),
  FurnitureDef('bathtub', 'Bathtub', 'bathroom', 1.7, 0.75, 0.6),
  FurnitureDef('shower', 'Shower', 'bathroom', 0.9, 0.9, 2.0),
  FurnitureDef('washer', 'Washing machine', 'bathroom', 0.6, 0.6, 0.85),
  FurnitureDef('desk', 'Desk', 'other', 1.2, 0.6, 0.75),
  FurnitureDef('office-chair', 'Office chair', 'other', 0.65, 0.65, 1.05),
];

final Map<String, FurnitureDef> _byType = {
  for (final d in kFurnitureCatalog) d.type: d,
};

/// Keys saved by earlier versions of the Floor Plan Editor, which only
/// stored a generic icon name.
const Map<String, String> _legacyAliases = {
  'bed': 'bed-1600',
  'tv': 'tv-stand',
  'table': 'dining-4',
  'countertop': 'kitchen-base',
  'sink': 'kitchen-sink',
};

const _generic = FurnitureDef('generic', 'Item', 'other', 0.6, 0.6, 0.8);

String canonicalFurnitureType(String type) => _legacyAliases[type] ?? type;

FurnitureDef furnitureDef(String type) =>
    _byType[canonicalFurnitureType(type)] ?? _generic;

/// The footprint of a placed item in metres, as drawn on the plan (width
/// along x, depth along y) -- swapped when it's rotated 90/270 degrees.
({double w, double d}) furnitureFootprintM(FurniturePlacement f) {
  final def = furnitureDef(f.icon);
  final w = f.widthM ?? def.w;
  final d = f.depthM ?? def.d;
  final sideways = f.rotation % 180 != 0;
  return sideways ? (w: d, d: w) : (w: w, d: d);
}

/// Words the AI Safety Inspector uses to say what a hazard is next to,
/// mapped to the furniture types that count as that object, in order of
/// preference.
const Map<String, List<String>> kHazardAnchorTypes = {
  'stove': ['stove'],
  'sink': ['kitchen-sink', 'washbasin'],
  'fridge': ['fridge'],
  'counter': ['kitchen-base', 'kitchen-sink', 'stove', 'dishwasher'],
  'bed': ['bed-1600', 'bed-900'],
  'nightstand': ['nightstand', 'bed-1600', 'bed-900'],
  'sofa': ['sofa', 'armchair'],
  'tv': ['tv-stand'],
  'desk': ['desk', 'dresser'],
  'table': ['dining-4', 'coffee-table', 'desk'],
  'wardrobe': ['wardrobe', 'dresser', 'bookcase'],
  'bathtub': ['bathtub', 'shower'],
  'shower': ['shower', 'bathtub'],
  'toilet': ['toilet'],
  'washer': ['washer', 'dishwasher'],
};

/// Anchors that aren't a furniture item but a part of the room itself.
const List<String> kRoomAnchors = ['door', 'window', 'ceiling', 'wall'];

List<String> get kAllHazardAnchors =>
    [...kHazardAnchorTypes.keys, ...kRoomAnchors];

/// Typical floor size (metres) per room type, used when the AI can't
/// measure a room from its photo.
const Map<String, ({double w, double d})> kTypicalRoomSizeM = {
  'Living Room': (w: 5.4, d: 4.4),
  'Kitchen': (w: 4.0, d: 3.6),
  'Bedroom': (w: 4.0, d: 3.8),
  'Bathroom': (w: 2.6, d: 2.3),
  'Other': (w: 3.4, d: 3.0),
};

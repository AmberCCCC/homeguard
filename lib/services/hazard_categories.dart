// Fixed hazard categories for the AI Safety Inspector. Every finding gets
// one, alongside its free-text name, so results can be grouped and
// compared -- in particular against hand-labelled photos when evaluating
// detection accuracy (tool/evaluate_hazards.dart). The labelling tool
// (eval/annotate.html) uses the same ids; keep the two lists in sync.

const Map<String, String> kHazardCategories = {
  'fire_heat_source': 'Flammable items (blinds, curtains, paper, oil, '
      'towels) near a flame or heat source; candles; heaters near fabric',
  'gas': 'Gas cylinder, hose or connection problems; gas appliance risks',
  'appliance_heat': 'Heat build-up between appliances: side by side, '
      'stacked, or boxed in without ventilation (e.g. fridge beside oven)',
  'electrical_water': 'An appliance, socket or cable within about 60 cm of '
      'a sink, tap, bath, shower or other water source',
  'electrical_overload': 'Several appliances on one socket, adaptor or '
      'extension; daisy-chained power strips',
  'damaged_wiring': 'Exposed, damaged or frayed wiring, cables or plugs',
  'cable_hazard': 'Cables over heat, pinched behind furniture, under '
      'rugs, or trailing across a walkway',
  'sharp_objects': 'Knives, blades or sharp tools within reach',
  'burn_scald': 'Hot surfaces, kettles, pan handles over the edge, hot '
      'water',
  'slip_trip': 'Wet or slippery floor, loose rugs, clutter on the floor, '
      'no anti-slip mat',
  'tip_over': 'Unanchored tall furniture or TV that could tip, heavy '
      'items stored high',
  'chemicals': 'Cleaning products, medicines or chemicals within reach',
  'blocked_exit': 'Furniture or clutter blocking a door, window or escape '
      'path',
  'ventilation_mould': 'Poor ventilation, damp or mould',
  'missing_smoke_alarm': 'No smoke or heat alarm visible',
  'missing_fire_extinguisher': 'No fire extinguisher or fire blanket '
      'visible',
  'other': 'Anything that fits none of the above',
};

/// Categories that are about something absent, which therefore have no
/// location in the photo.
const Set<String> kMissingEquipmentCategories = {
  'missing_smoke_alarm',
  'missing_fire_extinguisher',
};

/// The category list as prompt text: "- id: description" per line.
String hazardCategoriesPromptList() =>
    kHazardCategories.entries.map((e) => '- ${e.key}: ${e.value}').join('\n');

/// The category to store for a finding: the model's choice, except that
/// a finding about missing safety equipment that the model filed under
/// "other" (or left empty) gets its proper category when its name says
/// plainly what it is -- models sometimes name it right but pick the
/// catch-all category.
String normalizeHazardCategory(String? category, String name) {
  final c = category ?? 'other';
  if (c != 'other') return c;
  final n = name.toLowerCase();
  if (RegExp(r'smoke|heat (alarm|detector)').hasMatch(n) &&
      RegExp(r'alarm|detector').hasMatch(n)) {
    return 'missing_smoke_alarm';
  }
  if (RegExp(r'extinguisher|fire blanket').hasMatch(n)) {
    return 'missing_fire_extinguisher';
  }
  return c;
}

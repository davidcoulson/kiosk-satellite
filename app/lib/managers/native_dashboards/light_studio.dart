/// The logic of the Light studio card, ported from light-studio-card
/// (github.com/davidcoulson/light-studio-card): what a light (or the parts
/// of one bulb) supports, its presets, the warmth suggested for the hour,
/// the theme a card wears today and the calls that move between parts.
/// No widgets here, so all of it is tested without a dashboard.
library;

import 'entity_store.dart';

const _colorModes = {'hs', 'xy', 'rgb', 'rgbw', 'rgbww'};

num? _num(Object? v) => v is num && v.isFinite ? v : null;

/// "No effect" is `None` on most lights and `off` on some (Hue).
bool noEffect(Object? e) =>
    e == null ||
    e == '' ||
    RegExp(r'^(none|off)$', caseSensitive: false).hasMatch('$e');

/// The effects a light offers, its own "no effect" entry left out.
List<String> lightEffects(Map<String, Object?> a) => [
  for (final e in (a['effect_list'] as List? ?? const []))
    if (e is String && !noEffect(e)) e,
];

/// The light's own "no effect" entry, when it lists one.
String? effectOffName(Map<String, Object?> a) {
  for (final e in (a['effect_list'] as List? ?? const [])) {
    if (e is String && noEffect(e)) return e;
  }
  return null;
}

/// What a light supports.
class LightCaps {
  const LightCaps({
    this.dim = false,
    this.ct = false,
    this.color = false,
    this.fx = false,
    this.kmin = 2000,
    this.kmax = 6500,
  });

  factory LightCaps.of(Map<String, Object?> a) {
    final modes = (a['supported_color_modes'] as List? ?? const [])
        .whereType<String>();
    final lo = _num(a['min_color_temp_kelvin'])?.round() ?? 2000;
    final hi = _num(a['max_color_temp_kelvin'])?.round() ?? 6500;
    return LightCaps(
      dim: modes.any((m) => m != 'onoff'),
      ct: modes.contains('color_temp'),
      color: modes.any(_colorModes.contains),
      fx: lightEffects(a).isNotEmpty,
      kmin: hi > lo ? lo : 2000,
      kmax: hi > lo ? hi : 6500,
    );
  }

  final bool dim, ct, color, fx;
  final int kmin, kmax;
}

/// A light's brightness in percent, 0 while off.
int brightnessPct(EntityState s) {
  if (s.state != 'on') return 0;
  final b = _num(s.attributes['brightness']) ?? 255;
  return (b / 2.55).round().clamp(1, 100);
}

/// Which part drives each tab (`ct`, `color`, `fx`): the first that supports it.
Map<String, String> partOwners(List<EntityState> parts) {
  final own = <String, String>{};
  for (final s in parts) {
    final c = LightCaps.of(s.attributes);
    if (c.ct) own.putIfAbsent('ct', () => s.entityId);
    if (c.color) own.putIfAbsent('color', () => s.entityId);
    if (c.fx) own.putIfAbsent('fx', () => s.entityId);
  }
  return own;
}

/// Each part's name without the words all parts share:
/// "Office Center Lights" -> "Center".
List<String> partLabels(List<String> names) {
  final words = [for (final n in names) n.split(RegExp(r'\s+'))];
  bool common(String w) => words.every((ws) => ws.contains(w));
  return [
    for (final (i, n) in names.indexed)
      words[i].where((w) => !common(w)).join(' ').ifEmpty(n),
  ];
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// The part the card shows: the lit one, else the one used last, else the
/// first that can come on, else the first.
EntityState activePart(List<EntityState> parts, String? last) =>
    parts.where((s) => s.state == 'on').firstOrNull ??
    parts
        .where((s) => s.entityId == last && s.state != 'unavailable')
        .firstOrNull ??
    parts.where((s) => s.state != 'unavailable').firstOrNull ??
    parts.first;

/// The capabilities of all [parts] together: dimming from the [active]
/// one, each tab from its owner.
LightCaps combinedCaps(List<EntityState> parts, EntityState active) {
  final own = partOwners(parts);
  final ct = own['ct'] == null
      ? null
      : LightCaps.of(
          parts.firstWhere((s) => s.entityId == own['ct']).attributes,
        );
  return LightCaps(
    dim: LightCaps.of(active.attributes).dim,
    ct: own['ct'] != null,
    color: own['color'] != null,
    fx: own['fx'] != null,
    kmin: ct?.kmin ?? 2000,
    kmax: ct?.kmax ?? 6500,
  );
}

/// The presets a light gets when the card sets none.
List<Map<String, Object?>> defaultPresets(LightCaps c) {
  int k(int v) => v.clamp(c.kmin, c.kmax);
  if (c.ct) {
    final all = <Map<String, Object?>>[
      if (c.color)
        {
          'name': 'Sunset',
          'brightness': 90,
          'color': [23, 95],
        },
      {'name': 'Focus', 'brightness': 100, 'kelvin': k(5000)},
      {'name': 'Desk work', 'brightness': 80, 'kelvin': k(4000)},
      {'name': 'Reading', 'brightness': 70, 'kelvin': k(3500)},
      {'name': 'Evening', 'brightness': 50, 'kelvin': k(2700)},
      {'name': 'Night', 'brightness': 10, 'kelvin': k(2200)},
    ];
    // A narrow bulb clamps several to one kelvin: keep the last (Night).
    return [
      for (final (i, p) in all.indexed)
        if (p['kelvin'] == null ||
            all.lastIndexWhere((q) => q['kelvin'] == p['kelvin']) == i)
          p,
    ];
  }
  if (c.color) {
    return [
      {
        'name': 'Bright',
        'brightness': 100,
        'color': [0, 0],
      },
      {
        'name': 'Sunset',
        'brightness': 80,
        'color': [23, 95],
      },
      {
        'name': 'Ocean',
        'brightness': 60,
        'color': [200, 80],
      },
      {
        'name': 'Night',
        'brightness': 10,
        'color': [20, 90],
      },
    ];
  }
  if (!c.dim) {
    return [
      {'name': 'On'},
    ];
  }
  return [
    {'name': 'Bright', 'brightness': 100},
    {'name': 'Dim', 'brightness': 50},
    {'name': 'Night', 'brightness': 10},
  ];
}

/// The card's `presets` that can be read, else the defaults.
List<Map<String, Object?>> cardPresets(Object? config, LightCaps c) {
  final list = [
    if (config is List)
      for (final p in config)
        if (p is Map && p['name'] is String) p.cast<String, Object?>(),
  ];
  return list.isEmpty ? defaultPresets(c) : list;
}

/// A preset's `color` as hue and saturation, or null.
(double, double)? presetHs(Map<String, Object?> p) {
  final c = p['color'];
  if (c is List && c.length == 2 && c.every((v) => v is num)) {
    return ((c[0] as num).toDouble(), (c[1] as num).toDouble());
  }
  return null;
}

/// Whether [s] shows what [p] sets, within a little.
bool presetMatches(Map<String, Object?> p, EntityState? s) {
  if (s == null || s.state != 'on') return false;
  final a = s.attributes;
  final b = _num(p['brightness']);
  if (b != null && (brightnessPct(s) - b).abs() > 2) return false;
  if (p['effect'] is String) return a['effect'] == p['effect'];
  if (!noEffect(a['effect'])) return false;
  final k = _num(p['kelvin']);
  if (k != null) {
    return a['color_mode'] == 'color_temp' &&
        ((_num(a['color_temp_kelvin']) ?? 0) - k).abs() <= 60;
  }
  final hs = presetHs(p);
  if (hs != null) {
    final now = a['hs_color'];
    if (now is! List || now.length < 2 || a['color_mode'] == 'color_temp') {
      return false;
    }
    final h = _num(now[0]) ?? 0, sat = _num(now[1]) ?? 0;
    final dh = (h - hs.$1).abs();
    return (hs.$2 < 5 || (dh < 360 - dh ? dh : 360 - dh) <= 4) &&
        (sat - hs.$2).abs() <= 4;
  }
  return true;
}

/// What a preset sets beyond brightness: `fx`, `ct`, `color` or null, and
/// only when a part supports it.
String? presetKind(
  Map<String, Object?> p,
  Map<String, String> own,
  EntityState? Function(String id) state,
) {
  final fx = own['fx'];
  final effects = fx == null
      ? const <String>[]
      : lightEffects(state(fx)?.attributes ?? const {});
  if (p['effect'] is String && effects.contains(p['effect'])) return 'fx';
  if (_num(p['kelvin']) != null && own['ct'] != null) return 'ct';
  if (presetHs(p) != null && own['color'] != null) return 'color';
  return null;
}

/// The `light.turn_on` data a preset sends to its part ([stopFx] is the
/// effect-off entry for that part, when it runs an effect).
Map<String, Object?> presetData(
  Map<String, Object?> p,
  String? kind,
  LightCaps c,
  Map<String, Object?> stopFx,
) => {
  if (kind == 'fx') 'effect': p['effect'] else ...stopFx,
  if (_num(p['brightness']) case final b?) 'brightness_pct': b.round(),
  if (kind == 'ct')
    'color_temp_kelvin': _num(p['kelvin'])!.round().clamp(c.kmin, c.kmax),
  if (kind == 'color') 'hs_color': [presetHs(p)!.$1, presetHs(p)!.$2],
};

/// `{effect: <off>}` when [s] runs an effect and lists a way to stop it,
/// so a colour or warmth change shows.
Map<String, Object?> stopEffect(EntityState? s) {
  final a = s?.attributes ?? const <String, Object?>{};
  final off = effectOffName(a);
  return !noEffect(a['effect']) && off != null ? {'effect': off} : const {};
}

/// A preset's small tag: FX, its kelvin, HSI or its brightness.
String presetTag(Map<String, Object?> p) {
  if (p['effect'] != null) return 'FX';
  if (_num(p['kelvin']) case final k?) return '${k.round()} K';
  if (presetHs(p) != null) return 'HSI';
  if (_num(p['brightness']) case final b?) return '${b.round()}%';
  return '';
}

/// The warmth suggested for [hour], within the light's range.
int recommendedKelvin(int hour, LightCaps c) {
  final k = hour < 6
      ? 2200
      : hour < 9
      ? 4000
      : hour < 17
      ? 5000
      : hour < 20
      ? 3500
      : hour < 22
      ? 2700
      : 2200;
  return k.clamp(c.kmin, c.kmax);
}

/// The warmth anchors on the slider, and the names of warmths.
const kelvinAnchors = [2200, 2700, 4000, 5000, 6500];
String kelvinName(int k) => k <= 2400
    ? 'Candle'
    : k <= 3200
    ? 'Warm'
    : k <= 4200
    ? 'Neutral'
    : k <= 5500
    ? 'Cool'
    : 'Daylight';

/// The swatches on the Color tab, by name and hue.
const colorSwatches = [
  ('Red', 0),
  ('Orange', 23),
  ('Amber', 40),
  ('Green', 120),
  ('Cyan', 185),
  ('Blue', 230),
  ('Violet', 275),
  ('Magenta', 310),
];

String hueName(double h) {
  const names = [
    (12, 'Red'),
    (35, 'Orange'),
    (50, 'Amber'),
    (68, 'Yellow'),
    (160, 'Green'),
    (200, 'Cyan'),
    (255, 'Blue'),
    (290, 'Violet'),
    (340, 'Magenta'),
    (361, 'Red'),
  ];
  final x = ((h % 360) + 360) % 360;
  return names.firstWhere((n) => x < n.$1).$2;
}

/// The themes a card can ask for by name. `skin` wears the dashboard's
/// skin; `auto` is midnight in dark mode and paper in light.
const lightStudioThemes = [
  'skin',
  'glass',
  'midnight',
  'paper',
  'ember',
  'ocean',
  'forest',
  'contrast',
  'thanksgiving',
  'christmas',
  'winter',
  'newyear',
  'birthday',
  'auto',
  'us-holiday',
];

/// The seasonal theme for [d] under `us-holiday`: thanksgiving from
/// 1 November to Thanksgiving Day (the fourth Thursday), christmas to
/// 25 December, newyear on 31 December and 1 January, winter on the other
/// days to the end of February, null the rest of the year.
String? holidayTheme(DateTime d) {
  final m = d.month, day = d.day;
  // DateTime.weekday: Monday 1 … Sunday 7; Thursday is 4.
  final first = DateTime(d.year, 11, 1).weekday;
  final thanksgiving = 1 + (4 - first + 7) % 7 + 21;
  if (m == 11) return day <= thanksgiving ? 'thanksgiving' : 'christmas';
  if (m == 12) {
    return day <= 25
        ? 'christmas'
        : day == 31
        ? 'newyear'
        : 'winter';
  }
  if (m == 1 && day == 1) return 'newyear';
  return m <= 2 ? 'winter' : null;
}

/// The theme a card wears on [d]: birthday on a date in `birthdays`, else
/// its `theme`, with `us-holiday` and `auto` worked out. `skin` (and any
/// name it does not know) wears the dashboard's skin.
String themeFor(Map<String, Object?> config, DateTime d, {required bool dark}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final mmdd = '${two(d.month)}-${two(d.day)}';
  final birthdays = config['birthdays'];
  if (birthdays is List && birthdays.contains(mmdd)) return 'birthday';
  var t = config['theme'] is String ? config['theme'] as String : 'skin';
  if (t == 'us-holiday') t = holidayTheme(d) ?? 'auto';
  if (t == 'auto') return dark ? 'midnight' : 'paper';
  return lightStudioThemes.contains(t) ? t : 'skin';
}

/// The calls that move a card to part [id] with [data]: turn it on, and
/// turn off the other lit parts (and one still on its way). Moving keeps
/// the brightness [pct]. Null when the part is gone or cannot come on, so
/// the lit part is never darkened for it.
({Map<String, Object?> on, List<String> off, List<String> lit})? switchPlan({
  required List<EntityState> parts,
  required String id,
  required Map<String, Object?> data,
  required int pct,
  String? pending,
}) {
  final target = parts.where((s) => s.entityId == id).firstOrNull;
  if (target == null || target.state == 'unavailable') return null;
  final lit = [
    for (final s in parts)
      if (s.entityId != id && s.state == 'on') s.entityId,
  ];
  final off = [
    ...lit,
    if (pending != null && pending != id && !lit.contains(pending)) pending,
  ];
  final on = {...data};
  // Nothing lit yet (a part still on its way reads 0%): no level to keep,
  // and 0 would turn the new part off.
  if (off.isNotEmpty && on['brightness_pct'] == null && pct > 0) {
    on['brightness_pct'] = pct;
  }
  // An on/off part takes no level.
  if (!LightCaps.of(target.attributes).dim) on.remove('brightness_pct');
  return (on: on, off: off, lit: lit);
}

/// Presets as the card editors show them, one a line:
/// `Focus | 100% | 5000 K`, `Sunset | 90% | 23/95` (hue/saturation) or
/// `Candle | 40% | Candle Flicker` (an effect).
String presetsText(Object? presets) => [
  if (presets is List)
    for (final p in presets)
      if (p is Map && p['name'] is String)
        [
          p['name'],
          if (_num(p['brightness']) case final b?) '${b.round()}%',
          if (_num(p['kelvin']) case final k?) '${k.round()} K',
          if (presetHs(p.cast<String, Object?>()) case (final h, final s))
            '${_short(h)}/${_short(s)}',
          if (p['effect'] is String) p['effect'],
        ].join(' | '),
].join('\n');

String _short(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

/// [text] in the form of [presetsText] read back. Lines without a name
/// are left out.
List<Map<String, Object?>> parsePresets(String text) => [
  for (final line in text.split('\n'))
    if (line.split('|').map((f) => f.trim()).toList() case [
      final name,
      ...final rest,
    ] when name.isNotEmpty)
      {
        'name': name,
        for (final f in rest)
          if (RegExp(r'^(\d+)\s*%$').firstMatch(f) case final m?)
            'brightness': int.parse(m[1]!).clamp(0, 100)
          else if (RegExp(r'^(\d+)\s*K$', caseSensitive: false).firstMatch(f)
              case final m?)
            'kelvin': int.parse(m[1]!)
          else if (RegExp(
                r'^(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)$',
              ).firstMatch(f)
              case final m?)
            'color': [num.parse(m[1]!), num.parse(m[2]!)]
          else if (f.isNotEmpty)
            'effect': f,
      },
];

/// Favorites as the card editors show them, one a line:
/// `Jazz | library://playlist/12 | playlist`.
String favoritesText(Object? favorites) => [
  if (favorites is List)
    for (final f in favorites)
      if (f is Map && f['name'] is String && f['media_content_id'] is String)
        [
          f['name'],
          f['media_content_id'],
          if (f['media_content_type'] is String) f['media_content_type'],
        ].join(' | '),
].join('\n');

List<Map<String, Object?>> parseFavorites(String text) => [
  for (final line in text.split('\n'))
    if (line.split('|').map((f) => f.trim()).toList() case [
      final name,
      final id,
      ...final rest,
    ] when name.isNotEmpty && id.isNotEmpty)
      {
        'name': name,
        'media_content_id': id,
        if (rest.firstOrNull case final t? when t.isNotEmpty)
          'media_content_type': t,
      },
];

/// `birthdays` from the editors' text: the MM-DD dates in it.
List<String> parseBirthdays(String text) => [
  for (final m in RegExp(
    r'\b(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])\b',
  ).allMatches(text))
    m[0]!,
];

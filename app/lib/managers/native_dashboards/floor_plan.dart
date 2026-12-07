import 'dart:ui' show Offset;

/// The most rooms a floor plan holds, and points in one room: a house plan,
/// not a drawing program.
const maxFloorRooms = 100;
const maxRoomPoints = 200;

/// A room of a floor plan: the polygon, in image-relative coordinates from
/// 0 to 1 (x across, y down), and the area it is for.
class FloorRoom {
  const FloorRoom(this.key, this.points);

  /// The area id or name the card named it by.
  final String key;
  final List<Offset> points;

  /// What entity states are compared with: `Great Room`, `great_room` and
  /// `great-room` are one room.
  String get match => roomMatch(key);

  /// Where a marker for the room goes: the mean of its corners, which for
  /// the convex rooms of a house plan is inside it. A concave room is
  /// drawn with the marker at its first corner's side, so it still shows.
  Offset get center {
    final mean = points.reduce((a, b) => a + b) / points.length.toDouble();
    return contains(mean) ? mean : points.first;
  }

  /// Whether [p] is inside the polygon (even-odd rule).
  bool contains(Offset p) {
    var inside = false;
    for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
      final a = points[i], b = points[j];
      if ((a.dy > p.dy) != (b.dy > p.dy) &&
          p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
        inside = !inside;
      }
    }
    return inside;
  }
}

/// [value] lowercased with everything but letters and digits dropped.
String roomMatch(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// The rooms of a card's `rooms`: a map from area id or name to a list of
/// points, each `[x, y]` or `{x: , y: }`. A room with fewer than three
/// points, a point outside 0 to 1, or a number that is not one is left out
/// rather than drawn wrong.
List<FloorRoom> parseFloorRooms(Object? raw) {
  if (raw is! Map) return const [];
  final rooms = <FloorRoom>[];
  for (final MapEntry(:key, :value) in raw.entries) {
    if (rooms.length >= maxFloorRooms) break;
    if (key is! String || key.trim().isEmpty || value is! List) continue;
    if (value.length < 3 || value.length > maxRoomPoints) continue;
    final points = <Offset>[];
    for (final p in value) {
      final point = _point(p);
      if (point == null) break;
      points.add(point);
    }
    if (points.length == value.length) rooms.add(FloorRoom(key, points));
  }
  return rooms;
}

Offset? _point(Object? p) {
  final x = p is List && p.length == 2
      ? p[0]
      : p is Map
      ? p['x']
      : null;
  final y = p is List && p.length == 2 ? p[1] : (p is Map ? p['y'] : null);
  if (x is! num || y is! num) return null;
  if (!x.isFinite || !y.isFinite || x < 0 || x > 1 || y < 0 || y > 1) {
    return null;
  }
  return Offset(x.toDouble(), y.toDouble());
}

/// The room whose area [value] names, or null. [value] is an entity's
/// state or the attribute the card reads.
FloorRoom? roomNamed(List<FloorRoom> rooms, Object? value) {
  final m = roomMatch('${value ?? ''}');
  if (m.isEmpty) return null;
  for (final r in rooms) {
    if (r.match == m) return r;
  }
  return null;
}

/// The room [p] is in, or null.
FloorRoom? roomAt(List<FloorRoom> rooms, Offset p) {
  for (final r in rooms) {
    if (r.contains(p)) return r;
  }
  return null;
}

/// The position an entity reports, from its [xKey] and [yKey] attributes in
/// 0 to 1 across the image, or null when it has none.
Offset? floorPosition(
  Map<String, Object?> attributes,
  String xKey,
  String yKey,
) {
  final x = attributes[xKey], y = attributes[yKey];
  final dx = x is num ? x : num.tryParse('$x');
  final dy = y is num ? y : num.tryParse('$y');
  if (dx == null || dy == null) return null;
  return _point([dx, dy]);
}

/// How a plan is drawn: `white` is the blueprint on white, `blue` the same
/// plan white on blue, and `auto` picks blue on a dark skin and white on a
/// light one.
String floorLookOf(Object? v) => switch (v) {
  'white' || 'blue' => v as String,
  _ => 'auto',
};

/// A floor of the plan: its picture (white and, if it has one, blue) and its
/// rooms.
class FloorPlanFloor {
  const FloorPlanFloor(
    this.name,
    this.image,
    this.rooms, [
    this.imageBlue = '',
  ]);
  final String name;
  final String image;
  final String imageBlue;
  final List<FloorRoom> rooms;

  /// The picture for [look] (`white` or `blue`), the other one when this
  /// floor has only one.
  String imageFor(String look) {
    final blue = imageBlue.trim().isNotEmpty;
    final white = image.trim().isNotEmpty;
    if (look == 'blue') return blue || !white ? imageBlue : image;
    return white || !blue ? image : imageBlue;
  }
}

/// The floors of a card: its `floors`, a list of `{name, image, image_blue,
/// rooms}` or a map from the name to `{image, image_blue, rooms}`, or its
/// own `image` and `rooms` as the one floor.
List<FloorPlanFloor> parseFloors(Map<String, Object?> config) {
  final floors = <FloorPlanFloor>[];
  FloorPlanFloor floor(String name, Object? f) {
    final m = f is Map ? f : const {};
    return FloorPlanFloor(
      name,
      '${m['image'] ?? ''}',
      parseFloorRooms(m['rooms']),
      '${m['image_blue'] ?? ''}',
    );
  }

  switch (config['floors']) {
    case final List list:
      for (final f in list.take(10)) {
        if (f is Map) floors.add(floor('${f['name'] ?? ''}', f));
      }
    case final Map map:
      for (final e in map.entries.take(10)) {
        floors.add(floor('${e.key}', e.value));
      }
  }
  if (floors.isEmpty) {
    floors.add(
      FloorPlanFloor(
        '',
        '${config['image'] ?? ''}',
        parseFloorRooms(config['rooms']),
        '${config['image_blue'] ?? ''}',
      ),
    );
  }
  return floors;
}

/// One tracked entity as the plan shows it.
class FloorMark {
  const FloorMark({
    required this.entity,
    required this.label,
    this.room,
    this.at,
    this.picture,
  });

  final String entity;

  /// The name to show: the card's name for it, else the entity's.
  final String label;

  /// The room to highlight, from the state or the attribute, or the room
  /// the position falls in.
  final FloorRoom? room;

  /// Where to draw its dot: its reported position, else null.
  final Offset? at;
  final String? picture;

  /// The initial a dot with no picture shows.
  String get initial {
    final s = label.trim();
    return s.isEmpty ? '?' : s.substring(0, 1).toUpperCase();
  }
}

/// The mark for one tracked entity on [rooms]. [value] is what names the
/// room (the state, or the attribute the card reads), [attributes] the
/// entity's, for its position and picture.
FloorMark floorMark({
  required String entity,
  required String label,
  required List<FloorRoom> rooms,
  required Object? value,
  required Map<String, Object?> attributes,
  String xKey = 'x',
  String yKey = 'y',
  String? picture,
}) {
  final at = floorPosition(attributes, xKey, yKey);
  return FloorMark(
    entity: entity,
    label: label,
    room: roomNamed(rooms, value) ?? (at == null ? null : roomAt(rooms, at)),
    at: at,
    picture: picture ?? attributes['entity_picture'] as String?,
  );
}

/// The floor to show: the first one where a mark has a room, else the
/// first. [marksOf] gives each floor's marks.
int floorToShow(List<List<FloorMark>> marksOf) {
  for (var i = 0; i < marksOf.length; i++) {
    if (marksOf[i].any((m) => m.room != null)) return i;
  }
  return 0;
}

/// [name] as one safe file name for an uploaded picture: its last path part
/// with anything but letters, digits, dot, dash and underscore made `_`.
/// Empty for a name with nothing usable, or one that starts with a dot.
String dashboardImageName(String name) {
  final last = name.split(RegExp(r'[/\\]')).last;
  final safe = last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return safe.startsWith('.') || safe.length > 100 ? '' : safe;
}

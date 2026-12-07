import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/managers/native_dashboards/floor_plan.dart';

/// The floor plan card's geometry: which room an entity is in, where its
/// dot goes, and which floor is shown.
void main() {
  imageNames();
  final rooms = parseFloorRooms({
    'great_room': [
      [0.0, 0.0],
      [0.5, 0.0],
      [0.5, 0.5],
      [0.0, 0.5],
    ],
    'Dining Room': [
      {'x': 0.5, 'y': 0.0},
      {'x': 1.0, 'y': 0.0},
      {'x': 1.0, 'y': 0.5},
      {'x': 0.5, 'y': 0.5},
    ],
  });

  group('rooms', () {
    test('both point forms parse', () => expect(rooms, hasLength(2)));

    test('a bad room is left out, not drawn wrong', () {
      final parsed = parseFloorRooms({
        'two_points': [
          [0, 0],
          [1, 1],
        ],
        'off_the_image': [
          [0, 0],
          [2, 0],
          [1, 1],
        ],
        'not_numbers': [
          ['a', 'b'],
          [0, 0],
          [1, 1],
        ],
        'fine': [
          [0, 0],
          [1, 0],
          [1, 1],
        ],
        '': [
          [0, 0],
          [1, 0],
          [1, 1],
        ],
      });
      expect(parsed.map((r) => r.key), ['fine']);
      expect(parseFloorRooms('nope'), isEmpty);
      expect(parseFloorRooms(null), isEmpty);
    });

    test('a polygon holds the points inside it and not outside', () {
      final l = FloorRoom('l', const [
        Offset(0, 0),
        Offset(1, 0),
        Offset(1, .4),
        Offset(.4, .4),
        Offset(.4, 1),
        Offset(0, 1),
      ]);
      expect(l.contains(const Offset(.2, .8)), isTrue);
      expect(l.contains(const Offset(.8, .2)), isTrue);
      expect(l.contains(const Offset(.8, .8)), isFalse);
      expect(roomAt(rooms, const Offset(.7, .2))!.key, 'Dining Room');
      expect(roomAt(rooms, const Offset(.7, .9)), isNull);
    });

    test('a marker stays inside a concave room', () {
      final l = FloorRoom('l', const [
        Offset(0, 0),
        Offset(1, 0),
        Offset(1, .2),
        Offset(.2, .2),
        Offset(.2, 1),
        Offset(0, 1),
      ]);
      expect(l.contains(l.center), isTrue);
      expect(rooms.first.center, const Offset(.25, .25));
    });
  });

  group('matching', () {
    test('an area id and an area name are the same room', () {
      expect(roomNamed(rooms, 'Great Room')!.key, 'great_room');
      expect(roomNamed(rooms, 'great_room')!.key, 'great_room');
      expect(roomNamed(rooms, 'dining-room')!.key, 'Dining Room');
      expect(roomNamed(rooms, 'Kitchen'), isNull);
      expect(roomNamed(rooms, 'home'), isNull);
      expect(roomNamed(rooms, null), isNull);
      expect(roomNamed(rooms, ''), isNull);
    });
  });

  group('marks', () {
    FloorMark mark(Object? value, [Map<String, Object?> attrs = const {}]) =>
        floorMark(
          entity: 'sensor.socks',
          label: 'socks',
          rooms: rooms,
          value: value,
          attributes: attrs,
        );

    test('the state names the room, with no dot', () {
      final m = mark('Great Room');
      expect(m.room!.key, 'great_room');
      expect(m.at, isNull);
      expect(m.initial, 'S');
    });

    test('a position places the dot and finds the room by itself', () {
      final m = mark('home', {'x': 0.7, 'y': 0.25});
      expect(m.at, const Offset(.7, .25));
      expect(m.room!.key, 'Dining Room');
    });

    test('a picture of its own wins over the entity\'s', () {
      FloorMark withPicture(String? picture) => floorMark(
        entity: 'sensor.socks',
        label: 'socks',
        rooms: rooms,
        value: 'Great Room',
        attributes: const {'entity_picture': '/sensor.png'},
        picture: picture,
      );
      expect(withPicture('/person.png').picture, '/person.png');
      expect(withPicture(null).picture, '/sensor.png');
    });

    test('the name wins over the position', () {
      final m = mark('Great Room', {'x': 0.7, 'y': 0.25});
      expect(m.room!.key, 'great_room');
      expect(m.at, const Offset(.7, .25));
    });

    test('positions outside the image or not numbers draw no dot', () {
      expect(mark('x', {'x': 1.5, 'y': 0.2}).at, isNull);
      expect(mark('x', {'x': 'left', 'y': 0.2}).at, isNull);
      expect(mark('x', {'x': 0.2}).at, isNull);
      expect(
        floorPosition({'px': '0.1', 'py': 0.9}, 'px', 'py'),
        const Offset(.1, .9),
      );
    });
  });

  group('floors', () {
    test('a card without floors is one floor', () {
      final floors = parseFloors({
        'image': '/local/plan.png',
        'rooms': {
          'a': [
            [0, 0],
            [1, 0],
            [1, 1],
          ],
        },
      });
      expect(floors.single.image, '/local/plan.png');
      expect(floors.single.rooms, hasLength(1));
    });

    test('a floor map, and the white and blue pictures', () {
      final floors = parseFloors({
        'floors': {
          'Ground Floor': {'image': 'g.png', 'image_blue': 'g-blue.png'},
          'Basement': {'image': 'b.png'},
        },
      });
      expect(floors.map((f) => f.name), ['Ground Floor', 'Basement']);
      expect(floors[0].imageFor('blue'), 'g-blue.png');
      expect(floors[0].imageFor('white'), 'g.png');
      // Only one picture: it serves both looks.
      expect(floors[1].imageFor('blue'), 'b.png');
      expect(floorLookOf('blue'), 'blue');
      expect(floorLookOf('pink'), 'auto');
    });

    test('the floor with a lit room is shown', () {
      final floors = parseFloors({
        'floors': [
          {
            'name': 'Down',
            'image': 'd.png',
            'rooms': {
              'great_room': [
                [0, 0],
                [1, 0],
                [1, 1],
              ],
            },
          },
          {
            'name': 'Up',
            'image': 'u.png',
            'rooms': {
              'catwalk': [
                [0, 0],
                [1, 0],
                [1, 1],
              ],
            },
          },
        ],
      });
      FloorMark on(FloorPlanFloor f, String where) => floorMark(
        entity: 'e',
        label: 'e',
        rooms: f.rooms,
        value: where,
        attributes: const {},
      );
      expect(
        floorToShow([
          for (final f in floors) [on(f, 'Catwalk')],
        ]),
        1,
      );
      expect(
        floorToShow([
          for (final f in floors) [on(f, 'Great Room')],
        ]),
        0,
      );
      // Nowhere known: the first floor.
      expect(
        floorToShow([
          for (final f in floors) [on(f, 'Garage')],
        ]),
        0,
      );
    });
  });
}

void imageNames() {
  test('an uploaded picture keeps only a safe file name', () {
    expect(dashboardImageName('plan.png'), 'plan.png');
    expect(dashboardImageName('../../etc/passwd'), 'passwd');
    expect(dashboardImageName(r'C:\Users\me\My Plan.JPG'), 'My_Plan.JPG');
    expect(dashboardImageName('.hidden.png'), '');
    expect(dashboardImageName(''), '');
  });
}

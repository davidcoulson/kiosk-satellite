import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kiosk_satellite/managers/calendar/calendar_model.dart';
import 'package:kiosk_satellite/managers/native_dashboards/drive_time.dart';
import 'package:shared_preferences/shared_preferences.dart';

CalendarEvent event(DateTime start, {bool allDay = false, String loc = 'x'}) =>
    CalendarEvent(
      summary: 'e',
      start: start,
      end: start.add(const Duration(hours: 1)),
      allDay: allDay,
      calendars: const ['calendar.a'],
      location: loc,
    );

void main() {
  test('addresses are told from room codes and links', () {
    expect(looksLikeAddress('1234 Main St, Cleveland, OH 44114, USA'), isTrue);
    expect(looksLikeAddress('22 Silver Tree Trl'), isTrue);
    for (final no in [
      'RM CAE 0120',
      'Room 101',
      'https://zoom.us/j/123',
      'Zoom',
      'Microsoft Teams Meeting',
      'meet.google.com/abc',
      'Online',
      '',
    ]) {
      expect(looksLikeAddress(no), isFalse, reason: no);
    }
  });

  test('a named place can be driven to, a code or a call cannot', () {
    expect(isDrivable('North Royalton High School'), isTrue);
    expect(isDrivable('22 Silver Tree Trl'), isTrue);
    for (final no in [
      'RM CAE 0120',
      'Room 101',
      'Zoom',
      'Microsoft Teams Meeting',
      'Remote',
      'TBD',
      'Gym',
      '',
    ]) {
      expect(isDrivable(no), isFalse, reason: no);
    }
  });

  test('a name over an address is looked up by the address', () {
    const place =
        'North Royalton High School\n14713 Ridge Rd, North Royalton, OH  44133';
    expect(travelQuery(place), '14713 Ridge Rd, North Royalton, OH  44133');
    expect(
      travelQuery('North Royalton High School'),
      'North Royalton High School',
    );
    expect(isDrivable(place), isTrue);
  });

  test('online meetings are told from places', () {
    expect(isOnlineMeeting('https://zoom.us/j/1'), isTrue);
    expect(isOnlineMeeting('Microsoft Teams Meeting'), isTrue);
    expect(isOnlineMeeting('RM CAE 0120'), isFalse);
  });

  test('the short address is street and city', () {
    expect(
      shortAddress('1234 Main St, Cleveland, OH 44114, United States'),
      '1234 Main St, Cleveland',
    );
    expect(shortAddress('5 Elm Rd, Akron, OH, USA'), '5 Elm Rd, Akron');
  });

  test('leave-by and its colors', () {
    final start = DateTime(2026, 12, 7, 15);
    final leave = leaveBy(start, 17.2, 5);
    expect(leave, DateTime(2026, 12, 7, 14, 37));
    expect(
      urgency(leave.subtract(const Duration(minutes: 16)), leave),
      LeaveUrgency.calm,
    );
    expect(
      urgency(leave.subtract(const Duration(minutes: 15)), leave),
      LeaveUrgency.soon,
    );
    expect(urgency(leave, leave), LeaveUrgency.now);
  });

  test('only timed events within 6 hours that have not started show', () {
    final now = DateTime(2026, 12, 7, 12);
    expect(showsTravel(event(now.add(const Duration(hours: 2))), now), isTrue);
    expect(showsTravel(event(now.add(const Duration(hours: 7))), now), isFalse);
    expect(
      showsTravel(event(now.subtract(const Duration(minutes: 1))), now),
      isFalse,
    );
    expect(
      showsTravel(event(now.add(const Duration(hours: 1)), allDay: true), now),
      isFalse,
    );
    expect(
      showsTravel(event(now.add(const Duration(hours: 1)), loc: ' '), now),
      isFalse,
    );
  });

  group('DriveTimes', () {
    var searches = 0;
    var wazes = 0;
    Map<String, Object?>? sent;
    late DriveTimes drive;
    var routes = <Object?>[
      {'duration': 20.5, 'distance': 12.0},
      {'duration': 15.9, 'distance': 19.9},
    ];

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      searches = wazes = 0;
      drive = DriveTimes(
        gap: Duration.zero,
        home: () => (41.3, -81.7),
        client: MockClient((r) async {
          searches++;
          expect(r.headers['User-Agent'], 'Kiosk Satellite');
          return http.Response(
            r.url.queryParameters['q']!.contains('Nowhere')
                ? '[]'
                : jsonEncode([
                    {'lat': '41.5', 'lon': '-81.6'},
                  ]),
            200,
          );
        }),
        call: (m) async {
          wazes++;
          sent = m.cast();
          return {
            'success': true,
            'result': {
              'response': {'routes': routes},
            },
          };
        },
      );
    });

    test('takes the fastest route from home to the geocoded place', () async {
      expect(await drive.minutes('1 Main St, Cleveland'), 15.9);
      final data = sent!['service_data'] as Map;
      expect(data['origin'], '41.3,-81.7');
      expect(data['destination'], '41.5,-81.6');
      expect(data['region'], 'us');
      expect(sent!['return_response'], true);
    });

    test(
      'caches geocodes, failures too, and the minutes for a while',
      () async {
        await drive.minutes('1 Main St, Cleveland');
        await drive.minutes('1 Main St, Cleveland');
        expect(searches, 1);
        expect(wazes, 1);
        await drive.minutes('1 Main St, Cleveland', fresh: true);
        expect(searches, 1);
        expect(wazes, 2);
        expect(await drive.minutes('9 Nowhere Rd'), isNull);
        expect(await drive.minutes('9 Nowhere Rd', fresh: true), isNull);
        expect(searches, 2);
        expect(wazes, 2);
        // Kept on the device: a new service does not search again.
        final again = DriveTimes(
          gap: Duration.zero,
          home: () => (41.3, -81.7),
          client: MockClient((_) async => fail('searched again')),
          call: (_) async => null,
        );
        expect(await again.minutes('9 Nowhere Rd'), isNull);
      },
    );

    test('has no drive to an event at home, only to one elsewhere', () async {
      var wazes = 0;
      DriveTimes to(String lat, String lon, {double radius = 100}) =>
          DriveTimes(
            gap: Duration.zero,
            home: () => (41.3, -81.7),
            homeRadius: () => radius,
            client: MockClient(
              (_) async => http.Response(
                jsonEncode([
                  {'lat': lat, 'lon': lon},
                ]),
                200,
              ),
            ),
            call: (_) async {
              wazes++;
              return {
                'success': true,
                'result': {
                  'response': {
                    'routes': [
                      {'duration': 0.4},
                    ],
                  },
                },
              };
            },
          );
      // About 65 m from the middle of the home zone.
      final here = to('41.3004', '-81.6994');
      expect(await here.minutes('1 Home St, Akron'), isNull);
      expect(await here.minutes('1 Home St, Akron', fresh: true), isNull);
      expect(wazes, 0);
      // About 250 m away: a short drive is still a drive.
      SharedPreferences.setMockInitialValues({});
      expect(await to('41.3', '-81.697').minutes('9 Home St, Akron'), 0.4);
      expect(wazes, 1);
      // Inside a home zone drawn larger.
      SharedPreferences.setMockInitialValues({});
      expect(
        await to('41.3', '-81.697', radius: 300).minutes('9 Home St, Akron'),
        isNull,
      );
      expect(wazes, 1);
    });

    test('is quiet when Waze fails or home is unknown', () async {
      routes = [];
      expect(await drive.minutes('2 Main St, Akron'), isNull);
      final lost = DriveTimes(
        home: () => null,
        client: MockClient((_) async => fail('searched')),
        call: (_) async => fail('called'),
      );
      expect(await lost.minutes('2 Main St, Akron'), isNull);
    });
  });
}

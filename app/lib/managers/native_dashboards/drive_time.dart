import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../calendar/calendar_model.dart';

/// Whether [location] is a street address (a house number, a street, and a
/// comma or a street word), not a room code, a meeting link or "Online".
bool looksLikeAddress(String location) {
  final text = location.trim();
  if (text.isEmpty ||
      RegExp(
        r'^[a-z][a-z0-9+.-]*://|www\.',
        caseSensitive: false,
      ).hasMatch(text) ||
      RegExp(
        r'zoom|teams|meet\.|webex|online|virtual|remote|\btbd\b|phone',
        caseSensitive: false,
      ).hasMatch(text)) {
    return false;
  }
  return RegExp(r'^\d+[a-z]?\s+\S+').hasMatch(text) &&
      (text.contains(',') ||
          RegExp(
            r'\b(st|street|ave|avenue|rd|road|dr|drive|ln|lane|blvd|boulevard|'
            r'ct|court|trl|trail|way|pkwy|parkway|pl|place|hwy|highway|cir|circle)\b',
            caseSensitive: false,
          ).hasMatch(text));
}

/// What to look [location] up by: its street address line when it has one
/// (Google puts a place's name on the first line and its address on the
/// next), else its lines joined.
String travelQuery(String location) {
  final lines = [
    for (final l in location.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];
  return lines.firstWhere(looksLikeAddress, orElse: () => lines.join(', '));
}

/// Whether a drive to [location] can be looked up: a street address, or a
/// named place such as "North Royalton High School" (two words or more),
/// not a call, a room code or a placeholder.
bool isDrivable(String location) {
  final text = location.trim();
  if (looksLikeAddress(text)) return true;
  return !isOnlineMeeting(text) &&
      !RegExp(
        r'remote|\btbd\b|phone|^(rm|room)\b|^[a-z]?\d',
        caseSensitive: false,
      ).hasMatch(text) &&
      RegExp(r'[a-z]{2,}\s+[a-z]{2,}', caseSensitive: false).hasMatch(text);
}

/// Whether [location] is a video call: a link or a meeting service's name.
bool isOnlineMeeting(String location) => RegExp(
  r'://|www\.|zoom|teams|meet\.|webex|online|virtual',
  caseSensitive: false,
).hasMatch(location);

/// The street and the city: no zip, state or country.
String shortAddress(String location) {
  final parts = [
    for (final p in location.split(','))
      if (p.trim().isNotEmpty &&
          !RegExp(
            r'^\s*([A-Z]{2}\s*)?\d{5}(-\d{4})?\s*$|^\s*[A-Z]{2}(\s+\d{5}(-\d{4})?)?\s*$|^\s*(USA|US|United States( of America)?)\s*$',
          ).hasMatch(p))
        p.trim(),
  ];
  return parts.take(2).join(', ');
}

/// Whether [e] gets a location block now: timed, not started, within 6 h.
bool showsTravel(CalendarEvent e, DateTime now) =>
    !e.allDay &&
    e.location.trim().isNotEmpty &&
    e.start.isAfter(now) &&
    e.start.difference(now) <= const Duration(hours: 6);

/// When to leave: the start less the drive and the buffer.
DateTime leaveBy(DateTime start, double driveMinutes, int bufferMinutes) =>
    start.subtract(Duration(minutes: driveMinutes.ceil() + bufferMinutes));

/// A trip from home by road: the fastest drive's minutes and the shortest
/// way's length.
typedef Trip = ({double minutes, double? km});

/// The trip to a place at home: none.
const Trip atHome = (minutes: 0, km: 0);

/// The minutes on foot to [location] when it is on one of [streets] (names
/// separated by commas) and [km] is short enough to walk, else null. The
/// length tells a nearby street from one of the same name in another town.
double? walkMinutes(String location, String streets, double? km) {
  if (km == null || km > 3) return null;
  final near = streets
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .any(
        (s) => RegExp(
          '(?<!\\w)${RegExp.escape(s)}(?!\\w)',
          caseSensitive: false,
        ).hasMatch(location),
      );
  return near ? km * 12 : null; // 5 km/h
}

/// The meters between two points, flat: right to well under a meter at the
/// size of a home zone.
double _metersBetween((double, double) a, (double, double) b) {
  const perDegree = 111320.0;
  final north = (a.$1 - b.$1) * perDegree;
  final east = (a.$2 - b.$2) * perDegree * math.cos(a.$1 * math.pi / 180);
  return math.sqrt(north * north + east * east);
}

enum LeaveUrgency { calm, soon, now }

/// Amber from 15 min before leaving, red from leave-by on.
LeaveUrgency urgency(DateTime now, DateTime leave) => !now.isBefore(leave)
    ? LeaveUrgency.now
    : leave.difference(now) <= const Duration(minutes: 15)
    ? LeaveUrgency.soon
    : LeaveUrgency.calm;

/// Drive times from home to an event's address: Nominatim turns the text
/// into coordinates (cached on the device by text, failures too, one request
/// a second), then Home Assistant's Waze Travel Time answers the minutes
/// (kept [ttl]).
class DriveTimes {
  DriveTimes({
    required this.call,
    required this.home,
    this.homeRadius = _defaultRadius,
    http.Client? client,
    this.ttl = const Duration(minutes: 10),
    this.gap = const Duration(seconds: 1),
  }) : _client = client ?? http.Client();

  final Future<Map?> Function(Map<String, Object?> message) call;

  /// `zone.home`'s latitude and longitude, null when unknown.
  final (double, double)? Function() home;

  /// `zone.home`'s radius in meters. A place inside it is [atHome].
  final double Function() homeRadius;
  static double _defaultRadius() => 100;
  final http.Client _client;
  final Duration ttl;
  final Duration gap;

  static const _key = 'drive_time_geocodes';
  static const _keep = 200;

  /// Text → [lat, lon], or null for a failed search; insertion-ordered.
  Map<String, List<double>?>? _geo;
  final _trips = <String, (DateTime, Trip?)>{};
  Future<void> _queue = Future.value();
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);

  Future<Map<String, List<double>?>> _load() async {
    if (_geo != null) return _geo!;
    final geo = <String, List<double>?>{};
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null) {
        for (final e in (jsonDecode(raw) as Map).entries) {
          final v = e.value;
          geo['${e.key}'] = v is List && v.length == 2
              ? [(v[0] as num).toDouble(), (v[1] as num).toDouble()]
              : null;
        }
      }
    } catch (_) {}
    return _geo = geo;
  }

  Future<List<double>?> geocode(String location) {
    // One at a time, so the pause between requests holds.
    final done = _queue.then((_) => _geocode(location));
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<List<double>?> _geocode(String location) async {
    final geo = await _load();
    if (geo.containsKey(location)) return geo[location];
    final wait = gap - DateTime.now().difference(_lastRequest);
    if (!wait.isNegative) await Future<void>.delayed(wait);
    _lastRequest = DateTime.now();
    List<double>? found;
    var answered = false;
    try {
      final r = await _client
          .get(
            Uri.https('nominatim.openstreetmap.org', '/search', {
              'format': 'jsonv2',
              'limit': '1',
              'q': location,
              // Prefers matches near home, for an address without a city.
              if (home() case final h?)
                'viewbox': '${h.$2 - 1},${h.$1 + 1},${h.$2 + 1},${h.$1 - 1}',
              // A place name only counts near home: a school or a store has
              // namesakes across the country.
              if (home() != null && !looksLikeAddress(location)) 'bounded': '1',
            }),
            headers: {'User-Agent': 'Kiosk Satellite'},
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        answered = true;
        final list = jsonDecode(r.body);
        if (list is List && list.isNotEmpty && list.first is Map) {
          final lat = double.tryParse('${list.first['lat']}');
          final lon = double.tryParse('${list.first['lon']}');
          if (lat != null && lon != null) found = [lat, lon];
        }
      }
    } catch (_) {}
    // A timeout or an error status is tried again later, not remembered.
    if (!answered) return null;
    geo[location] = found;
    while (geo.length > _keep) {
      geo.remove(geo.keys.first);
    }
    try {
      await (await SharedPreferences.getInstance()).setString(
        _key,
        jsonEncode(geo),
      );
    } catch (_) {}
    return found;
  }

  /// The trip from home to [location], null when it cannot be told (no home,
  /// no match, Waze not set up or failing), and [atHome] for a place there.
  Future<Trip?> trip(String location, {bool fresh = false}) {
    final from = home();
    if (from == null) return Future.value();
    final key = '${from.$1},${from.$2}|$location';
    final kept = _trips[key];
    if (!fresh && kept != null && DateTime.now().difference(kept.$1) < ttl) {
      return Future.value(kept.$2);
    }
    return _inflight[key] ??= _route(key, from, location).whenComplete(() {
      _inflight.remove(key);
    });
  }

  final _inflight = <String, Future<Trip?>>{};

  Future<Trip?> _route(
    String key,
    (double, double) from,
    String location,
  ) async {
    final to = await geocode(travelQuery(location));
    double? best, km;
    if (to != null && _metersBetween(from, (to[0], to[1])) <= homeRadius()) {
      _trips[key] = (DateTime.now(), atHome);
      return atHome;
    }
    if (to != null) {
      final result = await call({
        'type': 'call_service',
        'domain': 'waze_travel_time',
        'service': 'get_travel_times',
        'service_data': {
          'origin': '${from.$1},${from.$2}',
          'destination': '${to[0]},${to[1]}',
          'region': 'us',
        },
        'return_response': true,
      });
      final inner = result?['result'];
      final response = inner is Map ? inner['response'] : null;
      final routes = response is Map ? response['routes'] : null;
      if (result?['success'] == true && routes is List) {
        for (final r in routes) {
          final d = r is Map ? r['duration'] : null;
          if (d is num && (best == null || d < best)) best = d.toDouble();
          final l = r is Map ? r['distance'] : null;
          if (l is num && (km == null || l < km)) km = l.toDouble();
        }
      }
    }
    final trip = best == null ? null : (minutes: best, km: km);
    _trips[key] = (DateTime.now(), trip);
    return trip;
  }
}

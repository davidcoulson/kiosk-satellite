import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../managers/native_dashboards/dashboard_model.dart';
import 'card_picture.dart';
import 'dashboard_cards.dart';

/// Where [lat], [lon] falls on the web map at [zoom], in tiles from the
/// top left of the world.
Offset mapTileOf(double lat, double lon, int zoom) {
  final n = math.pow(2, zoom).toDouble();
  final rad = lat.clamp(-85.0511, 85.0511) * math.pi / 180;
  return Offset(
    (lon + 180) / 360 * n,
    (1 - math.log(math.tan(rad) + 1 / math.cos(rad)) / math.pi) / 2 * n,
  );
}

/// Miles between two points, along the earth.
double milesBetween(double lat1, double lon1, double lat2, double lon2) {
  double r(double d) => d * math.pi / 180;
  final a =
      math.pow(math.sin(r(lat2 - lat1) / 2), 2) +
      math.cos(r(lat1)) *
          math.cos(r(lat2)) *
          math.pow(math.sin(r(lon2 - lon1) / 2), 2);
  return 3958.8 * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// A street map around a tracked entity (a person or a device tracker),
/// with its picture as the pin, where it is and how far from home: the
/// answer to "where is Eilee" when she is out. `entity`, `zoom` (3 to 18,
/// default 14).
class WhereMapCard extends StatelessWidget {
  const WhereMapCard({super.key, required this.card, required this.scope});

  final DashboardCard card;
  final CardScope scope;

  static const _tile = 256.0;

  @override
  Widget build(BuildContext context) {
    final id = card.entity;
    final m = scope.manager;
    final t = scope.theme;
    return CardShell(
      scope: scope,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          if (id != null) m.entities.watch(id),
          m.entities.watch('zone.home'),
        ]),
        builder: (context, _) {
          final s = id == null ? null : m.entities[id];
          final a = s?.attributes ?? const <String, Object?>{};
          final lat = a['latitude'], lon = a['longitude'];
          if (lat is! num || lon is! num) {
            return Center(
              child: Text('No location', style: scope.secondaryText),
            );
          }
          final home = m.entities['zone.home']?.attributes;
          final hLat = home?['latitude'], hLon = home?['longitude'];
          final miles = hLat is num && hLon is num
              ? milesBetween(
                  lat.toDouble(),
                  lon.toDouble(),
                  hLat.toDouble(),
                  hLon.toDouble(),
                )
              : null;
          final place = switch (s!.state) {
            'home' => 'Home',
            'not_home' => 'Away',
            final p => p,
          };
          final zoom = switch (card.config['zoom']) {
            final num z => z.toInt().clamp(3, 18),
            _ => 14,
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.all(scope.metrics.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: scope.bodyText.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (miles != null && miles >= .1)
                      Text(
                        '${miles < 10 ? miles.toStringAsFixed(1) : miles.round()} mi from home',
                        style: scope.secondaryText,
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(scope.metrics.radius),
                  ),
                  child: LayoutBuilder(
                    builder: (context, box) => _map(
                      box.biggest,
                      mapTileOf(lat.toDouble(), lon.toDouble(), zoom),
                      zoom,
                      t.dark,
                      m.haImage(a['entity_picture'] as String?),
                      s.attributes['friendly_name'] as String? ?? id!,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _map(
    Size size,
    Offset at,
    int zoom,
    bool dark,
    ({Uri uri, Map<String, String> headers})? picture,
    String name,
  ) {
    final n = 1 << zoom;
    // The world pixel at the card's top left: the entity in the middle.
    final origin = at * _tile - Offset(size.width / 2, size.height / 2);
    final tiles = <Widget>[
      for (
        var y = (origin.dy / _tile).floor();
        y * _tile < origin.dy + size.height;
        y++
      )
        if (y >= 0 && y < n)
          for (
            var x = (origin.dx / _tile).floor();
            x * _tile < origin.dx + size.width;
            x++
          )
            Positioned(
              left: x * _tile - origin.dx,
              top: y * _tile - origin.dy,
              width: _tile,
              height: _tile,
              child: Image.network(
                'https://server.arcgisonline.com/ArcGIS/rest/services/'
                'World_Street_Map/MapServer/tile/$zoom/$y/${x % n}',
                headers: const {'User-Agent': 'Kiosk Satellite'},
                fit: BoxFit.fill,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
    ];
    const pin = 56.0;
    final initial = name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();
    return Stack(
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: dark ? const Color(0xFF262626) : const Color(0xFFF2EFE9),
          ),
        ),
        // No colored dark map is free: invert the street map and turn its hue
        // round, so roads stay orange and water blue, at 85% brightness.
        if (dark)
          ColorFiltered(
            colorFilter: const ColorFilter.matrix([
              0.488, -1.216, -0.122, 0, 216.75, //
              -0.362, -0.366, -0.122, 0, 216.75, //
              -0.362, -1.216, 0.728, 0, 216.75, //
              0, 0, 0, 1, 0,
            ]),
            child: Stack(children: tiles),
          )
        else
          ...tiles,
        // The pin: the picture in a white frame, its point on the spot.
        Positioned(
          left: size.width / 2 - pin / 2 - 4,
          top: size.height / 2 - pin - 16,
          child: Semantics(
            label: name,
            child: Column(
              children: [
                Container(
                  width: pin + 8,
                  height: pin + 8,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [
                      BoxShadow(blurRadius: 6, color: Color(0x66000000)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: picture == null
                        ? ColoredBox(
                            color: scope.theme.primary,
                            child: Center(
                              child: Text(
                                initial,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          )
                        : CardPicture(
                            url: picture.uri.toString(),
                            headers: picture.headers,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                  ),
                ),
                CustomPaint(size: const Size(14, 8), painter: _PinPoint()),
              ],
            ),
          ),
        ),
        Positioned(
          right: 4,
          bottom: 2,
          child: Text(
            '© Esri, HERE, Garmin, © OpenStreetMap',
            style: TextStyle(
              fontSize: 10,
              color: dark ? Colors.white70 : Colors.black54,
            ),
          ),
        ),
      ],
    );
  }
}

class _PinPoint extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close(),
    Paint()..color = Colors.white,
  );

  @override
  bool shouldRepaint(_PinPoint old) => false;
}

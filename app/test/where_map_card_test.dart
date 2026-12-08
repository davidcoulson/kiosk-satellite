import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/ui/native_dashboard/where_map_card.dart';

void main() {
  test('a point falls on its web map tile', () {
    expect(mapTileOf(0, 0, 1), const Offset(1, 1));
    final p = mapTileOf(41.3343, -81.5364, 14);
    // Northfield, Ohio: tile 4481, 6122 at zoom 14.
    expect(p.dx.floor(), 4481);
    expect(p.dy.floor(), 6122);
  });

  test('miles between two points', () {
    // About 12 miles across the south of Cleveland.
    expect(milesBetween(41.3043, -81.7645, 41.3348, -81.5364), closeTo(12, .5));
    expect(milesBetween(41, -81, 41, -81), 0);
  });
}

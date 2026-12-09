import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/ui/native_dashboard/night_sky.dart';

void main() {
  test('moon phase matches known moons', () {
    // Full moon 25 January 2024 17:54 UTC; new moon 11 January 2024 11:57.
    expect(moonPhase(DateTime.utc(2024, 1, 25, 17, 54)), closeTo(.5, .02));
    final p = moonPhase(DateTime.utc(2024, 1, 11, 11, 57));
    expect(p < .02 || p > .98, isTrue, reason: '$p');
    // Dates before 2000 still land in 0..1.
    expect(moonPhase(DateTime.utc(1990, 3, 1)), inInclusiveRange(0, 1));
  });

  test('the sky slides once across a card each night', () {
    expect(skyDrift(DateTime(2026, 12, 8, 18)), 0);
    expect(skyDrift(DateTime(2026, 12, 9, 0)), .5);
    expect(skyDrift(DateTime(2026, 12, 9, 5, 54)), closeTo(.99, .01));
    expect(skyDrift(DateTime(2026, 12, 9, 6)), 0);
  });

  test('the sky paints at every phase', () async {
    final out = Platform.environment['NIGHT_SKY_PNG'];
    for (final phase in [0.0, .12, .25, .4, .5, .65, .75, .9]) {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      const size = Size(900, 300);
      c.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF1B1E2B));
      NightSkyPainter(phase: phase, drift: phase, dark: true).paint(c, size);
      final img = await rec.endRecording().toImage(900, 300);
      if (out != null) {
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out-$phase.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    }
  });
}

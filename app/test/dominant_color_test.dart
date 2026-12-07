import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/ui/dominant_color.dart';

void main() {
  testWidgets('a picture gives its main saturated color, not the gray', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // Mostly gray, with a big red block: red wins.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 48, 48),
        Paint()..color = const Color(0xFF808080),
      );
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 48, 20),
        Paint()..color = const Color(0xFFD02020),
      );
      final image = await recorder.endRecording().toImage(48, 48);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final color = await dominantColorOf(png!.buffer.asUint8List());
      expect(color, isNotNull);
      expect((color!.r * 255).round(), greaterThan(180));
      expect((color.g * 255).round(), lessThan(80));
    });
  });
}

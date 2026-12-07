import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/ui/native_dashboard/home_cards.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Real fonts, so the glyphs have the shapes the panels draw: Roboto, the
  // default skin's, and the skins' own.
  final fonts = <String, Future<ByteData>>{
    'Inter': rootBundle.load('assets/fonts/Inter.ttf'),
    'Nunito': rootBundle.load('assets/fonts/Nunito.ttf'),
    'PatrickHand': rootBundle.load('assets/fonts/PatrickHand.ttf'),
  };
  final roboto = File(
    '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf',
  );

  setUpAll(() async {
    if (roboto.existsSync()) {
      final bytes = roboto.readAsBytesSync();
      fonts['Roboto'] = Future.value(ByteData.sublistView(bytes));
    }
    for (final MapEntry(:key, :value) in fonts.entries) {
      await (FontLoader(key)..addFont(value)).load();
    }
  });

  testWidgets('an initial sits in the middle of its disc in every font', (
    tester,
  ) async {
    const disc = 48.0;
    for (final font in fonts.keys) {
      for (final letter in const ['J', 'E', 'D', 'M', 'F']) {
        final boundary = GlobalKey();
        Widget draw() => Directionality(
          textDirection: ui.TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundary,
              child: Container(
                width: disc,
                height: disc,
                color: Colors.white,
                alignment: Alignment.center,
                child: InkCentered(
                  letter,
                  style: TextStyle(
                    fontFamily: font,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(draw());
        // The ink is read off screen, then drawn where it belongs.
        await tester.runAsync(
          () => measureInk(
            letter,
            TextStyle(fontFamily: font, fontWeight: FontWeight.w700),
          ),
        );
        await tester.pump();
        final ink = await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          final bytes = (await image.toByteData())!;
          final w = image.width, h = image.height;
          var left = w, top = h, right = -1, bottom = -1;
          for (var y = 0; y < h; y++) {
            for (var x = 0; x < w; x++) {
              // Dark pixels: the glyph on the white disc.
              if (bytes.getUint8((y * w + x) * 4) < 128) {
                if (x < left) left = x;
                if (x > right) right = x;
                if (y < top) top = y;
                if (y > bottom) bottom = y;
              }
            }
          }
          image.dispose();
          return Rect.fromLTRB(
            left.toDouble(),
            top.toDouble(),
            right + 1.0,
            bottom + 1.0,
          );
        });
        final reason = '$letter in $font: ink at $ink';
        expect(ink!.width, greaterThan(4), reason: reason);
        expect(ink.center.dy, closeTo(disc / 2, 1), reason: reason);
        expect(ink.center.dx, closeTo(disc / 2, 1), reason: reason);
      }
    }
  });
}

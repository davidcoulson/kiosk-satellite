import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/ui/native_dashboard/probe_banner.dart';

void main() {
  final probes = meatProbes([
    {
      'color': 'black',
      'temperature': 'sensor.black',
      'target': 'input_number.black',
      'food': 'input_text.black',
    },
    {'color': 'red', 'temperature': 'sensor.red', 'target': 'input_number.red'},
    {'color': 'white', 'temperature': 'sensor.white'}, // no target: skipped
  ]);

  test('reads the probes with a cook on', () {
    expect(probes.map((p) => p.color), ['black', 'red']);
    final states = {
      'sensor.black': '142.4',
      'input_number.black': '165.0',
      'input_text.black': 'Chicken',
      'sensor.red': '70',
      'input_number.red': '0.0',
    };
    final on = probeReadings(probes, (id) => states[id]);
    expect(on.single.food, 'Chicken');
    expect(on.single.target, 165);
    states['input_number.red'] = '125';
    states['sensor.black'] = 'unavailable';
    expect(probeReadings(probes, (id) => states[id]).single.food, 'Red probe');
  });

  test('estimates the minutes left from the climb', () {
    final trend = ProbeTrend();
    final t0 = DateTime(2026, 12, 10, 18);
    trend.record('s', t0, 100);
    expect(trend.minutesLeft('s', 165), isNull);
    trend.record('s', t0.add(const Duration(minutes: 2)), 104);
    expect(trend.minutesLeft('s', 165), isNull, reason: 'under 3 minutes');
    trend.record('s', t0.add(const Duration(minutes: 5)), 110);
    // 2°/min, 55° to go.
    expect(trend.minutesLeft('s', 165), closeTo(27.5, .01));
    expect(aboutMinutes(27.5), 'about 28 min');
    expect(aboutMinutes(70), 'about 1 h 10 min');
    final flat = ProbeTrend()
      ..record('f', t0, 140)
      ..record('f', t0.add(const Duration(minutes: 10)), 140);
    expect(flat.minutesLeft('f', 165), isNull, reason: 'no climb');
  });

  test('progress runs from 40° to the target', () {
    expect(probeProgress(40, 165), 0);
    expect(probeProgress(102.5, 165), .5);
    expect(probeProgress(170, 165), 1);
    expect(probeProgress(20, 165), 0);
  });

  testWidgets('renders one, two and a finished cook', (tester) async {
    final out = Platform.environment['PROBE_PNG'];
    final fonts =
        '${Platform.environment['HOME']}/.local/opt/flutter/bin/'
        'cache/artifacts/material_fonts';
    if (out != null) {
      await tester.runAsync(() async {
        final loader = FontLoader('Roboto');
        for (final f in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
          final bytes = File('$fonts/$f').readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
      });
    }
    ProbeReading r(String color, String food, num now, num target) => (
      probe: (color: color, temperature: '', target: '', food: null),
      now: now,
      target: target,
      food: food,
      minutesLeft: color == 'black' ? null : 25.0,
    );
    final cases = {
      'one': [r('yellow', 'Chicken', 142, 165)],
      'two': [
        r('red', 'Beef, Med-Rare', 98, 125),
        r('black', 'Pork', 120, 145),
      ],
      'done': [r('white', 'Chicken', 165, 165), r('black', 'Pork', 120, 145)],
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: Material(
            color: const Color(0xFF07090D),
            child: Align(
              alignment: Alignment.topCenter,
              child: RepaintBoundary(
                key: boundary,
                child: Container(
                  color: const Color(0xFF07090D),
                  padding: const EdgeInsets.all(10),
                  child: SizedBox(
                    width: 845,
                    height: 110,
                    child: ProbeBanner(readings: value, font: 26),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      if (out == null) continue;
      await tester.runAsync(() async {
        final ro =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final img = await ro.toImage();
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out-$key.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}

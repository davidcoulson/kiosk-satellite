import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The moon's phase at [at]: 0 new, .25 first quarter, .5 full, .75 last
/// quarter, counted from the new moon of 6 January 2000, 18:14 UTC.
double moonPhase(DateTime at) {
  const synodic = 29.530588853;
  final days =
      at.toUtc().difference(DateTime.utc(2000, 1, 6, 18, 14)).inMinutes / 1440;
  final p = days / synodic % 1;
  return p < 0 ? p + 1 : p;
}

/// How far the sky has slid across a card at [at], 0..1 of its width: the
/// stars cross from left to right (east to west, facing south) once every
/// 12 hours, starting at 6 pm, so they wrap back to where they began at 6 am.
double skyDrift(DateTime at) {
  final minutes = at.hour * 60 + at.minute - 18 * 60;
  return (minutes % 720) / 720;
}

/// A faint night sky behind a Weather card after sunset: the Plough,
/// Cassiopeia and Orion drawn as their real shapes, a scatter of dim stars,
/// and the moon in its phase with a soft glow.
class NightSky extends StatelessWidget {
  const NightSky({super.key, required this.dark, required this.now});

  /// The card is dark, so the sky is drawn in light ink.
  final bool dark;
  final DateTime now;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      painter: NightSkyPainter(
        phase: moonPhase(now),
        drift: skyDrift(now),
        dark: dark,
      ),
      size: Size.infinite,
    ),
  );
}

typedef _Shape = ({List<(double, double, double)> stars, List<int> lines});

// Stars as (x, y, brightness) in a unit box, y down; lines join star
// indexes in pairs.
const _plough = (
  stars: [
    (0.00, 0.30, .8), // Alkaid
    (0.17, 0.12, .8), // Mizar
    (0.32, 0.08, .85), // Alioth
    (0.47, 0.14, .55), // Megrez
    (0.50, 0.38, .75), // Phecda
    (0.80, 0.44, .8), // Merak
    (0.84, 0.16, .9), // Dubhe
  ],
  lines: [0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 3],
);
const _cassiopeia = (
  stars: [
    (0.00, 0.15, .75), // Caph
    (0.25, 0.55, .85), // Schedar
    (0.48, 0.25, .85), // Navi
    (0.72, 0.50, .7), // Ruchbah
    (1.00, 0.05, .65), // Segin
  ],
  lines: [0, 1, 1, 2, 2, 3, 3, 4],
);
const _orion = (
  stars: [
    (0.18, 0.12, 1.0), // Betelgeuse
    (0.74, 0.16, .8), // Bellatrix
    (0.47, 0.00, .55), // Meissa
    (0.38, 0.52, .8), // Alnitak
    (0.47, 0.48, .85), // Alnilam
    (0.56, 0.44, .8), // Mintaka
    (0.26, 0.92, .75), // Saiph
    (0.80, 0.88, 1.0), // Rigel
  ],
  lines: [0, 2, 2, 1, 0, 3, 1, 5, 3, 4, 4, 5, 3, 6, 5, 7],
);

class NightSkyPainter extends CustomPainter {
  NightSkyPainter({required this.phase, required this.dark, this.drift = 0});

  final double phase;

  /// How far the stars have slid to the right, 0..1 of the width.
  final double drift;
  final bool dark;

  Color get _ink => dark ? const Color(0xFFE8ECFF) : const Color(0xFF283593);

  @override
  void paint(Canvas c, Size size) {
    if (size.isEmpty) return;
    final s = math.min(size.width, size.height);
    // The stars drawn twice, a width apart, so they wrap at the right edge.
    c.save();
    c.clipRect(Offset.zero & size);
    for (final dx in [drift * size.width, (drift - 1) * size.width]) {
      c.save();
      c.translate(dx, 0);
      _stars(c, size, s);
      c.restore();
    }
    c.restore();
    _moon(c, Offset(size.width - s * .16, s * .17), s * .075);
  }

  void _stars(Canvas c, Size size, double s) {
    // Dim background stars, the same every night.
    final r = math.Random(7);
    final dot = Paint()..color = _ink;
    for (var i = 0; i < (size.width * size.height / 2600).round(); i++) {
      dot.color = _ink.withValues(alpha: .08 + r.nextDouble() * .14);
      c.drawCircle(
        Offset(r.nextDouble() * size.width, r.nextDouble() * size.height),
        .5 + r.nextDouble() * .7,
        dot,
      );
    }
    _shape(
      c,
      _plough,
      Rect.fromLTWH(size.width * .04, size.height * .1, s * .62, s * .3),
    );
    _shape(
      c,
      _cassiopeia,
      Rect.fromLTWH(size.width * .42, size.height * .06, s * .42, s * .2),
    );
    _shape(
      c,
      _orion,
      Rect.fromLTWH(size.width * .64, size.height * .3, s * .34, s * .56),
    );
  }

  void _shape(Canvas c, _Shape k, Rect box) {
    Offset at(int i) => Offset(
      box.left + k.stars[i].$1 * box.width,
      box.top + k.stars[i].$2 * box.height,
    );
    final line = Paint()
      ..color = _ink.withValues(alpha: .13)
      ..strokeWidth = .8
      ..style = PaintingStyle.stroke;
    for (var i = 0; i + 1 < k.lines.length; i += 2) {
      c.drawLine(at(k.lines[i]), at(k.lines[i + 1]), line);
    }
    final glow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
    final star = Paint();
    for (var i = 0; i < k.stars.length; i++) {
      final b = k.stars[i].$3;
      glow.color = _ink.withValues(alpha: .22 * b);
      star.color = _ink.withValues(alpha: .35 + .3 * b);
      c.drawCircle(at(i), 2.6 * b, glow);
      c.drawCircle(at(i), .7 + 1.1 * b, star);
    }
  }

  /// The moon at [o] with radius [r]: lit on the right while it waxes, on
  /// the left while it wanes, as seen from the northern hemisphere.
  void _moon(Canvas c, Offset o, double r) {
    final lit = (1 - math.cos(2 * math.pi * phase)) / 2;
    final moonInk = dark ? const Color(0xFFFFF6D8) : const Color(0xFF5C6BC0);
    final disc = Rect.fromCircle(center: o, radius: r);
    c.drawCircle(
      o,
      r * 2.4,
      Paint()
        ..shader = RadialGradient(
          colors: [
            moonInk.withValues(alpha: .1 + .22 * lit),
            moonInk.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: o, radius: r * 2.4)),
    );
    // The unlit side, barely there.
    c.drawCircle(o, r, Paint()..color = moonInk.withValues(alpha: .07));
    final waxing = phase < .5;
    final half = Path()
      ..addArc(disc, waxing ? -math.pi / 2 : math.pi / 2, math.pi);
    final w = r * (1 - 2 * lit).abs();
    final terminator = Path()
      ..addOval(Rect.fromCenter(center: o, width: 2 * w, height: 2 * r));
    final shape = Path.combine(
      lit > .5 ? PathOperation.union : PathOperation.difference,
      half,
      terminator,
    );
    c.drawPath(shape, Paint()..color = moonInk.withValues(alpha: .55));
  }

  @override
  bool shouldRepaint(NightSkyPainter old) =>
      (old.phase - phase).abs() > .005 ||
      (old.drift - drift).abs() > .0005 ||
      old.dark != dark;
}

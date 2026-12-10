import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'dashboard_cards.dart';

/// A meat probe the top strip follows (`top_strip.probes` in the
/// dashboard): its color, its food temperature sensor, and the helpers
/// holding the cook's target (°, 0 for none) and the food's name.
typedef MeatProbe = ({
  String color,
  String temperature,
  String target,
  String? food,
});

/// The probes in a top strip's `probes` list; entries without a color,
/// temperature and target are skipped.
List<MeatProbe> meatProbes(Object? raw) => [
  if (raw is List)
    for (final p in raw)
      if (p is Map &&
          p['color'] is String &&
          p['temperature'] is String &&
          p['target'] is String)
        (
          color: p['color'] as String,
          temperature: p['temperature'] as String,
          target: p['target'] as String,
          food: p['food'] as String?,
        ),
];

/// One probe's cook as the banner draws it, with the minutes left at the
/// rate it is climbing, when that is known.
typedef ProbeReading = ({
  MeatProbe probe,
  num now,
  num target,
  String food,
  double? minutesLeft,
});

/// Each probe's recent readings, to see how fast it is climbing.
class ProbeTrend {
  static const _window = Duration(minutes: 15);
  final _seen = <String, List<(DateTime, num)>>{};

  void record(String id, DateTime at, num temp) {
    final list = _seen.putIfAbsent(id, () => []);
    if (list.isEmpty ||
        list.last.$2 != temp ||
        at.difference(list.last.$1) > const Duration(seconds: 30)) {
      list.add((at, temp));
    }
    list.removeWhere((s) => at.difference(s.$1) > _window);
  }

  /// Minutes until [target] at the climb over the last 15 minutes, or null
  /// with under 3 minutes of readings or no real climb.
  // shortcut: a straight line, so it runs early through a stall (brisket at
  // 150-170°); fit a curve if the estimates disappoint.
  double? minutesLeft(String id, num target) {
    final list = _seen[id];
    if (list == null || list.length < 2) return null;
    final span = list.last.$1.difference(list.first.$1).inSeconds / 60;
    if (span < 3) return null;
    final rate = (list.last.$2 - list.first.$2) / span;
    if (rate < .05) return null;
    return ((target - list.last.$2) / rate).clamp(0, 24 * 60).toDouble();
  }
}

final _trend = ProbeTrend();

/// [minutes] as the banner says it: "about 25 min", "about 1 h 10 min".
String aboutMinutes(double minutes) {
  final m = minutes.round();
  if (m < 1) return 'any minute';
  if (m < 60) return 'about $m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? 'about $h h' : 'about $h h $r min';
}

/// The probes with a cook on: a target above 0 and a reading.
List<ProbeReading> probeReadings(
  List<MeatProbe> probes,
  String? Function(String id) state, {
  ProbeTrend? trend,
}) => [
  for (final p in probes)
    if ((num.tryParse('${state(p.target)}') ?? 0) case final target
        when target > 0)
      if (num.tryParse('${state(p.temperature)}') case final num now)
        (
          probe: p,
          now: now,
          target: target,
          food: switch (p.food == null ? null : state(p.food!)) {
            final String f when f.trim().isNotEmpty && f != 'unknown' =>
              f.trim(),
            _ => '${p.color[0].toUpperCase()}${p.color.substring(1)} probe',
          },
          minutesLeft: trend?.minutesLeft(p.temperature, target),
        ),
];

/// How far a cook has come, 0..1.
// shortcut: counts from a fixed 40° (fridge-cold) start; record the reading
// when the target is set if cooks from room temperature look wrong.
double probeProgress(num now, num target) =>
    target <= 40 ? 1 : ((now - 40) / (target - 40)).clamp(0, 1).toDouble();

const _green = Color(0xFF4ADE80);
const _muted = Color(0xFF9EA3AD);

/// The probe's ink: black is drawn grey so it reads on the dark card.
(Color, Color) _probeColors(String color) => switch (color) {
  'yellow' => (const Color(0xFFF5C542), const Color(0xFFF5C542)),
  'red' => (const Color(0xFFEF4444), const Color(0xFFEF4444)),
  'white' => (const Color(0xFFF4F5F7), const Color(0xFFF4F5F7)),
  'black' => (const Color(0xFF9AA3B5), const Color(0xFF0B0D12)),
  _ => (_muted, _muted),
};

/// The live cook in the middle of the top strip: one floating glass card,
/// split in equal parts when several probes are in, each a progress ring
/// in the probe's color, the food and target, and how far there is to go.
/// A probe at its target shows a green tick and turns the border green.
class ProbeBanner extends StatelessWidget {
  const ProbeBanner({super.key, required this.readings, required this.font});

  final List<ProbeReading> readings;
  final double font;

  @override
  Widget build(BuildContext context) {
    final done = readings.any((r) => r.now >= r.target);
    final one = readings.length == 1;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF16181D),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: done
              ? _green.withValues(alpha: .55)
              : Colors.white.withValues(alpha: .09),
          width: done ? 1 : .5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 12,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          for (final (i, r) in readings.indexed) ...[
            if (i > 0)
              Container(
                width: .5,
                margin: EdgeInsets.symmetric(vertical: font * .5),
                color: Colors.white.withValues(alpha: .12),
              ),
            Expanded(child: _probe(r, one)),
          ],
        ],
      ),
    );
  }

  Widget _probe(ProbeReading r, bool one) {
    final ready = r.now >= r.target;
    final title = ready ? '${r.food} ready' : '${r.food} ${r.target.round()}°F';
    final left = r.minutesLeft;
    final detail = ready
        ? '${r.target.round()}°F'
        : [
            one ? 'now ${r.now.round()}°' : '${r.now.round()}°',
            if (one) '${(r.target - r.now).round()}° to go',
            if (left != null) aboutMinutes(left),
          ].join(' · ');
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: font * .7),
      child: Row(
        children: [
          SizedBox.square(
            dimension: font * 1.7,
            child: CustomPaint(
              painter: ProbeRingPainter(
                color: r.probe.color,
                progress: probeProgress(r.now, r.target),
                ready: ready,
              ),
            ),
          ),
          SizedBox(width: font * .6),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: font,
                    height: 1.15,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                  ),
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: font * .78,
                    height: 1.2,
                    color: _muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A probe's badge: a ring filling clockwise from 12 o'clock in the
/// probe's color round a dot of it, or a green tick once it is ready.
class ProbeRingPainter extends CustomPainter {
  ProbeRingPainter({
    required this.color,
    required this.progress,
    required this.ready,
  });

  final String color;
  final double progress;
  final bool ready;

  @override
  void paint(Canvas c, Size size) {
    final (arc, dot) = _probeColors(color);
    final o = size.center(Offset.zero);
    final stroke = size.shortestSide * .085;
    final r = size.shortestSide / 2 - stroke / 2;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    c.drawCircle(o, r, ring..color = Colors.white.withValues(alpha: .12));
    final p = ready ? 1.0 : progress;
    if (p > 0) {
      c.drawArc(
        Rect.fromCircle(center: o, radius: r),
        -math.pi / 2,
        2 * math.pi * p,
        false,
        ring..color = ready ? _green : arc,
      );
    }
    final k = size.shortestSide;
    if (ready) {
      c.drawPath(
        Path()
          ..moveTo(o.dx - k * .17, o.dy + k * .01)
          ..lineTo(o.dx - k * .05, o.dy + k * .13)
          ..lineTo(o.dx + k * .18, o.dy - k * .12),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 1.1
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = _green,
      );
      return;
    }
    c.drawCircle(o, k * .17, Paint()..color = dot);
    if (color == 'black') {
      c.drawCircle(
        o,
        k * .17,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = arc,
      );
    }
  }

  @override
  bool shouldRepaint(ProbeRingPainter old) =>
      old.color != color || old.progress != progress || old.ready != ready;
}

/// The banner over the strip's middle while a cook is on: as wide and
/// high as a settled notice tab, which covers it while a notice is up.
Widget? probeBannerFor(
  CardScope scope,
  List<MeatProbe> probes,
  Size screen,
  double strip,
) {
  if (probes.isEmpty) return null;
  final store = scope.manager.entities;
  return ListenableBuilder(
    listenable: Listenable.merge([
      for (final p in probes) ...[
        store.watch(p.temperature),
        store.watch(p.target),
        if (p.food case final f?) store.watch(f),
      ],
    ]),
    builder: (context, _) {
      final now = DateTime.now();
      for (final p in probes) {
        if (num.tryParse('${store[p.temperature]?.state}') case final num t) {
          _trend.record(p.temperature, now, t);
        }
      }
      final readings = probeReadings(
        probes,
        (id) => store[id]?.state,
        trend: _trend,
      );
      if (readings.isEmpty) return const SizedBox.shrink();
      const gap = 10.0;
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: gap),
          child: SizedBox(
            width: screen.width * .44,
            height: strip - 2 * gap,
            child: ProbeBanner(readings: readings, font: strip * .2),
          ),
        ),
      );
    },
  );
}

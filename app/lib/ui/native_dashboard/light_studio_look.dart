import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../managers/native_dashboards/light_studio.dart';
import 'dashboard_cards.dart';
import 'vector_view.dart' show svgPath;

/// The looks of the Light studio and Music dial cards, from
/// light-studio-card: a card's `theme` picks one of its palettes, and the
/// seasonal ones add moving art behind the controls and dress the dial's
/// hub. `skin` (the default) wears the dashboard's skin.

/// The colors a card draws its controls in.
@immutable
class StudioLook {
  const StudioLook({
    required this.theme,
    required this.text,
    required this.dim,
    required this.sel,
    required this.selText,
    required this.well,
    required this.chip,
    required this.edge,
    this.card,
    this.shadow = true,
    this.radius,
    this.glow = true,
  });

  /// The theme worn, or `skin`.
  final String theme;
  final Color text, dim, sel, selText, well, chip, edge;

  /// The card's fill, null to wear the skin's card.
  final Gradient? card;
  final bool shadow;
  final double? radius;

  /// A glow of the light's color behind the controls while it is on.
  final bool glow;

  bool get seasonal => const {
    'thanksgiving',
    'christmas',
    'winter',
    'newyear',
    'birthday',
  }.contains(theme);

  /// The look [config] asks for today.
  static StudioLook of(Map<String, Object?> config, CardScope scope) {
    final t = scope.theme;
    final name = themeFor(config, DateTime.now(), dark: t.dark || t.glass);
    return _palettes[name] ??
        StudioLook(
          theme: 'skin',
          text: t.text,
          dim: t.muted,
          sel: t.text,
          selText: t.dark || t.glass ? const Color(0xFF17181B) : Colors.white,
          well: t.box,
          chip: t.box,
          edge: t.muted.withValues(alpha: .25),
        );
  }
}

// CSS's 165deg: down and a little to the right.
const _down165 = (Alignment(-.27, -1), Alignment(.27, 1));

LinearGradient _g(Color a, Color b, [double stop = .75]) => LinearGradient(
  begin: _down165.$1,
  end: _down165.$2,
  colors: [a, b],
  stops: [0, stop],
);

LinearGradient _flat(Color c) => LinearGradient(colors: [c, c]);

LinearGradient _night(Color a, Color b) => LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [a, b],
);

const _ink = Color(0xFFF3F3F5);
const _inkDim = Color(0x8CF3F3F5);
const _nightEdge = Color(0x47BED7FF), _nightWell = Color(0x59000614);

StudioLook _dark(
  String theme,
  Gradient card, {
  Color edge = const Color(0x38FFFFFF),
  Color sel = Colors.white,
  Color selText = const Color(0xFF17181B),
  Color well = const Color(0x33000000),
  Color chip = const Color(0x17FFFFFF),
  Color dim = _inkDim,
  bool shadow = true,
  double? radius,
  bool glow = true,
}) => StudioLook(
  theme: theme,
  card: card,
  text: _ink,
  dim: dim,
  sel: sel,
  selText: selText,
  well: well,
  chip: chip,
  edge: edge,
  shadow: shadow,
  radius: radius,
  glow: glow,
);

final _palettes = <String, StudioLook>{
  'glass': _dark('glass', _g(const Color(0xFF4B4F58), const Color(0xFF30333A))),
  'midnight': _dark(
    'midnight',
    _flat(const Color(0xFF14161A)),
    edge: const Color(0x17FFFFFF),
    well: const Color(0x0DFFFFFF),
    shadow: false,
  ),
  'paper': StudioLook(
    theme: 'paper',
    card: _g(const Color(0xFFFBFAF7), const Color(0xFFEBE8E1), 1),
    text: const Color(0xFF1D1E22),
    dim: const Color(0x991D1E22),
    sel: const Color(0xFF1D1E22),
    selText: Colors.white,
    well: const Color(0x0F000000),
    chip: const Color(0x0F000000),
    edge: const Color(0x1F000000),
  ),
  'ember': _dark(
    'ember',
    _g(const Color(0xFF54392A), const Color(0xFF2A1C16)),
    edge: const Color(0x40FFD6AA),
    sel: const Color(0xFFFFE9CF),
    selText: const Color(0xFF2A1C16),
  ),
  'ocean': _dark(
    'ocean',
    _g(const Color(0xFF2B4D63), const Color(0xFF14232E)),
    edge: const Color(0x40AADCFF),
    sel: const Color(0xFFE6F5FF),
    selText: const Color(0xFF14232E),
  ),
  'forest': _dark(
    'forest',
    _g(const Color(0xFF3A5241), const Color(0xFF1A251E)),
    edge: const Color(0x38BEEBC8),
    sel: const Color(0xFFECF7EE),
    selText: const Color(0xFF1A251E),
  ),
  'contrast': _dark(
    'contrast',
    _flat(Colors.black),
    edge: const Color(0x99FFFFFF),
    dim: const Color(0xCCFFFFFF),
    well: Colors.black,
    chip: const Color(0x29FFFFFF),
    shadow: false,
    radius: 18,
    glow: false,
  ),
  'thanksgiving': _dark(
    'thanksgiving',
    _g(const Color(0xFF5A2F22), const Color(0xFF24130F), .78),
    edge: const Color(0x4DFFB46E),
    sel: const Color(0xFFFFD9A0),
    selText: const Color(0xFF2B140C),
    well: const Color(0x66140804),
    chip: const Color(0x1FFFC88C),
  ),
  'christmas': _dark(
    'christmas',
    _night(const Color(0xFF14263F), const Color(0xFF0B1422)),
    edge: _nightEdge,
    well: _nightWell,
    sel: const Color(0xFFC8202B),
    selText: Colors.white,
  ),
  'winter': _dark(
    'winter',
    _night(const Color(0xFF1C2E50), const Color(0xFF0D1626)),
    edge: _nightEdge,
    well: _nightWell,
    sel: const Color(0xFFEAF3FF),
    selText: const Color(0xFF0F1B30),
  ),
  'newyear': _dark(
    'newyear',
    _night(const Color(0xFF1A1638), const Color(0xFF090914)),
    edge: const Color(0x52FFD76A),
    well: _nightWell,
    sel: const Color(0xFFFFD76A),
    selText: const Color(0xFF1A1638),
  ),
  'birthday': _dark(
    'birthday',
    _g(const Color(0xFF4A2370), const Color(0xFF1B1033), .78),
    edge: const Color(0x52FFA0D2),
    sel: const Color(0xFFFF8FB8),
    selText: const Color(0xFF2A0A1C),
    well: const Color(0x660C0418),
    chip: const Color(0x1FFFAADC),
  ),
};

/// The room the christmas trees take at the bottom of a card.
double studioBottomRoom(StudioLook look) => look.theme == 'christmas' ? 60 : 0;

/// A card in [look]: the skin's card for `skin`, else the palette's fill,
/// rim and shadow, with a glow of [tint] while [on] and the seasonal art
/// behind [child].
class StudioCardBox extends StatelessWidget {
  const StudioCardBox({
    super.key,
    required this.scope,
    required this.look,
    required this.child,
    this.on = false,
    this.unavailable = false,
    this.tint,
  });

  final CardScope scope;
  final StudioLook look;
  final Widget child;
  final bool on, unavailable;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final glow = on && look.glow && tint != null
        ? DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-.56, -.24),
                radius: .8,
                colors: [
                  tint!.withValues(alpha: .22),
                  tint!.withValues(alpha: 0),
                ],
              ),
            ),
          )
        : null;
    final layered = Stack(
      children: [
        if (look.seasonal)
          Positioned.fill(child: SeasonalArt(theme: look.theme)),
        if (glow != null) Positioned.fill(child: IgnorePointer(child: glow)),
        child,
      ],
    );
    if (look.card == null) {
      return CardShell(
        scope: scope,
        on: on,
        unavailable: unavailable,
        child: layered,
      );
    }
    final radius = BorderRadius.circular(
      look.radius ?? scope.metrics.radius + 6,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: look.card,
        borderRadius: radius,
        border: Border.all(color: look.edge),
        boxShadow: look.shadow
            ? const [
                BoxShadow(
                  color: Color(0x59000000),
                  blurRadius: 30,
                  offset: Offset(0, 10),
                ),
              ]
            : null,
      ),
      child: ClipRRect(borderRadius: radius, child: layered),
    );
  }
}

// ---------------------------------------------------------------------------
// Seasonal art: tiles of stamped shapes falling and swaying behind the card.

/// leaf-maple, Material Design Icons (Apache 2.0).
const _leaf =
    'M21.79,13L16,16L17,18L13,17.25V21H11V17.25L7,18L8,16L2.21,13L3.21,11.27L1.61,8L5.21,7.77L6.21,6L9.63,9.9L8,5H10L12,2L14,5H16L14.37,9.9L17.79,6L18.79,7.73L22.39,7.96L20.79,11.19L21.79,13Z';
const _tree = 'M10 21V18H3L8 13H5L10 8H7L12 3L17 8H14L19 13H16L21 18H14V21Z';
const _bit = 'M7 10H17V14H7Z';

/// One shape on a tile: a 24 x 24 path centred on x, y, turned and scaled,
/// or a dot of radius [r] when [d] is null.
typedef _Stamp = ({
  double x,
  double y,
  double rot,
  double s,
  Color c,
  String? d,
  double r,
});

_Stamp _p(String d, double x, double y, double rot, double s, int c) =>
    (x: x, y: y, rot: rot, s: s, c: Color(c), d: d, r: 0);
_Stamp _dot(double x, double y, double r, double o) => (
  x: x,
  y: y,
  rot: 0,
  s: 1,
  c: Colors.white.withValues(alpha: o),
  d: null,
  r: r,
);

/// A tile repeated over the card, falling a tile's height every [fall]
/// seconds and swaying 10 px either way every [sway] seconds.
class _Layer {
  const _Layer(
    this.w,
    this.h,
    this.stamps,
    this.opacity,
    this.fall, [
    this.sway,
    this.reverse = false,
  ]);
  final double w, h;
  final List<_Stamp> stamps;
  final double opacity, fall;
  final double? sway;
  final bool reverse;
}

List<_Stamp> _confetti(List<int> colours, int n) {
  const at = [
    [
      [42.0, 52.0, 20.0, 1.0],
      [172.0, 112.0, -40.0, 1.2],
      [92.0, 204.0, 75.0, .9],
      [204.0, 258.0, 150.0, 1.0],
      [26.0, 266.0, -110.0, .8],
      [130.0, 30.0, 60.0, .7],
      [214.0, 170.0, 10.0, .9],
      [60.0, 130.0, -25.0, .75],
    ],
    [
      [30.0, 40.0, -60.0, .6],
      [130.0, 90.0, 35.0, .55],
      [70.0, 170.0, 120.0, .6],
      [160.0, 190.0, 80.0, .5],
      [100.0, 20.0, 15.0, .5],
    ],
  ];
  return [
    for (final (i, a) in at[n].indexed)
      _p(_bit, a[0], a[1], a[2], a[3], colours[(i + n) % colours.length]),
  ];
}

final _snowA = [
  _dot(18, 22, 2.2, .9),
  _dot(64, 80, 1.6, .7),
  _dot(120, 30, 2.6, .85),
  _dot(170, 110, 1.8, .7),
  _dot(36, 150, 2.4, .8),
  _dot(96, 176, 1.5, .6),
  _dot(150, 170, 2.1, .8),
  _dot(186, 40, 1.4, .6),
  _dot(84, 124, 2, .75),
];
final _snowB = [
  _dot(12, 30, 1.1, .7),
  _dot(50, 12, .9, .6),
  _dot(88, 60, 1.3, .7),
  _dot(124, 100, 1, .6),
  _dot(30, 96, 1.2, .65),
  _dot(70, 126, .9, .55),
  _dot(108, 22, 1, .6),
];
const _gold = [0xFFFFD76A, 0xFFF4F4F8, 0xFFC9A43A, 0xFFFFF3C4];
const _party = [0xFFFF5C7A, 0xFFFFD24D, 0xFF4DA3FF, 0xFF5FD08A, 0xFFB889FF];

final _layers = <String, List<_Layer>>{
  'thanksgiving': [
    _Layer(
      240,
      300,
      [
        _p(_leaf, 42, 52, 20, 1.35, 0xFFE8912D),
        _p(_leaf, 172, 112, -40, 1.6, 0xFFC8502A),
        _p(_leaf, 92, 204, 75, 1.15, 0xFFF0C04A),
        _p(_leaf, 204, 258, 150, 1.2, 0xFFD9742A),
        _p(_leaf, 26, 266, -110, .95, 0xFFB5432A),
      ],
      .55,
      24,
      7,
    ),
    _Layer(
      180,
      220,
      [
        _p(_leaf, 30, 40, -60, .8, 0xFFF0C04A),
        _p(_leaf, 130, 90, 35, .7, 0xFFE8912D),
        _p(_leaf, 70, 170, 120, .75, 0xFFC8502A),
      ],
      .3,
      15,
      5,
      true,
    ),
  ],
  'christmas': [_Layer(200, 200, _snowA, .8, 13)],
  'winter': [_Layer(200, 200, _snowA, .8, 13), _Layer(140, 140, _snowB, .7, 8)],
  'newyear': [
    _Layer(240, 300, _confetti(_gold, 0), .75, 17, 5),
    _Layer(180, 220, _confetti(_gold, 1), .5, 11, 4, true),
  ],
  'birthday': [
    _Layer(240, 300, _confetti(_party, 0), .75, 17, 5),
    _Layer(180, 220, _confetti(_party, 1), .5, 11, 4, true),
  ],
};

/// The moving art of a seasonal theme. Each card starts at its own random
/// point, so cards side by side don't move in step, and the art stands
/// still when the device asks for less motion.
class SeasonalArt extends StatefulWidget {
  const SeasonalArt({super.key, required this.theme});
  final String theme;

  @override
  State<SeasonalArt> createState() => _SeasonalArtState();
}

class _SeasonalArtState extends State<SeasonalArt>
    with SingleTickerProviderStateMixin {
  final _seed = math.Random().nextDouble();
  // A long loop: every layer's period divides into it closely enough.
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(minutes: 10),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _SeasonPainter(widget.theme, _clock, _seed),
        size: Size.infinite,
      ),
    ),
  );
}

class _SeasonPainter extends CustomPainter {
  _SeasonPainter(this.theme, this.clock, this.seed) : super(repaint: clock);
  final String theme;
  final Animation<double> clock;
  final double seed;

  @override
  void paint(Canvas canvas, Size size) {
    final secs = clock.value * 600 + seed * 600;
    final dx = (seed * 240).roundToDouble();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (theme == 'newyear') {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            center: Alignment.topCenter,
            radius: .7,
            colors: [const Color(0x29FFD76A), const Color(0x00FFD76A)],
          ).createShader(Offset.zero & size),
      );
    }
    if (theme == 'winter') _drifts(canvas, size);
    for (final l in _layers[theme] ?? const <_Layer>[]) {
      final fall = (secs / l.fall % 1) * l.h;
      var sway = 0.0;
      if (l.sway case final p?) {
        // ease-in-out back and forth, as CSS's alternate
        final f = secs / p % 2;
        final x = f < 1 ? f : 2 - f;
        final e = .5 - math.cos(x * math.pi) / 2;
        sway = (l.reverse ? 1 - e : e) * 20 - 10;
      }
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..color = Colors.white.withValues(alpha: l.opacity),
      );
      for (var y = fall - l.h; y < size.height; y += l.h) {
        for (
          var x = (dx % l.w) - l.w - 12 + sway;
          x < size.width + 12;
          x += l.w
        ) {
          _tile(canvas, l.stamps, Offset(x, y));
        }
      }
      canvas.restore();
    }
    if (theme == 'christmas') _trees(canvas, size, secs, dx);
    canvas.restore();
  }

  void _tile(Canvas canvas, List<_Stamp> stamps, Offset at) {
    for (final s in stamps) {
      final paint = Paint()..color = s.c;
      if (s.d == null) {
        canvas.drawCircle(at + Offset(s.x, s.y), s.r, paint);
        continue;
      }
      canvas.save();
      canvas.translate(at.dx + s.x, at.dy + s.y);
      canvas.rotate(s.rot * math.pi / 180);
      canvas.scale(s.s);
      canvas.translate(-12, -12);
      canvas.drawPath(svgPath(s.d!), paint);
      canvas.restore();
    }
  }

  void _drifts(Canvas canvas, Size size) {
    final b = size.height;
    final paint = Paint()..color = const Color(0xFFEAF3FF);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * .18, b),
        width: 220,
        height: 38,
      ),
      paint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * .52, b),
        width: 300,
        height: 30,
      ),
      Paint()..color = const Color(0xFFDFEAFA),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * .88, b),
        width: 240,
        height: 42,
      ),
      paint,
    );
  }

  // A row of three trees on snow, 170 x 64, repeated along the bottom; half
  // the bulbs twinkle.
  void _trees(Canvas canvas, Size size, double secs, double dx) {
    const row = [
      (28.0, 2.4, 0xFF1D5C40),
      (84.0, 2.9, 0xFF174A34),
      (136.0, 1.9, 0xFF236B4A),
    ];
    const bulbs = [
      (12.0, 6.2),
      (10.6, 7.2),
      (13.2, 10.2),
      (9.4, 11.6),
      (14.6, 12.0),
      (11.2, 13.9),
      (7.0, 16.4),
      (10.2, 15.3),
      (13.6, 16.8),
      (17.0, 16.2),
    ];
    const colours = [0xFFFF5252, 0xFFFFD24D, 0xFF4DA3FF, 0xFFFFFFFF];
    // 1.6 s ease-in-out alternate between lit and .12
    final f = secs / 1.6 % 2;
    final twinkle = (f < 1 ? f : 2 - f) < .5 ? 1.0 : .12;
    final top = size.height - 64;
    for (var x0 = (dx % 170) - 170; x0 < size.width; x0 += 170) {
      for (final (x, s, fill) in row) {
        final y = 58 - 9 * s;
        _tile(canvas, [_p(_tree, x, y, 0, s, fill)], Offset(x0, top));
        for (final (i, (u, v)) in bulbs.indexed) {
          final c = Offset(x0 + x + (u - 12) * s, top + y + (v - 12) * s);
          final o = i.isOdd ? 1.0 : twinkle;
          final colour = Color(colours[i % 4]);
          canvas.drawCircle(
            c,
            3.4,
            Paint()..color = colour.withValues(alpha: .28 * o),
          );
          canvas.drawCircle(
            c,
            1.3,
            Paint()..color = colour.withValues(alpha: o),
          );
        }
      }
      canvas.drawRect(
        Rect.fromLTWH(x0, top + 57, 170, 7),
        Paint()..color = const Color(0xFFEAF3FF),
      );
    }
  }

  @override
  bool shouldRepaint(_SeasonPainter old) => old.theme != theme;
}

// ---------------------------------------------------------------------------
// The dressed-up hub of a seasonal theme, drawn for a hub of radius 50 at
// 100, 100 and scaled to the hub it sits on.

/// The fill of a hub in [theme], or null for the plain one.
Paint? hubPaint(String theme, Rect hub) => switch (theme) {
  'thanksgiving' => _radial(hub, const [Color(0xFFFFB055), Color(0xFFE2700F)]),
  'winter' => Paint()..color = const Color(0xFFDFEAF7),
  'newyear' => _radial(hub, const [
    Color(0xFFFFFBE6),
    Color(0xFFFFD76A),
    Color(0xFFB8861A),
  ]),
  'birthday' => _radial(hub, const [Color(0xFFFFB3D1), Color(0xFFE8457F)]),
  _ => null,
};

/// The color of the number on a hub in [theme], or null for the plain one.
Color? hubInk(String theme) => switch (theme) {
  'thanksgiving' => const Color(0xFF3B1C08),
  'newyear' => const Color(0xFF4A3200),
  'birthday' => const Color(0xFF4A0F2A),
  _ => null,
};

Paint _radial(Rect hub, List<Color> colors) => Paint()
  ..shader = RadialGradient(
    center: const Alignment(-.2, -.4),
    radius: .8,
    colors: colors,
  ).createShader(hub);

const _hubSnow =
    'M58 73A50 50 0 0 1 142 73C136 80 128 70 120 76C113 81 108 72 100 76C92 80 88 71 80 77C72 82 64 72 58 73Z';

/// Draws [theme]'s hub art over a hub at [c] of radius [r]. [snowOnly]
/// draws only the snow cap, as on album art.
void paintHubArt(
  Canvas canvas,
  String theme,
  Offset c,
  double r, {
  bool snowOnly = false,
}) {
  if (snowOnly && theme != 'christmas' && theme != 'winter') return;
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.scale(r / 50);
  canvas.translate(-100, -100);
  Paint fill(int c, [double o = 1]) =>
      Paint()..color = Color(c).withValues(alpha: o);
  final ribs = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  if (snowOnly) theme = 'winter';
  switch (theme) {
    case 'thanksgiving':
      ribs.color = const Color(0x4D8A3C00);
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(100, 100),
          width: 34,
          height: 98.4,
        ),
        ribs,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(100, 100),
          width: 70,
          height: 99.2,
        ),
        ribs,
      );
      canvas.drawPath(
        svgPath(
          'M96.5 52.5C96 45 99 41.5 104.5 40.5L106.5 44.5C103.5 45.5 102.5 48 102.8 52.5Z',
        ),
        fill(0xFF5D7A2E),
      );
    case 'christmas':
      canvas.save();
      canvas.clipPath(
        Path()..addOval(
          Rect.fromCircle(center: const Offset(100, 100), radius: 50),
        ),
      );
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(100, 81), width: 62, height: 30),
        fill(0xFFF6C9A4),
      );
      canvas.drawRect(const Rect.fromLTWH(50, 50, 100, 19), fill(0xFFC8202B));
      canvas.restore();
      canvas.drawPath(
        svgPath('M78 55C96 38 138 42 151.5 73L144 77A50 50 0 0 0 78 55Z'),
        fill(0xFFC8202B),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(52, 64, 96, 11),
          const Radius.circular(5.5),
        ),
        fill(0xFFFFFFFF),
      );
      canvas.drawCircle(const Offset(148.5, 77), 6, fill(0xFFFFFFFF));
      canvas.drawCircle(const Offset(88, 82), 2.4, fill(0xFF2A1C16));
      canvas.drawCircle(const Offset(112, 82), 2.4, fill(0xFF2A1C16));
      canvas.drawCircle(const Offset(79, 87), 4.5, fill(0xFFF09A8A, .55));
      canvas.drawCircle(const Offset(121, 87), 4.5, fill(0xFFF09A8A, .55));
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(91.5, 93), width: 20, height: 10),
        fill(0xFFFFFFFF),
      );
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(108.5, 93), width: 20, height: 10),
        fill(0xFFFFFFFF),
      );
      canvas.drawCircle(const Offset(100, 89), 4, fill(0xFFE8907C));
    case 'winter':
      canvas.drawPath(
        svgPath(_hubSnow).shift(const Offset(0, 2)),
        fill(0xFF3C6496, .25),
      );
      canvas.drawPath(svgPath(_hubSnow), fill(0xFFFFFFFF));
    case 'newyear':
      ribs
        ..color = const Color(0x597A5200)
        ..strokeWidth = 1.2;
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(100, 100),
          width: 34,
          height: 98.4,
        ),
        ribs,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(100, 100),
          width: 70,
          height: 99.2,
        ),
        ribs,
      );
      canvas.drawPath(
        svgPath('M56.7 75H143.3M50.6 100H149.4M56.7 125H143.3'),
        ribs,
      );
      canvas.drawPath(
        svgPath(
          'M72 62L74 68L80 70L74 72L72 78L70 72L64 70L70 68ZM124 118L125.5 122.5L130 124L125.5 125.5L124 130L122.5 125.5L118 124L122.5 122.5Z',
        ),
        fill(0xFFFFFFFF, .9),
      );
    case 'birthday':
      canvas.drawPath(svgPath('M100 148L94.5 155H105.5Z'), fill(0xFFD63A72));
      canvas.save();
      canvas.translate(80, 76);
      canvas.rotate(35 * math.pi / 180);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 18, height: 30),
        fill(0xFFFFFFFF, .4),
      );
      canvas.restore();
  }
  canvas.restore();
}

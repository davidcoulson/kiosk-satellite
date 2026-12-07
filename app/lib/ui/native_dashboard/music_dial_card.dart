import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../managers/native_dashboards/dashboard_model.dart';
import '../../managers/native_dashboards/entity_store.dart';
import '../dominant_color.dart';
import '../mdi_icon.dart';
import 'card_picture.dart';
import 'dashboard_cards.dart';
import 'dashboard_layout.dart' show measuredCardHeights;
import 'dashboard_theme.dart' show DashboardMetrics;
import 'dial_cards.dart';
import 'light_studio_card.dart';
import 'light_studio_look.dart';
import 'template_cards.dart' show ReportHeight;

/// The Music dial card, light-studio-card's music-dial-card on a native
/// dashboard: a media player in the Light studio card's look, a volume dial
/// around the album art, the track, the buttons the player supports and
/// optional `favorites` that start something playing. Under the header the
/// dial sits above the track, and beside it on a card 520 wide or more.
/// `theme` and `birthdays` as on the Light studio card.

/// Home Assistant's MediaPlayerEntityFeature bits the card reads.
const _pause = 1,
    _volume = 4,
    _prev = 16,
    _next = 32,
    _turnOn = 128,
    _turnOff = 256,
    _playMedia = 512,
    _stop = 4096,
    _play = 16384;
const _shuffle = 32768, _repeat = 262144;

/// Seconds played and seconds long, counting on from the last report while
/// playing; null when the length is not known.
(double, double)? mediaPosition(EntityState s, DateTime now) {
  final a = s.attributes;
  final dur = a['media_duration'], pos = a['media_position'];
  if (dur is! num || dur <= 0 || pos is! num) return null;
  var run = 0.0;
  final at = DateTime.tryParse('${a['media_position_updated_at']}');
  if (s.state == 'playing' && at != null) {
    run = math.max(0, now.difference(at).inMilliseconds / 1000);
  }
  return ((pos + run).clamp(0, dur).toDouble(), dur.toDouble());
}

String _clock(double s) =>
    '${s ~/ 60}:${(s % 60).floor().toString().padLeft(2, '0')}';

/// The card's `favorites` that can be played: a name and a content id each.
List<Map<String, Object?>> musicFavorites(Object? config) => [
  if (config is List)
    for (final f in config)
      if (f is Map && f['name'] is String && f['media_content_id'] is String)
        f.cast<String, Object?>(),
];

/// The height a Music dial card takes: what it measured, or a guess.
double musicDialHeight(DashboardCard card, double width, DashboardMetrics m) =>
    measuredCardHeights.of(card, width) ??
    (width >= 520 ? 2 * m.inset + 380 : 2 * m.inset + 600);

class MusicDialCard extends StatefulWidget {
  const MusicDialCard({super.key, required this.card, required this.scope});

  final DashboardCard card;
  final CardScope scope;

  @override
  State<MusicDialCard> createState() => _MusicDialCardState();
}

class _MusicDialCardState extends State<MusicDialCard> {
  /// The volume the person just set, shown until Home Assistant reports back.
  int? _over;
  var _overUntil = DateTime(0);

  /// A finger is on the volume ring, so it glows.
  var _turning = false;

  /// The album art the rings take their color from, and that color.
  String? _artKey;
  Color? _artColor;
  Uint8List? _artBytes;
  Timer? _overT, _tick;
  var _sentAt = DateTime(0);
  int? _sent;

  CardScope get _scope => widget.scope;

  @override
  void initState() {
    super.initState();
    // Moves the progress bar on each second.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final id = widget.card.entity;
      if (mounted &&
          id != null &&
          _scope.manager.entities.watch(id).value?.state == 'playing') {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _overT?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  void _call(String service, [Map<String, Object?>? data]) => unawaited(
    _scope.manager.runAction({
      'action': 'perform-action',
      'perform_action': 'media_player.$service',
      'target': {'entity_id': widget.card.entity},
      'data': ?data,
    }),
  );

  /// Shows [v] at once and, at most four times a second or when [last],
  /// sends it.
  void _setVolume(int v, {bool last = false}) {
    _over = v;
    _overUntil = DateTime.now().add(const Duration(milliseconds: 2500));
    _overT?.cancel();
    _overT = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() {});
    });
    setState(() {});
    final now = DateTime.now();
    if (v != _sent && (last || now.difference(_sentAt).inMilliseconds >= 250)) {
      _sent = v;
      _sentAt = now;
      _call('volume_set', {'volume_level': v / 100});
    }
    // The next gesture sends afresh, whatever moved the volume meanwhile.
    if (last) _sent = null;
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.card.entity;
    if (id == null) {
      return CardShell(scope: _scope, child: const SizedBox());
    }
    return ValueListenableBuilder<EntityState?>(
      valueListenable: _scope.manager.entities.watch(id),
      builder: (context, st, _) {
        if (st == null) {
          return CardShell(
            scope: _scope,
            child: Center(
              child: Text('$id not found', style: _scope.secondaryText),
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, box) => ClipRect(
            child: ReportHeight(
              onHeight: (h) =>
                  measuredCardHeights.report(widget.card, box.maxWidth, h),
              child: _card(st, box.maxWidth),
            ),
          ),
        );
      },
    );
  }

  /// Reads the cover's own color for the rings, lifted so it shows on a
  /// dark card. A cover that will not load keeps the skin's color.
  void _followArt(({Uri uri, Map<String, String> headers})? art) {
    final key = art?.uri.toString();
    if (key == _artKey) return;
    _artKey = key;
    if (art == null) {
      _artColor = null;
      _artBytes = null;
      return;
    }
    unawaited(() async {
      Color? color;
      Uint8List? bytes;
      try {
        final r = await http
            .get(art.uri, headers: art.headers)
            .timeout(const Duration(seconds: 10));
        if (r.statusCode == 200) {
          bytes = r.bodyBytes;
          color = await dominantColorOf(bytes);
        }
      } catch (_) {}
      if (!mounted || _artKey != key) return;
      setState(() {
        _artBytes = bytes;
        _artColor = color == null
            ? null
            : (HSLColor.fromColor(color).withLightness(
                math.max(.62, HSLColor.fromColor(color).lightness),
              )).toColor();
      });
    }());
  }

  Widget _card(EntityState st, double width) {
    final cfg = widget.card.config, a = st.attributes;
    final look = StudioLook.of(cfg, _scope);
    final wide = width >= 520;
    final s = StudioStyle(_scope, look, width <= 420);
    final feat = a['supported_features'] is int
        ? a['supported_features'] as int
        : 0;
    final na = st.state == 'unavailable', off = st.state == 'off';
    final playing = st.state == 'playing';
    final level = a['volume_level'];
    final v = DateTime.now().isBefore(_overUntil) && _over != null
        ? _over!
        : ((level is num ? level.clamp(0, 1) : 0) * 100).round();
    final canVol = !na && feat & _volume != 0;
    final pic = [
      a['entity_picture_local'],
      a['entity_picture'],
    ].whereType<String>().where((u) => u.isNotEmpty).firstOrNull;
    final at = _scope.manager.haImage(pic);
    _followArt(at);
    final p = mediaPosition(st, DateTime.now());
    final more = runCardAction(_scope, const {
      'action': 'more-info',
    }, st.entityId);
    final state = switch (st.state) {
      'playing' => 'Playing',
      'paused' => 'Paused',
      'buffering' => 'Buffering',
      'idle' => 'Idle',
      'standby' => 'Standby',
      'on' => 'On',
      'off' => 'Off',
      'unavailable' => 'Unavailable',
      _ => 'Unknown',
    };

    final header = Row(
      children: [
        studioTile(
          s,
          size: wide ? 60 : 48,
          child: MdiIcon(
            name: widget.card.icon ?? st.icon ?? 'mdi:speaker',
            size: wide ? 32 : 26,
            color: look.text,
            fallback: Icons.speaker_outlined,
          ),
        ),
        SizedBox(width: s.gap * 1.5),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.card.name ?? st.friendlyName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: s.title,
              ),
              Text(
                state,
                style: s.small.copyWith(
                  color: off || na ? look.dim : look.text,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        if (feat & (off ? _turnOn : _turnOff) != 0)
          studioRound(
            s,
            icon: 'mdi:power',
            label: 'Power',
            lit: !off,
            onTap: na ? null : () => _call(off ? 'turn_on' : 'turn_off'),
          ),
      ],
    );

    final auto = wide
        ? (width * .6 - 112).clamp(200.0, 340.0)
        : math.min(252.0, width - 2 * s.pad);
    // `dial_size` sizes the dial to its slot, up to the card's width.
    final dialSize = switch (cfg['dial_size']) {
      final num d => math.min(
        d.toDouble().clamp(120.0, 340.0),
        wide ? auto : width - 2 * s.pad,
      ),
      _ => auto,
    };
    // `progress: ring` draws the song's position as a thin ring round the art.
    final ring = cfg['progress'] == 'ring';
    // The rings take the cover's color, and ease to the next song's.
    final dial = TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: _artColor ?? look.text),
      duration: const Duration(milliseconds: 600),
      builder: (context, ringColor, _) => _dial(
        look,
        dialSize,
        ring && p != null ? p.$1 / p.$2 : null,
        ringColor ?? look.text,
        v,
        canVol,
        a['is_volume_muted'] == true,
        at,
        more,
      ),
    );

    Widget button(
      String icon,
      String label,
      VoidCallback? onTap, {
      double size = 48,
      bool mode = false,
      bool pressed = false,
      bool main = false,
    }) {
      final bg = main
          ? look.sel
          : mode && !pressed
          ? Colors.transparent
          : look.chip;
      return Semantics(
        button: true,
        label: label,
        toggled: mode ? pressed : null,
        enabled: onTap != null,
        // A button the player does not support stays, greyed out.
        child: Opacity(
          opacity: onTap == null ? .35 : 1,
          child: Material(
            color: bg,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: na ? null : _scope.tapped(onTap),
              child: SizedBox.square(
                dimension: size,
                child: Center(
                  child: MdiIcon(
                    name: icon,
                    size: size * .47,
                    color: main
                        ? look.selText
                        : mode && !pressed
                        ? look.dim
                        : look.text,
                    fallback: Icons.circle_outlined,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // A player that cannot pause (a radio stream) stops instead.
    final stops = playing && feat & _pause == 0;
    final playService = feat & _pause != 0
        ? 'media_play_pause'
        : playing
        ? (feat & _stop != 0 ? 'media_stop' : null)
        : (feat & _play != 0 ? 'media_play' : null);
    final repeat = a['repeat'];
    final controls = Row(
      mainAxisAlignment: wide
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.center,
      children: [
        for (final b in [
          if (feat & _shuffle != 0)
            button(
              'mdi:shuffle',
              'Shuffle',
              () => _call('shuffle_set', {'shuffle': a['shuffle'] != true}),
              size: 44,
              mode: true,
              pressed: a['shuffle'] == true,
            ),
          if (feat & _prev != 0)
            button(
              'mdi:skip-previous',
              'Previous track',
              () => _call('media_previous_track'),
            ),
          button(
            stops
                ? 'mdi:stop'
                : playing
                ? 'mdi:pause'
                : 'mdi:play',
            stops
                ? 'Stop'
                : playing
                ? 'Pause'
                : 'Play',
            playService == null ? null : () => _call(playService),
            size: 64,
            main: true,
          ),
          if (feat & _next != 0)
            button(
              'mdi:skip-next',
              'Next track',
              () => _call('media_next_track'),
            ),
          if (feat & _repeat != 0)
            button(
              repeat == 'one' ? 'mdi:repeat-once' : 'mdi:repeat',
              repeat == 'one' ? 'Repeat one' : 'Repeat',
              () => _call('repeat_set', {
                'repeat': switch (repeat) {
                  'off' => 'all',
                  'all' => 'one',
                  _ => 'off',
                },
              }),
              size: 44,
              mode: true,
              pressed: repeat == 'one' || repeat == 'all',
            ),
        ]) ...[
          if (!wide) SizedBox(width: s.gap * .75),
          b,
          if (!wide) SizedBox(width: s.gap * .75),
        ],
      ],
    );

    final subLine = [
      a['media_artist'],
      a['media_album_name'],
      if (ring && p != null) '${_clock(p.$1)} / ${_clock(p.$2)}',
    ].whereType<String>().where((t) => t.isNotEmpty).join(' · ');
    final favorites = musicFavorites(cfg['favorites']);
    final side = <Widget>[
      Column(
        crossAxisAlignment: wide
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Text(
            a['media_title'] is String &&
                    (a['media_title'] as String).isNotEmpty
                ? a['media_title'] as String
                : playing
                ? 'Playing'
                : 'Nothing playing',
            maxLines: wide ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            textAlign: wide ? TextAlign.start : TextAlign.center,
            style: s.title,
          ),
          Text(
            subLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: s.small,
          ),
        ],
      ),
      if (p != null && !ring)
        Row(
          children: [
            Text(_clock(p.$1), style: s.small),
            SizedBox(width: s.gap),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: p.$1 / p.$2,
                  minHeight: 6,
                  color: look.text,
                  backgroundColor: const Color(0x47808080),
                ),
              ),
            ),
            SizedBox(width: s.gap),
            Text(_clock(p.$2), style: s.small),
          ],
        ),
      // Five buttons need about 300 wide: a narrower card shrinks them.
      wide ? controls : FittedBox(fit: BoxFit.scaleDown, child: controls),
      if (favorites.isNotEmpty && feat & _playMedia != 0)
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (i, f) in favorites.indexed) ...[
                if (i > 0) SizedBox(width: s.gap * .75),
                studioChip(
                  s,
                  label: f['name'] as String,
                  selected: f['media_content_id'] == a['media_content_id'],
                  onTap: na
                      ? null
                      : () => _call('play_media', {
                          'media_content_id': f['media_content_id'],
                          'media_content_type':
                              f['media_content_type'] ?? 'music',
                        }),
                ),
              ],
            ],
          ),
        ),
    ];

    Widget gap(Widget w) => Padding(
      padding: EdgeInsets.only(top: s.gap * 1.5),
      child: w,
    );
    final body = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              dial,
              SizedBox(width: s.gap * 3),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [side.first, for (final w in side.skip(1)) gap(w)],
                ),
              ),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: dial),
              for (final w in side) gap(w),
            ],
          );

    return StudioCardBox(
      scope: _scope,
      look: look,
      on: !off && !na,
      unavailable: na,
      child: Stack(
        children: [
          // The cover, decoded tiny and stretched, as a soft wash behind
          // everything, with the card's own color over it to keep it calm.
          // The bytes the ring's color came from, so no second fetch.
          if (_artBytes case final bytes? when !na)
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 600),
                // A switcher lays its child out loosely: expand it to the card.
                child: SizedBox.expand(
                  key: ValueKey(_artKey),
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: 24,
                      sigmaY: 24,
                      tileMode: TileMode.clamp,
                    ),
                    child: Image.memory(
                      bytes,
                      cacheWidth: 32,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          if (_artBytes != null && !na)
            Positioned.fill(
              // A halo behind the disc that fades into the card by the
              // edges and the controls, so it reads as light from the cover.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -.3),
                    radius: .85,
                    colors: [
                      _scope.theme.card.withValues(alpha: .6),
                      _scope.theme.card.withValues(alpha: .85),
                      _scope.theme.card,
                    ],
                    stops: const [0, .55, 1],
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.all(s.pad),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // `show_header: false` leaves out the speaker's icon, name and state.
                if (cfg['show_header'] != false) ...[
                  header,
                  SizedBox(height: s.gap * 2),
                ],
                Opacity(
                  opacity: na ? .4 : 1,
                  child: IgnorePointer(ignoring: na, child: body),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The volume ring around the album art, which opens more info.
  Widget _dial(
    StudioLook look,
    double size,
    double? progress,
    Color ring,
    int v,
    bool canVol,
    bool muted,
    ({Uri uri, Map<String, String> headers})? art,
    VoidCallback? more,
  ) {
    final stroke = size * .05;
    final inner = size * .684;
    // A cover wears only the snow; with no cover a seasonal theme shows its
    // whole hub. Christmas gets the snow too, not Santa.
    final theme = look.theme == 'christmas' ? 'winter' : look.theme;
    final dressed = look.seasonal && (art == null || theme == 'winter');
    final disc = art == null
        ? Container(
            decoration: BoxDecoration(shape: BoxShape.circle, color: look.chip),
            alignment: Alignment.center,
            child: dressed
                ? null
                : MdiIcon(
                    name: 'mdi:music',
                    size: inner * .32,
                    color: look.dim,
                    fallback: Icons.music_note,
                  ),
          )
        : ClipOval(
            // A new song's cover fades in over the last one.
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 600),
              child: CardPicture(
                key: ValueKey(art.uri),
                url: art.uri.toString(),
                headers: art.headers,
                errorBuilder: (_, _, _) => ColoredBox(color: look.chip),
              ),
            ),
          );
    return Semantics(
      slider: canVol,
      label: 'Volume',
      value: '$v%',
      child: DialGestures(
        size: size,
        stroke: stroke,
        enabled: canVol,
        onChanged: (f) {
          _turning = true;
          _setVolume((f * 100).round());
        },
        onDone: () {
          setState(() => _turning = false);
          if (_over != null && DateTime.now().isBefore(_overUntil)) {
            _setVolume(_over!, last: true);
          }
        },
        onTap: more,
        child: Stack(
          children: [
            Center(
              child: SizedBox.square(dimension: inner, child: disc),
            ),
            if (progress != null)
              Positioned.fill(
                child: CustomPaint(
                  painter: _ProgressRing(
                    progress.clamp(0, 1).toDouble(),
                    inner / 2 + stroke * .9,
                    ring,
                  ),
                ),
              ),
            if (dressed)
              Positioned.fill(
                child: CustomPaint(
                  painter: _ArtHubPainter(theme, inner / 2, art != null),
                ),
              ),
            if (canVol)
              Positioned.fill(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: _turning ? 1 : 0),
                  duration: const Duration(milliseconds: 250),
                  builder: (context, glow, _) => CustomPaint(
                    painter: DialPainter(
                      value: v / 100,
                      track: const Color(0x47808080),
                      color: ring,
                      stroke: stroke,
                      glow: glow,
                    ),
                  ),
                ),
              ),
            // `volume_label: false` leaves the ring to show the volume alone.
            if (canVol && widget.card.config['volume_label'] != false)
              Align(
                alignment: Alignment.bottomCenter,
                child: Text(
                  muted ? 'MUTED' : 'VOL $v',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1,
                    color: look.dim,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A seasonal theme's hub art over the album art: the snow cap over a
/// cover, or the whole dressed hub with no cover.
class _ArtHubPainter extends CustomPainter {
  const _ArtHubPainter(this.theme, this.r, this.cover);
  final String theme;
  final double r;
  final bool cover;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    if (!cover) {
      canvas.drawCircle(
        c,
        r,
        hubPaint(theme, Rect.fromCircle(center: c, radius: r)) ??
            (Paint()..color = const Color(0xFFDFEAF7)),
      );
    }
    paintHubArt(canvas, theme, c, r, snowOnly: cover);
  }

  @override
  bool shouldRepaint(_ArtHubPainter old) =>
      old.theme != theme || old.r != r || old.cover != cover;
}

/// The song's position as a thin ring, clockwise from the top.
class _ProgressRing extends CustomPainter {
  const _ProgressRing(this.value, this.r, this.color);
  final double value, r;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: r);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      paint..color = const Color(0x33808080),
    );
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * value,
      false,
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(_ProgressRing old) =>
      old.value != value || old.r != r || old.color != color;
}

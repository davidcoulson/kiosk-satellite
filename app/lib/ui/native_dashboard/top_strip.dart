import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../mdi_icon.dart';
import 'dashboard_cards.dart';
import 'home_cards.dart';
import 'probe_banner.dart';

/// How many top strips are on screen. While one is, the notification
/// overlay hangs ordinary notices from the top edge into it as a tab
/// instead of drawing their cards.
final topStripsShown = ValueNotifier<int>(0);

/// The strip's height on a screen of [size]: the band the cards move
/// down by, and the notice tab's settled height.
double topStripHeight(Size size) => size.height * .12;

/// A dashboard's top strip (`top_strip` in its document): the time and
/// date on the left and the weather now on the right, as plain text on
/// the panel's background, with the middle left for notices.
class TopStrip extends StatefulWidget {
  const TopStrip({
    super.key,
    required this.scope,
    this.weather,
    this.alarm,
    this.alarmSize = .65,
    this.feelsLike,
    this.probes = const [],
  });

  final CardScope scope;
  final String? weather;

  /// An alarm panel whose state shows as a shield at the far right.
  final String? alarm;

  /// The alarm badge's height as a share of the strip's (`alarm_size`).
  final double alarmSize;

  /// A sensor with the feels-like temperature (`feels_like`), for a
  /// weather entity without `apparent_temperature`.
  final String? feelsLike;

  /// Meat probes whose cook shows in the strip's middle (`probes`).
  final List<MeatProbe> probes;

  @override
  State<TopStrip> createState() => _TopStripState();
}

class _TopStripState extends State<TopStrip> {
  Timer? _minute;
  bool _counted = false;

  /// Turns between the temperature and the feels-like one, every
  /// [_turn], while they differ.
  static const _turn = Duration(seconds: 5);
  Timer? _flip;
  bool _feels = false;

  @override
  void initState() {
    super.initState();
    _tick();
    _flip = Timer.periodic(_turn, (_) {
      if (mounted) setState(() => _feels = !_feels);
    });
  }

  void _tick() {
    final now = DateTime.now();
    _minute = Timer(
      Duration(seconds: 60 - now.second, milliseconds: -now.millisecond + 50),
      () {
        if (!mounted) return;
        setState(() {});
        _tick();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Counted only while it is the strip on screen: a kept view or a
    // dashboard under another one waits offstage with its tickers off.
    final on = TickerMode.valuesOf(context).enabled;
    if (on != _counted) {
      _counted = on;
      topStripsShown.value += on ? 1 : -1;
    }
  }

  @override
  void dispose() {
    _minute?.cancel();
    _flip?.cancel();
    if (_counted) topStripsShown.value -= 1;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    final screen = MediaQuery.sizeOf(context);
    final height = topStripHeight(screen);
    final cook = probeBannerFor(scope, widget.probes, screen, height);
    final big = TextStyle(
      fontSize: height * .62,
      height: 1,
      fontWeight: FontWeight.w500,
      color: t.text,
    );
    final small = TextStyle(fontSize: height * .22, color: t.muted);
    final now = DateTime.now();
    final time = (MediaQuery.alwaysUse24HourFormatOf(context)
        ? DateFormat.Hm()
        : DateFormat('h:mm'));
    final store = scope.manager.entities;
    final entity = widget.weather;
    final strip = SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: m.inset * 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(time.format(now), style: big),
            SizedBox(width: m.inset),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(DateFormat.EEEE().format(now), style: small),
                Text(DateFormat.MMMMd().format(now), style: small),
              ],
            ),
            const Spacer(),
            if (entity != null)
              ListenableBuilder(
                listenable: Listenable.merge([
                  store.watch(entity),
                  store.watch('sun.sun'),
                  if (widget.feelsLike case final f?) store.watch(f),
                ]),
                builder: (context, _) {
                  final s = store[entity];
                  if (s == null || s.unavailable) {
                    return const SizedBox.shrink();
                  }
                  final temp = s.attributes['temperature'];
                  final feels = switch (widget.feelsLike) {
                    final String f => num.tryParse('${store[f]?.state}'),
                    null => switch (s.attributes['apparent_temperature']) {
                      final num v => v,
                      _ => null,
                    },
                  };
                  // Feels like only while it rounds to another number.
                  final showFeels =
                      _feels &&
                      temp is num &&
                      feels != null &&
                      feels.round() != temp.round();
                  // The glyph says the conditions: no word beside it.
                  return Row(
                    children: [
                      weatherGlyph(
                        t,
                        s.state,
                        height * .55,
                        night: store['sun.sun']?.state == 'below_horizon',
                      ),
                      SizedBox(width: m.gap),
                      if (temp is num)
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 400),
                          child: Row(
                            key: ValueKey(showFeels),
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (showFeels) ...[
                                Text(
                                  'Feels\nlike',
                                  textAlign: TextAlign.right,
                                  style: small.copyWith(height: 1.05),
                                ),
                                SizedBox(width: m.gap),
                              ],
                              Text(
                                '${(showFeels ? feels : temp).round()}°',
                                style: big,
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            if (widget.alarm case final alarm?) ...[
              SizedBox(width: m.inset * 2),
              _AlarmShield(
                scope: scope,
                entity: alarm,
                size: height * widget.alarmSize,
              ),
            ],
          ],
        ),
      ),
    );
    return cook == null
        ? strip
        : Stack(
            children: [
              strip,
              Positioned.fill(child: cook),
            ],
          );
  }
}

/// The alarm panel's state icon, display only: steady green glow while
/// disarmed, a red glow pulsing every 2 s while armed or on its way to
/// it, and faster once triggered.
class _AlarmShield extends StatefulWidget {
  const _AlarmShield({
    required this.scope,
    required this.entity,
    required this.size,
  });

  final CardScope scope;
  final String entity;
  final double size;

  @override
  State<_AlarmShield> createState() => _AlarmShieldState();
}

class _AlarmShieldState extends State<_AlarmShield>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this);

  static const _green = Color(0xFF7CFC00), _red = Color(0xFFDC143C);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// Home Assistant's icon for each state.
  static String _icon(String state) => switch (state) {
    'disarmed' => 'mdi:shield-off',
    'armed_away' => 'mdi:shield-lock',
    'armed_home' => 'mdi:shield-home',
    'armed_night' => 'mdi:shield-moon',
    'armed_vacation' => 'mdi:shield-airplane',
    'armed_custom_bypass' => 'mdi:security',
    'triggered' => 'mdi:bell-ring',
    _ => 'mdi:shield-outline',
  };

  @override
  Widget build(BuildContext context) {
    final store = widget.scope.manager.entities;
    return ListenableBuilder(
      listenable: store.watch(widget.entity),
      builder: (context, _) {
        final s = store[widget.entity];
        if (s == null || s.unavailable) {
          _pulse.stop();
          return const SizedBox.shrink();
        }
        final calm = s.state == 'disarmed';
        final period = Duration(
          milliseconds: s.state == 'triggered' ? 600 : 1000,
        );
        if (calm) {
          _pulse.stop();
        } else if (!_pulse.isAnimating || _pulse.duration != period) {
          _pulse
            ..duration = period
            ..repeat(reverse: true);
        }
        final icon = s.icon ?? _icon(s.state);
        // The icon in a round badge tinted with the state's color, the
        // glow on the badge, as the alarm card on dashboard-test draws it.
        Widget badge(Color c, double glowAlpha, double blur) => Container(
          width: widget.size,
          height: widget.size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            // Opaque: a translucent fill lets the glow under it flood the
            // whole badge.
            color: Color.alphaBlend(c.withValues(alpha: .18), Colors.black),
            border: Border.all(color: c, width: 2),
            boxShadow: [
              BoxShadow(
                color: c.withValues(alpha: glowAlpha),
                blurRadius: blur,
              ),
            ],
          ),
          child: MdiIcon(
            name: icon,
            size: widget.size * .55,
            color: c,
            fallback: Icons.shield_outlined,
          ),
        );
        if (calm) return badge(_green, 1, 4);
        return AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) {
            final k = Curves.easeInOut.transform(_pulse.value);
            return Opacity(
              opacity: 1 - .4 * k,
              child: badge(_red, .5 + .4 * k, 4 + 6 * k),
            );
          },
        );
      },
    );
  }
}

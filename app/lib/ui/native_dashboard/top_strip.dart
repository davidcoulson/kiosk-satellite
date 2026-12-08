import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'dashboard_cards.dart';
import 'home_cards.dart';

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
  const TopStrip({super.key, required this.scope, this.weather});

  final CardScope scope;
  final String? weather;

  @override
  State<TopStrip> createState() => _TopStripState();
}

class _TopStripState extends State<TopStrip> {
  Timer? _minute;
  bool _counted = false;

  @override
  void initState() {
    super.initState();
    _tick();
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
    if (_counted) topStripsShown.value -= 1;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    final height = topStripHeight(MediaQuery.sizeOf(context));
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
    return SizedBox(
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
                ]),
                builder: (context, _) {
                  final s = store[entity];
                  if (s == null || s.unavailable) {
                    return const SizedBox.shrink();
                  }
                  final temp = s.attributes['temperature'];
                  return Row(
                    children: [
                      Text(
                        scope.manager.stateWord('weather', s.state),
                        style: small,
                      ),
                      SizedBox(width: m.inset),
                      weatherGlyph(
                        t,
                        s.state,
                        height * .55,
                        night: store['sun.sun']?.state == 'below_horizon',
                      ),
                      SizedBox(width: m.gap),
                      if (temp is num) Text('${temp.round()}°', style: big),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

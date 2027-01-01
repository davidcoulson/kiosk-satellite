import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';

import '../../core/locale_dates.dart';
import '../../l10n/messages.dart';
import '../../managers/calendar/calendar_model.dart';
import '../../managers/native_dashboards/drive_time.dart';
import '../../managers/native_dashboards/entity_store.dart';
import '../../managers/native_dashboards/dashboard_model.dart';
import '../mdi_icon.dart';
import 'dashboard_cards.dart';
import 'dashboard_theme.dart';
import 'card_picture.dart';
import 'graph_cards.dart';
import 'template_cards.dart' show TemplatedBuilder, cardColor;
import 'top_strip.dart' show topStripHeight;
import 'weather_glyphs.dart';

/// How much room a card has, by the rows of the section grid it spans:
/// the Weather, Calendar and Shopping list cards show more as they grow.
enum CardRoom { small, medium, large }

CardRoom cardRoom(double height, DashboardMetrics m) {
  final rows = (height + m.gap) / (m.rowHeight + m.gap);
  return rows < 1.9
      ? CardRoom.small
      : rows < 3.9
      ? CardRoom.medium
      : CardRoom.large;
}

/// A weather glyph as the Clock and weather card draws it: Notebook keeps
/// its ink icons.
Widget weatherGlyph(
  DashboardTheme t,
  String? condition,
  double size, {
  bool night = false,
}) => t.sketch
    ? MdiIcon(
        name: weatherConditionIcon(condition),
        size: size,
        color: weatherConditionColor(condition),
        fallback: Icons.cloud_outlined,
      )
    : WeatherGlyph(
        condition: condition,
        size: size,
        night: night,
        dark: t.dark,
      );

/// Today's sunrise and sunset at either end of a low arc, the sun on it
/// where it is now; at night the arc dims and the sun is left off.
Widget? sunArc(
  CardScope scope,
  DateTime now,
  String Function(DateTime) clock, {
  double scale = 1,
}) {
  final t = scope.theme;
  final sun = scope.manager.entities['sun.sun'];
  DateTime? today(Object? v) {
    final at = DateTime.tryParse('${v ?? ''}')?.toLocal();
    if (at == null) return null;
    // The next one is tomorrow's once today's has passed; a day back is
    // within a minute or two of today's.
    return DateUtils.isSameDay(at, now)
        ? at
        : at.subtract(const Duration(days: 1));
  }

  final rise = today(sun?.attributes['next_rising']);
  final set = today(sun?.attributes['next_setting']);
  if (rise == null || set == null || !set.isAfter(rise)) return null;
  final up = !now.isBefore(rise) && now.isBefore(set);
  final f = now.difference(rise).inSeconds / set.difference(rise).inSeconds;
  final small = scope.captionText.copyWith(
    color: t.muted,
    fontSize: (scope.captionText.fontSize ?? 12) * scale,
  );
  return Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      children: [
        Text(clock(rise), style: small),
        const SizedBox(width: 6),
        Expanded(
          child: SizedBox(
            height: 16 * scale,
            child: CustomPaint(
              painter: SunArcPainter(
                up ? f.clamp(0, 1).toDouble() : null,
                track: t.muted.withValues(alpha: up ? .55 : .3),
                sun: const Color(0xFFFFB300),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(clock(set), style: small),
      ],
    ),
  );
}

/// The sky's color for [condition], washed faintly over a Weather card:
/// warm for sun, slate for cloud, blue for rain, indigo for a clear night.
Color? weatherSkyTint(String? condition, {required bool night}) =>
    switch (condition) {
      'sunny' ||
      'clear-night' ||
      'partlycloudy' when night => const Color(0xFF3F51B5),
      'sunny' => const Color(0xFFFFA726),
      'partlycloudy' => const Color(0xFFFFCA6B),
      'cloudy' ||
      'fog' ||
      'windy' ||
      'windy-variant' => const Color(0xFF90A4AE),
      'rainy' || 'pouring' => const Color(0xFF4F83CC),
      'lightning' || 'lightning-rainy' => const Color(0xFF7E57C2),
      'snowy' || 'snowy-rainy' || 'hail' => const Color(0xFFB3E5FC),
      'exceptional' => const Color(0xFFE57373),
      _ => null,
    };

/// Home Assistant's Weather forecast card (`weather-forecast`): the
/// condition and temperature on a small card, the day's high and low,
/// humidity and wind under them on a medium one, and the hourly or daily
/// forecast (`forecast_type`) along the bottom of a large one.
class WeatherForecastCard extends StatefulWidget {
  const WeatherForecastCard({
    super.key,
    required this.card,
    required this.scope,
  });

  final DashboardCard card;
  final CardScope scope;

  @override
  State<WeatherForecastCard> createState() => _WeatherForecastCardState();
}

class _WeatherForecastCardState extends State<WeatherForecastCard> {
  ValueListenable<List<Map>?>? _forecast;
  (String, String)? _watched;

  String get _type => switch (widget.card.config['forecast_type']) {
    'hourly' => 'hourly',
    'twice_daily' => 'twice_daily',
    _ => 'daily',
  };

  /// The forecast is only asked for when the card has room for more than
  /// the weather now.
  (String, String)? get _wanted {
    final entity = widget.card.entity;
    return entity == null ||
            widget.card.grid.rows < 2 ||
            widget.card.config['show_forecast'] == false
        ? null
        : (entity, _type);
  }

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(WeatherForecastCard old) {
    super.didUpdateWidget(old);
    if (_wanted != _watched) _watch();
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _release() {
    final was = _watched;
    if (was != null) {
      widget.scope.manager.releaseForecast(was.$1, type: was.$2);
    }
  }

  void _watch() {
    _release();
    _watched = _wanted;
    _forecast = _watched == null
        ? null
        : widget.scope.manager.watchForecast(_watched!.$1, type: _watched!.$2);
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope, card = widget.card;
    final store = scope.manager.entities;
    final entity = card.entity;
    return ListenableBuilder(
      listenable: Listenable.merge([
        if (entity != null) store.watch(entity),
        store.watch('sun.sun'),
        for (final k in const ['aqi_entity', 'uv_entity', 'gust_entity'])
          if (card.config[k] case final String id) store.watch(id),
        ?_forecast,
      ]),
      builder: (context, _) {
        final s = entity == null ? null : store[entity];
        final night = store['sun.sun']?.state == 'below_horizon';
        final sky = weatherSkyTint(s?.state, night: night);
        return CardShell(
          scope: scope,
          unavailable: s?.unavailable ?? true,
          child: Stack(
            children: [
              // A faint wash of the sky from the top left corner.
              if (sky != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(-1, -1),
                          radius: 1.6,
                          colors: [
                            sky.withValues(alpha: scope.theme.dark ? .2 : .16),
                            sky.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: runCardAction(scope, tapAction(card, entity), entity),
                  onLongPress: runCardAction(
                    scope,
                    holdAction(card, entity),
                    entity,
                  ),
                  child: LayoutBuilder(
                    builder: (context, box) => _content(
                      context,
                      box,
                      s?.state,
                      s?.attributes ?? const {},
                      s?.friendlyName,
                      night,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _content(
    BuildContext context,
    BoxConstraints box,
    String? condition,
    Map<String, Object?> a,
    String? friendlyName,
    bool night,
  ) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    final room = cardRoom(box.maxHeight, m);
    final unit = a['temperature_unit'] as String? ?? '°';
    String deg(Object? v) => v is num ? '${v.round()}$unit' : '';
    final hourly = _type == 'hourly';
    final forecast = [
      for (final f in _forecast?.value ?? const <Map>[])
        if (DateTime.tryParse('${f['datetime']}') case final DateTime at)
          (
            at: at.toLocal(),
            condition: f['condition'] as String?,
            high: f['temperature'] as num?,
            low: f['templow'] as num?,
            day: f['is_daytime'] as bool?,
          ),
    ];
    // Today's high and low: the first day's, or across the next hours.
    final day = hourly ? forecast.take(24).toList() : forecast.take(1).toList();
    final highs = [for (final f in day) ?f.high];
    final lows = [for (final f in day) ?(hourly ? f.high : f.low)];
    final high = highs.isEmpty ? null : highs.reduce(math.max);
    final low = lows.isEmpty ? null : lows.reduce(math.min);
    final name = widget.card.name ?? friendlyName ?? '';
    final word = condition == null
        ? ''
        : scope.manager.stateWord('weather', condition);

    final glyphSize = room == CardRoom.small
        ? math.min(box.maxHeight - 2 * m.gap, m.rowHeight * .8)
        : m.rowHeight;
    final now = Row(
      children: [
        weatherGlyph(t, condition, glyphSize, night: night),
        SizedBox(width: m.gap),
        Text(
          deg(a['temperature']),
          maxLines: 1,
          // `temperature_scale` makes it bigger, as a wall panel read from
          // across the room wants.
          style: scope.valueText.copyWith(
            height: 1,
            fontSize: switch (widget.card.config['temperature_scale']) {
              final num k when k > 0 =>
                (scope.valueText.fontSize ?? 24) * k.clamp(.5, 3),
              _ => null,
            },
          ),
        ),
        SizedBox(width: m.gap),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                word,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: scope.bodyText,
              ),
              if (room != CardRoom.small && name.isNotEmpty)
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: scope.secondaryText,
                ),
            ],
          ),
        ),
      ],
    );
    if (room == CardRoom.small) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: m.inset),
        child: now,
      );
    }

    // The high and low by their thermometers, then humidity (or the air
    // quality and UV, when the card names their sensors) and the wind.
    Widget detail(String? icon, String text, {String? label}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          MdiIcon(
            name: icon,
            size: m.state + 4,
            color: t.muted,
            fallback: Icons.circle_outlined,
          ),
          const SizedBox(width: 3),
        ],
        Text(
          text,
          maxLines: 1,
          semanticsLabel: label,
          style: scope.secondaryText,
        ),
      ],
    );
    final humidity = a['humidity'];
    final store = scope.manager.entities;
    String? reading(String key) => switch (widget.card.config[key]) {
      final String id => switch (store[id]?.state) {
        null || 'unknown' || 'unavailable' => null,
        final v => v,
      },
      _ => null,
    };
    final aqi = reading('aqi_entity'), uv = reading('uv_entity');
    final gust = double.tryParse(reading('gust_entity') ?? '');
    final l = l10n(context);
    final wind = a['wind_speed'];
    // Spread across the card, smaller rather than clipped on a narrow one.
    final details = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: math.max(0, box.maxWidth - 2 * m.inset),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: m.inset,
          children: [
            if (high != null)
              detail(
                'mdi:thermometer-high',
                deg(high),
                label: l.nativeDashboardsWeatherHigh(deg(high)),
              ),
            if (low != null && !(hourly && low == high))
              detail(
                'mdi:thermometer-low',
                deg(low),
                label: l.nativeDashboardsWeatherLow(deg(low)),
              ),
            if (aqi != null)
              detail(
                'mdi:weather-hazy',
                '${double.tryParse(aqi)?.round() ?? aqi} AQI',
                label: 'Air quality $aqi',
              ),
            if (uv != null) detail('mdi:weather-sunny-alert', 'UV $uv'),
            if (humidity is num && aqi == null && uv == null)
              detail(
                null,
                l10n(
                  context,
                ).nativeDashboardsWeatherHumidity('${humidity.round()}%'),
              ),
            if (wind is num)
              detail(
                'mdi:weather-windy',
                [
                  '${wind.round()} ${a['wind_speed_unit'] ?? ''}'.trim(),
                  if (gust != null) 'gust ${gust.round()}',
                ].join(', '),
              ),
          ],
        ),
      ),
    );

    // As many hours or days as fit across the card.
    final column = m.name * 3.4;
    // Today's numbers are the ones above, so the days start tomorrow.
    final skipToday =
        !hourly &&
        forecast.isNotEmpty &&
        DateUtils.isSameDay(forecast.first.at, DateTime.now());
    final strip = room == CardRoom.large && forecast.isNotEmpty
        ? forecast
              .skip(skipToday ? 1 : 0)
              .take(
                math.min(
                  // Home Assistant's `forecast_slots`: at most this many.
                  switch (widget.card.config['forecast_slots']) {
                    final num n when n >= 1 => n.toInt(),
                    _ => 1 << 30,
                  },
                  math.max(1, ((box.maxWidth - 2 * m.inset) / column).floor()),
                ),
              )
              .toList()
        : const <Never>[];
    final label = hourly ? DateFormat.j() : null;
    // Without the row now, the forecast grows into the room it left.
    final grow = widget.card.config['show_current'] == false;
    Widget fill(Widget row) =>
        grow ? Expanded(child: FittedBox(child: row)) : row;
    return Padding(
      padding: EdgeInsets.all(m.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // Without the row now, the rest keeps together in the middle.
        mainAxisAlignment: widget.card.config['show_current'] == false
            ? MainAxisAlignment.center
            : MainAxisAlignment.spaceAround,
        children: [
          // `show_current: false` leaves the row out, for a dashboard
          // whose top strip already says it.
          if (widget.card.config['show_current'] != false) ...[
            now,
            SizedBox(height: m.gap),
          ],
          // `sun_arc: true`: today's sunrise and sunset over the rest.
          if (widget.card.config['sun_arc'] == true)
            if (sunArc(
                  scope,
                  DateTime.now(),
                  (d) =>
                      (MediaQuery.alwaysUse24HourFormatOf(context)
                              ? DateFormat.Hm()
                              : DateFormat.jm())
                          .format(d),
                  scale: 1.3,
                )
                case final arc?) ...[
              arc,
              SizedBox(height: m.gap),
            ],
          details,
          if (strip.isNotEmpty) ...[
            SizedBox(height: m.gap),
            // Today above, the days ahead below; plainer on a card that
            // already says today in a top strip.
            Container(
              height: 1,
              color: grow ? t.muted.withValues(alpha: .5) : t.cardBorder,
            ),
            SizedBox(height: m.gap),
            fill(
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final f in strip)
                    SizedBox(
                      width: column,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            label?.format(f.at) ?? shortWeekdayName(f.at),
                            maxLines: 1,
                            style: scope.secondaryText,
                          ),
                          const SizedBox(height: 4),
                          weatherGlyph(
                            t,
                            f.condition,
                            m.name * 1.8,
                            night: f.day == false,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            deg(f.high),
                            maxLines: 1,
                            style: scope.bodyText.copyWith(
                              fontSize: m.name * 1.25,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (f.low != null)
                            Text(
                              deg(f.low),
                              maxLines: 1,
                              style: scope.secondaryText.copyWith(
                                fontSize: m.name * 1.05,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// [builder]'s lines one at a time, the next every [every] with a fade,
/// while there are more than one.
class _BannerTurns extends StatefulWidget {
  const _BannerTurns({required this.count, required this.builder});

  static const every = Duration(seconds: 20);
  final int count;
  final Widget Function(int index) builder;

  @override
  State<_BannerTurns> createState() => _BannerTurnsState();
}

class _BannerTurnsState extends State<_BannerTurns> {
  int _turn = 0;
  late final Timer _timer = Timer.periodic(_BannerTurns.every, (_) {
    if (mounted && widget.count > 1) setState(() => _turn++);
  });

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = _turn % widget.count;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      child: KeyedSubtree(key: ValueKey(i), child: widget.builder(i)),
    );
  }
}

/// Home Assistant's Calendar card (`calendar`) over the calendars in
/// `entities`: the next event on a small card, today's events and the ones
/// after on a medium one, and the week ahead day by day on a large one.
/// The events are read again every five minutes while it shows.
///
/// `layout: agenda` and `layout: now_next` are built for a tall, narrow
/// card instead: the date at the top, then one list of every calendar's
/// events by day, or each person's event now and next. The row marked

/// [events] less what a calendar's `exclude` pattern matches in the title,
/// such as a student's classes ("Math Lecture RM 00109"). An event on
/// several calendars leaves only the ones that hide it, and goes when none
/// is left.
List<CalendarEvent> withoutExcluded(
  List<CalendarEvent> events,
  Map<String, RegExp> exclude,
) {
  if (exclude.isEmpty) return events;
  return [
    for (final e in events)
      if (e.calendars.where((c) => !(exclude[c]?.hasMatch(e.summary) ?? false))
          case final kept when kept.isNotEmpty)
        kept.length == e.calendars.length
            ? e
            : CalendarEvent(
                summary: e.summary,
                start: e.start,
                end: e.end,
                allDay: e.allDay,
                calendars: kept.toList(),
                description: e.description,
                location: e.location,
                uid: e.uid,
                recurrenceId: e.recurrenceId,
                rrule: e.rrule,
              ),
  ];
}

/// `shared: true` is the family's calendar.
class HaCalendarCard extends StatefulWidget {
  const HaCalendarCard({super.key, required this.card, required this.scope});

  final DashboardCard card;
  final CardScope scope;

  @override
  State<HaCalendarCard> createState() => _HaCalendarCardState();
}

class _HaCalendarCardState extends State<HaCalendarCard> {
  List<CalendarEvent>? _events;
  Timer? _timer;

  /// When the events were last read, and whether the last try failed.
  DateTime? _updated;
  bool _stale = false;

  /// Since when every row shows in a list that scrolls, after "+N more"
  /// was tapped; a minute later the card folds back.
  DateTime? _expanded;

  /// Redraws on the minute, for the date, the time and what is on now.
  Timer? _minute;

  /// The trip by event location, read every ten minutes.
  final _drive = <String, Trip>{};
  Timer? _driveTimer;

  bool get _showDrive => widget.card.config['show_drive_time'] != false;
  int get _buffer => switch (widget.card.config['leave_buffer']) {
    final int n when n >= 0 => n,
    _ => 5,
  };

  /// Counts the requests, so an answer for calendars no longer picked is
  /// dropped.
  int _generation = 0;

  List<String> get _calendars => [
    for (final row in widget.card.entityRows) row['entity'] as String,
  ];

  @override
  void initState() {
    super.initState();
    _fetch();
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => _fetch());
    _nextMinute();
    _driveTimer = Timer.periodic(
      const Duration(minutes: 10),
      (_) => _loadDrive(fresh: true),
    );
    // Read again as Home Assistant connects, as after a dashboard opened
    // before the connection or a dropped one.
    widget.scope.manager.socket.connected.addListener(_onConnected);
    // The drive starts from home, which the dashboard follows only while
    // something holds it; its first state starts the drive times.
    widget.scope.manager.holdEntities(this, const {'zone.home'});
    _home = widget.scope.manager.entities.watch('zone.home')
      ..addListener(_loadDrive);
  }

  ValueListenable<EntityState?>? _home;

  void _nextMinute() {
    final now = DateTime.now();
    _minute = Timer(Duration(seconds: 60 - now.second), () {
      if (!mounted) return;
      setState(() {
        final open = _expanded;
        if (open != null &&
            DateTime.now().difference(open) >= const Duration(minutes: 1)) {
          _expanded = null;
        }
      });
      _nextMinute();
    });
  }

  void _onConnected() {
    if (widget.scope.manager.socket.connected.value) _fetch();
  }

  @override
  void didUpdateWidget(HaCalendarCard old) {
    super.didUpdateWidget(old);
    if (!listEquals([
      for (final r in old.card.entityRows) r['entity'],
    ], _calendars)) {
      setState(() {
        _events = null;
        _updated = null;
        _stale = false;
      });
      _fetch();
    } else {
      _loadDrive();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _minute?.cancel();
    _driveTimer?.cancel();
    widget.scope.manager.socket.connected.removeListener(_onConnected);
    _home?.removeListener(_loadDrive);
    widget.scope.manager.releaseEntities(this);
    super.dispose();
  }

  /// Each calendar's `exclude` pattern, for the events it hides.
  Map<String, RegExp> get _excludes => {
    for (final row in widget.card.entityRows)
      if (row['exclude'] case final String p when p.trim().isNotEmpty)
        row['entity'] as String: ?_pattern(p),
  };

  static RegExp? _pattern(String p) {
    try {
      return RegExp(p, caseSensitive: false);
    } on FormatException {
      return null;
    }
  }

  Future<void> _fetch() async {
    final generation = ++_generation;
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day);
    final events = await widget.scope.manager.calendarEvents(
      _calendars,
      from,
      addDays(from, 7),
    );
    // Null when Home Assistant could not be asked: the last events stay.
    if (!mounted || generation != _generation) return;
    setState(() {
      _stale = events == null;
      if (events != null) {
        _events = withoutExcluded(events, _excludes);
        _updated = DateTime.now();
      }
    });
    _loadDrive();
  }

  /// The drive time to each address of an event near enough to show one.
  Future<void> _loadDrive({bool fresh = false}) async {
    final layout = widget.card.config['layout'];
    if (!_showDrive || (layout != 'agenda' && layout != 'now_next')) return;
    final now = DateTime.now();
    final places = {
      for (final e in _events ?? const <CalendarEvent>[])
        if (showsTravel(e, now) && isDrivable(e.location)) e.location.trim(),
    };
    for (final place in places) {
      final m = await widget.scope.manager.driveTimes.trip(place, fresh: fresh);
      if (!mounted) return;
      setState(() => m == null ? _drive.remove(place) : _drive[place] = m);
    }
  }

  /// Under a title: the address, or the location text when it is no
  /// address, and for an address the drive and when to leave. Nothing for an
  /// event at home.
  List<Widget> _travel(CalendarEvent e, {TextStyle? style}) {
    final now = DateTime.now();
    if (!showsTravel(e, now)) return const [];
    final scope = widget.scope, t = scope.theme;
    final base = style ?? scope.secondaryText;
    final place = e.location.trim();
    final muted = base.copyWith(color: t.muted);
    final size = (base.fontSize ?? 14) * 1.1;
    // An icon, then one line of text, both in the line's color.
    Widget line(String icon, IconData fallback, String text, TextStyle style) =>
        Row(
          children: [
            MdiIcon(
              name: icon,
              size: size,
              color: style.color ?? t.text,
              fallback: fallback,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        );
    if (!isDrivable(place)) {
      return [
        isOnlineMeeting(place)
            ? line('mdi:video-outline', Icons.videocam_outlined, place, muted)
            : line(
                'mdi:map-marker-outline',
                Icons.place_outlined,
                place,
                muted,
              ),
      ];
    }
    final trip = _showDrive ? _drive[place] : null;
    // Nobody needs their own address.
    if (trip == atHome) return const [];
    final walk = walkMinutes(
      place,
      '${widget.card.config['walk_streets'] ?? ''}',
      trip?.km,
    );
    final minutes = walk ?? trip?.minutes;
    final leave = minutes == null ? null : leaveBy(e.start, minutes, _buffer);
    final color = leave == null
        ? base.color
        : switch (urgency(now, leave)) {
            LeaveUrgency.now => const Color(0xFFE53935),
            LeaveUrgency.soon => const Color(0xFFFFB300),
            LeaveUrgency.calm => base.color,
          };
    return [
      line(
        'mdi:map-marker-outline',
        Icons.place_outlined,
        looksLikeAddress(place)
            ? shortAddress(place)
            : place.split('\n').first.trim(),
        muted,
      ),
      if (leave != null)
        line(
          walk == null ? 'mdi:car' : 'mdi:walk',
          walk == null ? Icons.directions_car : Icons.directions_walk,
          l10n(context).calendarLeaveBy('${minutes!.ceil()}', _clock(leave)),
          base.copyWith(
            color: color,
            fontWeight: color == base.color ? null : FontWeight.w700,
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    final l = l10n(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final events = [
      for (final e in _events ?? const <CalendarEvent>[])
        if (e.end.isAfter(now)) e,
    ];
    // Each calendar's color, as picked in its row, else the theme's.
    final colors = {
      for (final row in widget.card.entityRows)
        row['entity'] as String: t.namedColor(row['color']) ?? t.primary,
    };
    final time = DateFormat.jm();
    String dayName(DateTime d) {
      final days = daysBetween(today, d);
      return days <= 0
          ? l.calendarToday
          : days == 1
          ? l.calendarTomorrow
          : DateFormat.MMMEd().format(d);
    }

    Widget event(CalendarEvent e, {bool withDay = false}) => Padding(
      padding: EdgeInsets.symmetric(vertical: m.gap * .5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 4,
            height: m.name * 2.4,
            decoration: BoxDecoration(
              color: colors[e.calendars.first] ?? t.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          SizedBox(width: m.gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: scope.bodyText,
                ),
                Text(
                  [
                    if (withDay) dayName(e.start.isBefore(now) ? now : e.start),
                    e.allDay
                        ? l.calendarAllDay
                        : '${time.format(e.start)} – ${time.format(e.end)}',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: scope.secondaryText,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    Widget heading(String text) => Padding(
      padding: EdgeInsets.only(top: m.gap, bottom: 2),
      child: Text(text, style: scope.captionText.copyWith(color: t.muted)),
    );
    // Nothing said until the events are read, so a card still waiting for
    // Home Assistant never claims an empty week.
    final empty = _events == null
        ? const SizedBox.shrink()
        : Text(l.calendarNothingPlanned, style: scope.secondaryText);

    switch (widget.card.config['layout']) {
      case 'agenda':
        return CardShell(scope: scope, child: _agenda(context, events, now));
      case 'now_next':
        return CardShell(scope: scope, child: _nowNext(context, events, now));
    }

    return CardShell(
      scope: scope,
      child: LayoutBuilder(
        builder: (context, box) {
          final room = cardRoom(box.maxHeight, m);
          if (room == CardRoom.small) {
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: m.inset),
              child: Align(
                alignment: Alignment.centerLeft,
                child: events.isEmpty
                    ? empty
                    : event(events.first, withDay: true),
              ),
            );
          }
          final title = widget.card.config['title'] ?? widget.card.name;
          bool isToday(CalendarEvent e) => e.start.isBefore(addDays(today, 1));
          final children = <Widget>[
            if (title is String && title.isNotEmpty)
              Text(title, style: scope.titleText),
            if (events.isEmpty)
              Padding(
                padding: EdgeInsets.only(top: m.gap),
                child: empty,
              )
            else if (room == CardRoom.medium) ...[
              heading(l.calendarToday),
              if (!events.any(isToday))
                Text(l.calendarNothingElseToday, style: scope.secondaryText),
              for (final e in events.where(isToday)) event(e),
              if (events.any((e) => !isToday(e))) ...[
                heading(l.calendarUpNext),
                for (final e in events.where((e) => !isToday(e)))
                  event(e, withDay: true),
              ],
            ] else
              // The week ahead, a heading for each day with events.
              for (var d = 0; d < 7; d++)
                if (events.where((e) => _onDay(e, addDays(today, d))).toList()
                    case final day when day.isNotEmpty) ...[
                  heading(dayName(addDays(today, d))),
                  for (final e in day) event(e),
                ],
          ];
          return ListView(padding: EdgeInsets.all(m.inset), children: children);
        },
      ),
    );
  }

  static bool _onDay(CalendarEvent e, DateTime day) =>
      e.start.isBefore(addDays(day, 1)) && e.end.isAfter(day);

  /// The family's calendar: the row marked `shared: true`.
  String? get _shared =>
      widget.card.entityRows
              .where((r) => r['shared'] == true)
              .firstOrNull?['entity']
          as String?;

  Color _color(String calendar) {
    final t = widget.scope.theme;
    for (final row in widget.card.entityRows) {
      if (row['entity'] == calendar) {
        return t.namedColor(row['color']) ?? t.primary;
      }
    }
    return t.primary;
  }

  /// A calendar's name: its row's own, else Home Assistant's.
  String _name(String calendar) {
    for (final row in widget.card.entityRows) {
      if (row['entity'] == calendar && row['name'] is String) {
        return row['name'] as String;
      }
    }
    return widget.scope.manager.entities[calendar]?.friendlyName ??
        calendar.split('.').last;
  }

  /// The first letter of a calendar's name, for its disc.
  String _initial(String calendar) {
    final name = _name(calendar).trim();
    return name.isEmpty ? '?' : name.characters.first.toUpperCase();
  }

  /// A day's events, all-day ones first, then by start.
  static List<CalendarEvent> _day(List<CalendarEvent> events, DateTime day) =>
      events.where((e) => _onDay(e, day)).toList()..sort(
        (a, b) => a.allDay != b.allDay
            ? (a.allDay ? -1 : 1)
            : a.start.compareTo(b.start),
      );

  /// The day of the month large, the weekday and month beside it, and with
  /// [clock] the time at the end.
  Widget _date(DateTime now, {bool clock = false}) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    return Row(
      children: [
        Text(
          '${now.day}',
          style: TextStyle(
            fontSize: m.title * 3.2,
            height: 1,
            fontWeight: FontWeight.w600,
            color: t.primary,
          ),
        ),
        SizedBox(width: m.gap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                DateFormat.EEEE().format(now),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: scope.titleText.copyWith(fontSize: m.title * 1.3),
              ),
              Text(
                DateFormat.MMMM().format(now),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: scope.secondaryText.copyWith(
                  fontSize: scope.bodyText.fontSize,
                ),
              ),
            ],
          ),
        ),
        // The arc as wide as the clock over it.
        if (clock)
          IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _clock(now),
                  style: scope.valueText.copyWith(
                    fontSize: m.title * 2.8,
                    height: 1,
                  ),
                ),
                ?sunArc(scope, now, _clock),
              ],
            ),
          ),
      ],
    );
  }

  /// A disc with each calendar's initial in its color, as tall as a title
  /// so it reads across a room; several overlap a little, at most three,
  /// the last counting the rest.
  List<Widget> _discs(List<String> calendars) {
    final t = widget.scope.theme, m = widget.scope.metrics;
    final all = [for (final c in calendars) (_initial(c), _color(c))];
    final who = all.length <= 3
        ? all
        : [...all.take(2), ('+${all.length - 2}', t.muted)];
    final size = m.name * 1.6;
    return [
      for (var i = 0; i < who.length; i++)
        Align(
          widthFactor: i == who.length - 1 ? 1 : .75,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: who[i].$2,
              shape: BoxShape.circle,
              border: Border.all(color: t.card, width: 2),
            ),
            // A long count shrinks to fit rather than being cut.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: InkCentered(
                who[i].$1,
                style: TextStyle(
                  fontSize: m.name * .85,
                  fontWeight: FontWeight.w700,
                  color: _onColor(who[i].$2),
                ),
              ),
            ),
          ),
        ),
    ];
  }

  static Color _onColor(Color c) =>
      ThemeData.estimateBrightnessForColor(c) == Brightness.dark
      ? Colors.white
      : Colors.black87;

  /// The time beside an event: the most read words, so full strength.
  TextStyle get _timeText => widget.scope.secondaryText.copyWith(
    color: widget.scope.theme.text,
    fontWeight: FontWeight.w600,
  );

  /// One event: [label] (its time), the title on up to two lines and a disc
  /// for each calendar it is on. The family's events are shaded in its
  /// color, the shade out past the row so the times and titles line up.
  Widget _line(CalendarEvent e, String label) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    final family = _shared != null && e.calendars.contains(_shared)
        ? _color(_shared!)
        : null;
    final dots = _discs(e.calendars);
    final row = Padding(
      padding: EdgeInsets.symmetric(vertical: m.gap * .4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: m.state * 5.2,
            child: Padding(
              // On the title's first line.
              padding: EdgeInsets.only(top: (m.name - m.state) * .6),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _timeText,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: scope.bodyText,
                ),
                ..._travel(e),
              ],
            ),
          ),
          if (dots.isNotEmpty) SizedBox(width: m.gap * .5),
          ...dots,
        ],
      ),
    );
    if (family == null) return row;
    final bleed = math.min(m.gap * .75, m.inset);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -bleed,
          right: -bleed,
          top: 1,
          bottom: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: family.withValues(alpha: t.dark ? .16 : .10),
              borderRadius: BorderRadius.circular(m.radius * .5),
            ),
          ),
        ),
        row,
      ],
    );
  }

  /// The time of day in the dashboard's 12- or 24-hour clock.
  String _clock(DateTime t) =>
      (MediaQuery.alwaysUse24HourFormatOf(context)
              ? DateFormat.Hm()
              : DateFormat.jm())
          .format(t);

  /// An event's time on [day]: its start, or its end when it began on an
  /// earlier day.
  String _time(CalendarEvent e, DateTime day) => e.allDay
      ? l10n(context).calendarAllDay
      : e.start.isBefore(day)
      ? '– ${_clock(e.end)}'
      : _clock(e.start);

  Widget _heading(String text) {
    final scope = widget.scope;
    return Padding(
      padding: EdgeInsets.only(top: scope.metrics.gap, bottom: 2),
      child: Text(
        text,
        style: scope.captionText.copyWith(color: scope.theme.muted),
      ),
    );
  }

  String _dayName(DateTime day, DateTime today) {
    final l = l10n(context);
    final days = daysBetween(today, day);
    return days <= 0
        ? l.calendarToday
        : days == 1
        ? l.calendarTomorrow
        : DateFormat.MMMEd().format(day);
  }

  /// The date at the top of both layouts, and under it when the last
  /// refresh failed, when the events were read.
  List<Widget> _top(DateTime now, {bool clock = false}) => [
    // `show_header: false` leaves the date and clock to a top strip.
    if (widget.card.config['show_header'] != false) _date(now, clock: clock),
    ?_banner(),
    if (_stale && _updated != null)
      Text(
        l10n(context).calendarUpdatedAt(_clock(_updated!)),
        style: widget.scope.secondaryText,
      ),
  ];

  /// The card's own line over today's events (`banner`, a template, such
  /// as a countdown), with `banner_icon` and `banner_icon_color` before
  /// it, or `banner_image`, a picture as tall as the line that fades into
  /// the card under the words.
  Widget? _banner() {
    final config = widget.card.config;
    if (config['banner'] case final String text when text.trim().isNotEmpty) {
      final scope = widget.scope, m = scope.metrics, t = scope.theme;
      return TemplatedBuilder(
        manager: scope.manager,
        fields: {
          'banner': text,
          // A template too, so one card can follow the occasions and
          // pick a picture of the day; empty words hide the line.
          for (final k in const [
            'banner_icon',
            'banner_icon_color',
            'banner_image',
          ])
            if (config[k] case final String v when v.isNotEmpty) k: v,
        },
        variables: {'config': config},
        builder: (context, v, _) {
          // One occasion a line; several take turns.
          final lines = [
            for (final l in (v['banner'] ?? '').split('\n'))
              if (l.trim().isNotEmpty) l.trim(),
          ];
          if (lines.isEmpty) return const SizedBox.shrink();
          // A line's own picture, or the one picture for all of them.
          final images = (v['banner_image'] ?? '').split('\n');
          Widget one(int i) {
            final words = lines[i];
            final style = scope.bodyText.copyWith(
              fontSize: m.name * 1.5,
              fontWeight: FontWeight.w600,
            );
            final size = style.fontSize!;
            final image = switch ((images.length == 1
                    ? images.first
                    : i < images.length
                    ? images[i]
                    : '')
                .trim()) {
              '' => null,
              final u => u,
            };
            // The number as large as a top strip's temperature.
            final number = topStripHeight(MediaQuery.sizeOf(context)) * .62;
            final height = math.max(size * 2.8, number * 1.25);
            final icon = (v['banner_icon'] ?? '').trim();
            final flush = config['show_header'] == false;
            final row = Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                if (image != null)
                  SizedBox(width: height * .95)
                else if (icon.isNotEmpty) ...[
                  MdiIcon(
                    name: icon,
                    size: size * 1.2,
                    color: cardColor(t, v['banner_icon_color']) ?? t.text,
                    fallback: Icons.event,
                  ),
                  SizedBox(width: m.gap),
                ],
                // A leading number ("17 days until Christmas") reads from
                // across the room much larger than the words after it.
                if (RegExp(r'^(\d+)\s+(.*)$').firstMatch(words)
                    case final n?) ...[
                  Text(
                    n[1]!,
                    style: style.copyWith(
                      fontSize: number,
                      height: 1,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  SizedBox(width: size * .35),
                  Expanded(
                    child: Text(
                      n[2]!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(height: 1),
                    ),
                  ),
                ] else
                  Expanded(
                    child: Text(
                      words,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(height: 1),
                    ),
                  ),
              ],
            );
            return Padding(
              padding: EdgeInsets.only(top: m.gap),
              child: image == null
                  ? row
                  : SizedBox(
                      height: height,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // First in the card, it reaches into the card's
                          // corner, whose rounding the card's clip gives it.
                          Positioned(
                            left: flush ? -m.inset : 0,
                            top: flush ? -(m.inset + m.gap) : 0,
                            bottom: 0,
                            // Square, so a square picture shows whole.
                            width: height + (flush ? m.inset : 0),
                            child: ShaderMask(
                              blendMode: BlendMode.dstIn,
                              shaderCallback: (r) => const LinearGradient(
                                colors: [
                                  Colors.white,
                                  Colors.white,
                                  Colors.transparent,
                                ],
                                stops: [0, .5, 1],
                              ).createShader(r),
                              child: CardPicture(
                                url: image,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: row,
                            ),
                          ),
                        ],
                      ),
                    ),
            );
          }

          return _BannerTurns(count: lines.length, builder: one);
        },
      );
    }
    return null;
  }

  /// Rows that fit whole, with the count of the rest under them; the first
  /// [lead] (the date) are not counted.
  Widget _rows(List<Widget> children, Set<int> headings, int lead) =>
      _expanded != null
      ? ListView(padding: EdgeInsets.zero, children: children)
      : WholeRows(
          headings: headings,
          lead: lead,
          onMore: () => setState(() => _expanded = DateTime.now()),
          more: (n) => l10n(context).nativeDashboardsMoreRows('$n'),
          moreStyle: widget.scope.secondaryText,
          children: children,
        );

  /// The days from [from] on with events: a heading for each, then its
  /// events, into [rows]; the headings' places into [headings].
  void _days(
    List<CalendarEvent> events,
    DateTime today,
    int from,
    List<Widget> rows,
    Set<int> headings,
  ) {
    for (var d = from; d < 7; d++) {
      final day = addDays(today, d);
      final list = _day(events, day);
      if (list.isEmpty) continue;
      headings.add(rows.length);
      rows.add(_heading(_dayName(day, today)));
      for (final e in list) {
        rows.add(_line(e, _time(e, day)));
      }
    }
  }

  /// Layout A: the date, then every calendar's events in one list by day.
  Widget _agenda(
    BuildContext context,
    List<CalendarEvent> events,
    DateTime now,
  ) {
    final scope = widget.scope, m = scope.metrics;
    final today = DateTime(now.year, now.month, now.day);
    final rows = <Widget>[
      ..._top(now),
      if (events.isEmpty && _events != null)
        Padding(
          padding: EdgeInsets.only(top: m.gap),
          child: Text(
            l10n(context).calendarNothingPlanned,
            style: scope.secondaryText,
          ),
        ),
    ];
    final lead = rows.length;
    final headings = <int>{};
    _days(events, today, 0, rows, headings);
    return Padding(
      padding: EdgeInsets.all(m.inset),
      child: _rows(rows, headings, lead),
    );
  }

  /// Layout B: the date and time, a tile for the family and for each person
  /// with what is on now and next today, then the days after.
  Widget _nowNext(
    BuildContext context,
    List<CalendarEvent> events,
    DateTime now,
  ) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    final l = l10n(context);
    final today = DateTime(now.year, now.month, now.day);
    final todays = _day(events, today);
    final shared = _shared;
    // Nobody is called free before the events are read.
    final read = _events != null;

    // Null for someone with nothing left today: a free day is not shown.
    Widget? tile(String calendar) {
      final color = _color(calendar);
      final fill = Color.alphaBlend(
        color.withValues(alpha: t.dark ? .22 : .14),
        t.card,
      );
      // The person's color on the accent only; words in the theme's text
      // color where it reads on the tint, else white or black.
      final ink = _contrast(t.text, fill) >= 4.5 ? t.text : _onColor(fill);
      final strong = scope.bodyText.copyWith(color: ink);
      final small = _timeText.copyWith(color: ink);

      // An event on two lines: [label], then the title, with the discs of
      // the other calendars it is on.
      Widget slot(String label, CalendarEvent e, {bool live = false}) =>
          Padding(
            padding: EdgeInsets.only(top: m.gap * .4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: small),
                      Text(
                        e.summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: strong,
                      ),
                      ..._travel(e, style: small),
                      // How far through it is, for the one happening now.
                      if (live && e.end.isAfter(e.start))
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value:
                                  (now.difference(e.start).inSeconds /
                                          e.end.difference(e.start).inSeconds)
                                      .clamp(0, 1)
                                      .toDouble(),
                              minHeight: 3,
                              color: ink,
                              backgroundColor: ink.withValues(alpha: .2),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                ..._discs([
                  for (final c in e.calendars)
                    if (c != calendar) c,
                ]),
              ],
            ),
          );

      final mine = [
        for (final e in todays)
          if (e.calendars.contains(calendar)) e,
      ];
      final allDay = mine.where((e) => e.allDay).toList();
      final current = mine
          .where((e) => !e.allDay && !e.start.isAfter(now))
          .firstOrNull;
      final next = mine
          .where((e) => !e.allDay && e.start.isAfter(now))
          .firstOrNull;
      if (read && allDay.isEmpty && current == null && next == null) {
        return null;
      }
      // Nothing more today: the next event after it, with its day.
      final later = next != null || current != null
          ? null
          : [
              for (var d = 1; d < 7; d++)
                ..._day(events, addDays(today, d)).where(
                  (e) =>
                      e.calendars.contains(calendar) &&
                      !e.start.isBefore(addDays(today, d)),
                ),
            ].firstOrNull;
      final more =
          mine.length -
          allDay.length -
          (current == null ? 0 : 1) -
          (next == null ? 0 : 1);
      return Container(
        margin: EdgeInsets.only(top: m.gap * .75),
        padding: EdgeInsets.all(m.gap * .75),
        decoration: BoxDecoration(
          color: fill,
          border: Border(left: BorderSide(color: color, width: 5)),
          borderRadius: BorderRadius.circular(m.radius * .5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _name(calendar),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: scope.captionText.copyWith(
                color: ink,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (read) ...[
              for (final e in allDay) slot(l.calendarAllDay, e),
              if (current != null)
                slot(
                  l.calendarNowUntil(_clock(current.end)),
                  current,
                  live: true,
                ),
              if (next != null) slot(_clock(next.start), next),
              if (later != null)
                slot(
                  '${_dayName(later.start, today)} · '
                  '${_time(later, DateTime(later.start.year, later.start.month, later.start.day))}',
                  later,
                ),
              if (more > 0)
                Padding(
                  padding: EdgeInsets.only(top: m.gap * .4),
                  child: Text(l.calendarMoreToday('$more'), style: small),
                ),
            ],
          ],
        ),
      );
    }

    final top = _top(now, clock: true);
    final rows = <Widget>[
      ...top,
      if (shared != null) ?tile(shared),
      for (final row in widget.card.entityRows)
        if (row['entity'] case final String calendar when calendar != shared)
          ?tile(calendar),
    ];
    final headings = <int>{};
    _days(events, today, 1, rows, headings);
    return Padding(
      padding: EdgeInsets.all(m.inset),
      child: _rows(rows, headings, top.length),
    );
  }

  /// WCAG's contrast ratio of two colors.
  static double _contrast(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return (math.max(x, y) + .05) / (math.min(x, y) + .05);
  }
}

/// Its children one under another, as many as fit whole, then "+N more"
/// for the rest, so nothing is cut by the card's edge. A heading (by its
/// place in [headings]) is not left last without a row under it, and is not
/// counted in N.
class WholeRows extends MultiChildRenderObjectWidget {
  const WholeRows({
    super.key,
    required super.children,
    required this.more,
    required this.moreStyle,
    this.headings = const {},
    this.lead = 0,
    this.onMore,
  });

  /// Called when "+N more" is tapped.
  final VoidCallback? onMore;

  final Set<int> headings;

  /// The first children, such as a date, kept when they fit and not
  /// counted.
  final int lead;
  final String Function(int hidden) more;
  final TextStyle moreStyle;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderWholeRows(
    headings,
    lead,
    onMore,
    more,
    moreStyle,
    Directionality.of(context),
    MediaQuery.textScalerOf(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderWholeRows renderObject) =>
      renderObject
        ..headings = headings
        ..lead = lead
        ..onMore = onMore
        ..more = more
        ..moreStyle = moreStyle
        ..direction = Directionality.of(context)
        ..scaler = MediaQuery.textScalerOf(context)
        ..markNeedsLayout();
}

class _WholeRowsData extends ContainerBoxParentData<RenderBox> {}

class RenderWholeRows extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _WholeRowsData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _WholeRowsData> {
  RenderWholeRows(
    this.headings,
    this.lead,
    this.onMore,
    this.more,
    this.moreStyle,
    this.direction,
    this.scaler,
  );

  Set<int> headings;
  int lead;
  VoidCallback? onMore;
  String Function(int) more;
  TextStyle moreStyle;
  ui.TextDirection direction;
  TextScaler scaler;
  final _label = TextPainter();
  int _shown = 0;
  bool _cut = false;
  double _labelTop = 0;
  late final _tap = TapGestureRecognizer()..onTap = () => onMore?.call();

  @override
  bool hitTestSelf(Offset position) =>
      _cut && onMore != null && position.dy >= _labelTop;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent && _cut && onMore != null) {
      _tap.addPointer(event);
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _WholeRowsData) {
      child.parentData = _WholeRowsData();
    }
  }

  void _text(int hidden) => _label
    ..text = TextSpan(text: more(hidden), style: moreStyle)
    ..textDirection = direction
    ..textScaler = scaler
    ..layout(maxWidth: constraints.maxWidth);

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final children = getChildrenAsList();
    for (final c in children) {
      c.layout(
        BoxConstraints(minWidth: width, maxWidth: width),
        parentUsesSize: true,
      );
    }
    final total = children.fold(0.0, (a, c) => a + c.size.height);
    _shown = children.length;
    _cut = total > constraints.maxHeight;
    if (_cut) {
      _text(children.length);
      final room = constraints.maxHeight - _label.height;
      var y = 0.0;
      _shown = 0;
      while (_shown < children.length &&
          y + children[_shown].size.height <= room) {
        y += children[_shown].size.height;
        _shown++;
      }
      while (_shown > lead && headings.contains(_shown - 1)) {
        _shown--;
      }
      var hidden = 0;
      for (var i = math.max(_shown, lead); i < children.length; i++) {
        if (!headings.contains(i)) hidden++;
      }
      _text(hidden);
    }
    var y = 0.0;
    for (var i = 0; i < children.length; i++) {
      final data = children[i].parentData! as _WholeRowsData;
      // The rows that do not fit are put out of reach of taps.
      data.offset = i < _shown ? Offset(0, y) : const Offset(0, 1e6);
      if (i < _shown) y += children[i].size.height;
    }
    _labelTop = y;
    size = constraints.constrain(
      Size(width, _cut ? constraints.maxHeight : total),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    var child = firstChild;
    var y = 0.0;
    for (var i = 0; i < _shown && child != null; i++) {
      final data = child.parentData! as _WholeRowsData;
      context.paintChild(child, offset + data.offset);
      y = data.offset.dy + child.size.height;
      child = data.nextSibling;
    }
    if (_cut) _label.paint(context.canvas, offset + Offset(0, y));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void dispose() {
    _tap.dispose();
    _label.dispose();
    super.dispose();
  }
}

/// Where each text's ink sits from the middle of its line box, in font
/// sizes, by text and font: read once by drawing it large off screen.
final _inkOffsets = <String, Offset>{};
final _inkPending = <String, Future<Offset>>{};

const _evenLines = TextHeightBehavior(
  applyHeightToFirstAscent: false,
  applyHeightToLastDescent: false,
  leadingDistribution: TextLeadingDistribution.even,
);

String _inkKey(String text, TextStyle s) =>
    '$text|${s.fontFamily}|${s.fontWeight}|${s.fontStyle}';

/// How far [text]'s ink sits from the middle of its line box, in font
/// sizes, drawn in [style].
@visibleForTesting
Future<Offset> measureInk(String text, TextStyle style) =>
    _inkPending[_inkKey(text, style)] ??= () async {
      const size = 100.0;
      final p = TextPainter(
        text: TextSpan(
          text: text,
          style: style.copyWith(
            fontSize: size,
            height: 1,
            color: const Color(0xFF000000),
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        textHeightBehavior: _evenLines,
      )..layout();
      // Room around the box, for ink that spills out of it.
      const pad = 20;
      final w = p.width.ceil() + pad * 2, h = p.height.ceil() + pad * 2;
      final recorder = ui.PictureRecorder();
      p.paint(Canvas(recorder), const Offset(pad + 0.0, pad + 0.0));
      final picture = recorder.endRecording();
      final image = await picture.toImage(w, h);
      final bytes = (await image.toByteData())!;
      picture.dispose();
      image.dispose();
      var left = w, top = h, right = -1, bottom = -1;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (bytes.getUint8((y * w + x) * 4 + 3) > 96) {
            if (x < left) left = x;
            if (x > right) right = x;
            if (y < top) top = y;
            if (y > bottom) bottom = y;
          }
        }
      }
      final box = Offset(pad + p.width / 2, pad + p.height / 2);
      p.dispose();
      // Nothing drawn, such as a zero-width space: centered on its box.
      final ink = right < 0
          ? box
          : Offset((left + right + 1) / 2, (top + bottom + 1) / 2);
      return _inkOffsets[_inkKey(text, style)] = (ink - box) / size;
    }();

/// A short text, such as an initial, centered on its ink rather than on its
/// line box, so a capital sits in the middle of a disc in any font and size.
/// It is centered on its box until its ink has been read.
class InkCentered extends StatefulWidget {
  const InkCentered(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<InkCentered> createState() => _InkCenteredState();
}

class _InkCenteredState extends State<InkCentered> {
  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(
      context,
    ).style.merge(widget.style).copyWith(height: 1);
    final key = _inkKey(widget.text, style);
    final ink = _inkOffsets[key];
    if (ink == null) {
      measureInk(widget.text, style).then((_) {
        if (mounted) setState(() {});
      });
    }
    final size = MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14);
    return Transform.translate(
      offset: -(ink ?? Offset.zero) * size,
      child: Text(
        widget.text,
        style: style,
        textHeightBehavior: _evenLines,
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}

/// Home Assistant's To-do list card (`todo-list`), such as a shopping
/// list: its items to tick off, the ticked ones after them unless
/// `hide_completed`, and a field to add one when the card has room.
class TodoListCard extends StatefulWidget {
  const TodoListCard({super.key, required this.card, required this.scope});

  final DashboardCard card;
  final CardScope scope;

  @override
  State<TodoListCard> createState() => _TodoListCardState();
}

class _TodoListCardState extends State<TodoListCard> {
  ValueListenable<List<Map>?>? _items;
  String? _watched;
  final _adding = TextEditingController();

  /// The last add Home Assistant did not take: its words stay in the field.
  bool _addFailed = false;

  /// An add on its way to Home Assistant: not sent again meanwhile.
  bool _addPending = false;

  /// Items ticked or unticked here, until Home Assistant sends them back.
  final _ticked = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(TodoListCard old) {
    super.didUpdateWidget(old);
    if (widget.card.entity != _watched) _watch();
  }

  @override
  void dispose() {
    if (_watched != null) widget.scope.manager.releaseTodo(_watched!);
    _items?.removeListener(_settle);
    _adding.dispose();
    super.dispose();
  }

  void _watch() {
    if (_watched != null) widget.scope.manager.releaseTodo(_watched!);
    _items?.removeListener(_settle);
    _watched = widget.card.entity;
    _items = _watched == null
        ? null
        : widget.scope.manager.watchTodo(_watched!);
    _items?.addListener(_settle);
  }

  void _settle() => _ticked.clear();

  Future<bool> _run(String service, Map<String, Object?> data) =>
      widget.scope.manager.runAction({
        'action': 'perform-action',
        'perform_action': 'todo.$service',
        'target': {'entity_id': _watched},
        'data': data,
      });

  void _tick(Map item, bool done) {
    final key = '${item['uid'] ?? item['summary']}';
    setState(() => _ticked[key] = done);
    unawaited(
      _run('update_item', {
        'item': key,
        'status': done ? 'completed' : 'needs_action',
      }).then((ok) {
        // Not taken: show it as it was, unless tapped again since.
        if (!ok && mounted && _ticked[key] == done) {
          setState(() => _ticked.remove(key));
        }
      }),
    );
  }

  void _add() {
    final text = _adding.text.trim();
    if (text.isEmpty || _watched == null || _addPending) return;
    setState(() {
      _addFailed = false;
      _addPending = true;
    });
    unawaited(
      _run('add_item', {'item': text}).then((ok) {
        if (!mounted) return;
        // Cleared once taken, unless something else was typed since.
        if (ok && _adding.text.trim() == text) _adding.clear();
        setState(() {
          _addFailed = !ok;
          _addPending = false;
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope, t = scope.theme, m = scope.metrics;
    final l = l10n(context);
    final entity = _watched;
    return ListenableBuilder(
      listenable: Listenable.merge([
        ?_items,
        if (entity != null) scope.manager.entities.watch(entity),
      ]),
      builder: (context, _) {
        bool done(Map item) =>
            _ticked['${item['uid'] ?? item['summary']}'] ??
            item['status'] == 'completed';
        var all = _items?.value ?? const <Map>[];
        // Lists keep the order items were added in, so reversed is newest first.
        if (widget.card.config['display_order'] == 'newest_first') {
          all = all.reversed.toList();
        }
        final items = [
          ...all.where((i) => !done(i)),
          if (widget.card.config['hide_completed'] != true) ...all.where(done),
        ];
        final title =
            widget.card.name ??
            (entity == null ? null : scope.manager.entities[entity])
                ?.friendlyName ??
            '';

        // `dense: true` sizes a row to its words and circle rather than
        // to an entity row, for a long list such as shopping.
        final line = widget.card.config['dense'] == true
            ? m.name * 2.1
            : entityLineHeight(m);

        Widget row(Map item) {
          final on = done(item);
          return InkWell(
            onTap: scope.tapped(() => _tick(item, !on)),
            child: SizedBox(
              height: line,
              child: Row(
                children: [
                  Icon(
                    on ? Icons.check_circle : Icons.radio_button_unchecked,
                    size: m.name * 1.5,
                    color: on ? t.muted : t.primary,
                  ),
                  SizedBox(width: m.gap),
                  Expanded(
                    child: Text(
                      '${item['summary'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: on
                          ? scope.bodyText.copyWith(
                              color: t.muted,
                              decoration: TextDecoration.lineThrough,
                            )
                          : scope.bodyText,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return CardShell(
          scope: scope,
          child: LayoutBuilder(
            builder: (context, box) {
              final room = cardRoom(box.maxHeight, m);
              // Home Assistant's `hide_create` leaves the Add item field out.
              final add =
                  widget.card.config['hide_create'] != true &&
                  (room == CardRoom.large ||
                      (room == CardRoom.medium &&
                          box.maxHeight >= 3 * m.rowHeight));
              return Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: m.inset,
                  vertical: room == CardRoom.small ? 0 : m.inset * .6,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (room != CardRoom.small && title.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(bottom: m.gap * .5),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: scope.titleText,
                        ),
                      ),
                    Expanded(
                      child: items.isEmpty
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                // Not empty until Home Assistant says so.
                                _items?.value == null
                                    ? l.commonLoading
                                    : l.libraryEmpty,
                                style: scope.secondaryText,
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, list) {
                                // Whole rows only, the count of the rest
                                // under them; the list still scrolls.
                                var fit = (list.maxHeight / line).floor();
                                // The count only where a row stays beside it.
                                final withCue =
                                    ((list.maxHeight - m.state * 1.6) / line)
                                        .floor();
                                final cut = items.length > fit && withCue >= 1;
                                if (cut) fit = withCue;
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      height: math.min(
                                        fit * line,
                                        list.maxHeight,
                                      ),
                                      child: ListView(
                                        padding: EdgeInsets.zero,
                                        children: [
                                          for (final i in items) row(i),
                                        ],
                                      ),
                                    ),
                                    if (cut)
                                      Text(
                                        l.nativeDashboardsMoreRows(
                                          '${items.length - fit}',
                                        ),
                                        maxLines: 1,
                                        style: scope.secondaryText,
                                      ),
                                  ],
                                );
                              },
                            ),
                    ),
                    if (add && !scope.preview) SizedBox(height: m.gap * .75),
                    if (add && !scope.preview)
                      Material(
                        type: MaterialType.transparency,
                        child: TextField(
                          controller: _adding,
                          onSubmitted: (_) => _add(),
                          style: scope.bodyText,
                          cursorColor: t.primary,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: l.nativeDashboardsAddItem,
                            errorText: _addFailed
                                ? l.nativeDashboardsAddFailed
                                : null,
                            hintStyle: scope.secondaryText,
                            filled: true,
                            fillColor: t.box,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                (m.radius * .6).clamp(4, 14),
                              ),
                              borderSide: BorderSide.none,
                            ),
                            suffixIcon: IconButton(
                              tooltip: l.commonAdd,
                              icon: Icon(Icons.add, color: t.primary),
                              onPressed: scope.tapped(_add),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// A shallow arc from sunrise on the left to sunset on the right, with the
/// sun as a dot at [at] (0 to 1) along it, or none at night.
class SunArcPainter extends CustomPainter {
  const SunArcPainter(this.at, {required this.track, required this.sun});
  final double? at;
  final Color track, sun;

  Offset _point(Size size, double f) => Offset(
    size.width * f,
    size.height - 2 - (size.height - 6) * math.sin(math.pi * f),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..moveTo(0, size.height - 2);
    for (var i = 1; i <= 40; i++) {
      final p = _point(size, i / 40);
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = track,
    );
    if (at case final f?) {
      final p = _point(size, f);
      canvas.drawCircle(
        p,
        6,
        Paint()
          ..color = sun.withValues(alpha: .35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.drawCircle(p, 3.5, Paint()..color = sun);
    }
  }

  @override
  bool shouldRepaint(SunArcPainter old) =>
      old.at != at || old.track != track || old.sun != sun;
}

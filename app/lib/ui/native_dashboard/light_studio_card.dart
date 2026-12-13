import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../compass/compass_touch_claims.dart';
import '../../managers/native_dashboards/dashboard_model.dart';
import '../../managers/native_dashboards/entity_store.dart';
import '../../managers/native_dashboards/light_studio.dart';
import '../../managers/native_dashboards/native_dashboard_manager.dart';
import '../mdi_icon.dart';
import 'dashboard_cards.dart';
import 'dashboard_layout.dart' show measuredCardHeights;
import 'dashboard_theme.dart' show DashboardMetrics;
import 'dial_cards.dart';
import 'light_card.dart' show lightColor;
import 'light_studio_look.dart';
import 'more_info.dart' show kelvinColor;
import 'template_cards.dart' show ReportHeight;

/// The Light studio card, light-studio-card's light-dial-card and
/// light-studio-card on a native dashboard: one light, or the parts of one
/// bulb that are never on together (`entities`), with a brightness dial,
/// presets and White / Color / Effects tabs that show only when the light
/// supports them. `layout`: `dial` (default), `studio` (an output panel in
/// place of the dial) or `compact` (header, brightness and preset chips).
/// `theme` picks one of the card's own looks, see [StudioLook].

/// The lights a Light studio card drives: `entity`, then the other parts
/// of the bulb in `entities`.
List<String> lightStudioIds(Map<String, Object?> config) => {
  if (config['entity'] case final String e when e.isNotEmpty) e,
  if (config['entities'] case final List list)
    for (final row in list)
      if (row is String)
        row
      else if (row is Map && row['entity'] is String)
        row['entity'] as String,
}.toList();

/// The height a Light studio card takes: what it measured once drawn, or
/// before that a guess by its layout.
double lightStudioHeight(
  DashboardCard card,
  double width,
  DashboardMetrics m,
) =>
    measuredCardHeights.of(card, width) ??
    switch (card.config['layout']) {
      'compact' => 2 * m.inset + 56 + 3 * m.rowHeight,
      'studio' => 2 * m.inset + 56 + 9 * m.rowHeight,
      _ => 2 * m.inset + 56 + 8 * m.rowHeight,
    };

class LightStudioCard extends StatefulWidget {
  const LightStudioCard({super.key, required this.card, required this.scope});

  final DashboardCard card;
  final CardScope scope;

  @override
  State<LightStudioCard> createState() => _LightStudioCardState();
}

class _LightStudioCardState extends State<LightStudioCard> {
  /// The part used last, the one shown while all are off.
  String? _last;

  /// The part a switch is heading to, until it reports on (3 s at most).
  (String, DateTime)? _pend;

  /// Counts sends and power presses: a failed send rolls back only while
  /// nothing newer has happened.
  var _op = 0;
  String? _tab;

  /// What the person just set, shown until Home Assistant reports back.
  var _over = <String, num>{};
  var _overUntil = DateTime(0);
  Timer? _overT, _minute;
  double? _dial;

  @override
  void initState() {
    super.initState();
    // Keeps "On · 5 min" fresh.
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _overT?.cancel();
    _minute?.cancel();
    super.dispose();
  }

  CardScope get _scope => widget.scope;
  Map<String, Object?> get _cfg => widget.card.config;
  EntityState? _state(String id) => _scope.manager.entities.watch(id).value;

  String? _pending() {
    final p = _pend;
    if (p == null || DateTime.now().isAfter(p.$2)) return null;
    return _state(p.$1)?.state == 'on' ? null : p.$1;
  }

  Future<bool> _call(
    String service,
    Object ids, [
    Map<String, Object?>? data,
  ]) => _scope.manager.runAction({
    'action': 'perform-action',
    'perform_action': 'light.$service',
    'target': {'entity_id': ids},
    'data': ?data,
  });

  /// Turns [id] on with [data]; moving to another part keeps the brightness
  /// and turns the lit part off, and brings it back if the new part refuses.
  Future<void> _send(_Model m, String? id, Map<String, Object?> data) async {
    if (id == null) return;
    final plan = switchPlan(
      parts: m.parts,
      id: id,
      data: data,
      pct: _values(m).pct,
      pending: _pending(),
    );
    if (plan == null) return;
    final prev = _last, op = ++_op;
    _last = id;
    if (m.parts.length > 1 && _state(id)?.state != 'on') {
      _pend = (id, DateTime.now().add(const Duration(seconds: 3)));
    }
    final on = _call('turn_on', id, plan.on);
    if (plan.off.isNotEmpty) unawaited(_call('turn_off', plan.off));
    if (!await on && op == _op && mounted) {
      _pend = null;
      _last = prev;
      if (plan.lit.isNotEmpty) unawaited(_call('turn_on', plan.lit));
    }
  }

  /// Shows a change straight away and sends it.
  void _set(
    _Model m,
    String? id,
    Map<String, num> over, [
    Map<String, Object?> extra = const {},
  ]) {
    final st = id == null ? null : _state(id);
    if (st == null || st.state == 'unavailable') return;
    final now = DateTime.now();
    if (!now.isBefore(_overUntil)) _over = {};
    _over.addAll(over);
    _overUntil = now.add(const Duration(milliseconds: 2500));
    _overT?.cancel();
    _overT = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() {});
    });
    setState(() {});
    final v = _values(m);
    unawaited(
      _send(m, id, {
        ...extra,
        if (over['pct'] != null) 'brightness_pct': over['pct'],
        if (over['kelvin'] != null) 'color_temp_kelvin': over['kelvin'],
        if (over['hue'] != null || over['sat'] != null)
          'hs_color': [v.hue.round(), v.sat.round()],
      }),
    );
  }

  _Values _values(_Model m) {
    final o = DateTime.now().isBefore(_overUntil)
        ? _over
        : const <String, num>{};
    final ct = m.own['ct'] == null ? null : _state(m.own['ct']!)?.attributes;
    final col = m.own['color'] == null
        ? null
        : _state(m.own['color']!)?.attributes;
    num? n(Object? v) => v is num && v.isFinite ? v : null;
    final hs = col?['hs_color'];
    return _Values(
      pct: (o['pct'] ?? brightnessPct(m.active)).round(),
      kelvin:
          (o['kelvin'] ??
                  n(ct?['color_temp_kelvin']) ??
                  (m.c.kmin + m.c.kmax) / 2)
              .round(),
      hue: (o['hue'] ?? (hs is List && hs.isNotEmpty ? n(hs[0]) : null) ?? 23)
          .toDouble(),
      sat: (o['sat'] ?? (hs is List && hs.length > 1 ? n(hs[1]) : null) ?? 95)
          .toDouble(),
    );
  }

  void _power(_Model m) {
    _op++;
    // Mid-switch a toggle of the "lit" part would hit the outgoing one:
    // power then means everything off.
    if (_pending() != null) {
      _pend = null;
      unawaited(_call('turn_off', [for (final p in m.parts) p.entityId]));
      return;
    }
    unawaited(_call('toggle', m.active.entityId));
  }

  void _preset(_Model m, Map<String, Object?> p) {
    final kind = presetKind(p, m.own, _state);
    final id = m.own[kind] ?? m.active.entityId;
    _tab = null;
    unawaited(
      _send(
        m,
        id,
        presetData(
          p,
          kind,
          m.c,
          kind == 'fx' ? const {} : stopEffect(_state(id)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ids = lightStudioIds(_cfg);
    final watched = [for (final id in ids) _scope.manager.entities.watch(id)];
    return ListenableBuilder(
      listenable: Listenable.merge(watched),
      builder: (context, _) {
        final parts = [for (final w in watched) ?w.value];
        if (parts.isEmpty) {
          return CardShell(
            scope: _scope,
            child: Center(
              child: Text(
                ids.isEmpty ? 'Light studio' : '${ids.join(', ')} not found',
                style: _scope.secondaryText,
              ),
            ),
          );
        }
        final active = activePart(parts, _last);
        final m = _Model(
          parts,
          active,
          partOwners(parts),
          combinedCaps(parts, active),
        );
        return LayoutBuilder(
          builder: (context, box) {
            final card = _card(m, box.maxWidth);
            // Rows of its own: the card fills them. Measuring lays it out
            // at its content's height, which left the rest of the slot
            // empty under a card given more rows than it needs.
            if (!widget.card.autoHeight) return card;
            return ClipRect(
              child: ReportHeight(
                onHeight: (h) =>
                    measuredCardHeights.report(widget.card, box.maxWidth, h),
                child: card,
              ),
            );
          },
        );
      },
    );
  }

  Widget _card(_Model m, double width) {
    final look = StudioLook.of(_cfg, _scope);
    final st = m.active, a = st.attributes;
    final on = st.state == 'on', na = st.state == 'unavailable';
    final narrow = width <= 420;
    final tint = on
        ? lightColor(st, const Color(0xFFFFAA5A))
        : const Color(0xFFAAAAAF);
    final v = _values(m);
    final fxSt = m.own['fx'] == null ? null : _state(m.own['fx']!);
    final effectOn =
        fxSt != null &&
        fxSt.state == 'on' &&
        !noEffect(fxSt.attributes['effect']);
    final colorMode =
        a['color_mode'] != null &&
        a['color_mode'] != 'color_temp' &&
        st.entityId == m.own['color'];
    final tabs = [if (m.c.ct) 'cct', if (m.c.color) 'hsi', if (m.c.fx) 'fx'];
    const owner = {'cct': 'ct', 'hsi': 'color', 'fx': 'fx'};
    final tab = tabs.contains(_tab)
        ? _tab!
        : effectOn
        ? 'fx'
        : colorMode
        ? 'hsi'
        : st.entityId == m.own['ct']
        ? 'cct'
        : tabs.where((t) => m.own[owner[t]] == st.entityId).firstOrNull ??
              tabs.firstOrNull;
    final presets = cardPresets(_cfg['presets'], m.c);
    final layout = _cfg['layout'] is String ? _cfg['layout'] as String : 'dial';
    final s = StudioStyle(_scope, look, narrow);

    final body = <Widget>[
      if (layout == 'compact') ...[
        if (m.c.dim) _brightness(m, v, on, tint, s),
        SizedBox(height: s.gap),
        _presetChips(m, presets, s),
      ] else ...[
        _top(m, v, on, tint, presets, layout, s, look),
        if (tab != null) ...[
          SizedBox(height: s.gap * 1.5),
          _tabRow(m, v, tabs, tab, effectOn, fxSt, layout, s),
          SizedBox(height: s.gap),
          _tabBody(m, v, tab, on, colorMode, effectOn, fxSt, layout, s),
        ],
        if (layout == 'studio' && m.c.dim) ...[
          SizedBox(height: s.gap),
          _brightness(m, v, on, tint, s),
        ],
      ],
    ];
    return StudioCardBox(
      scope: _scope,
      look: look,
      on: on,
      unavailable: na,
      tint: tint,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          s.pad,
          s.pad,
          s.pad,
          s.pad + studioBottomRoom(look),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(m, on, na, tint, s),
            SizedBox(height: s.gap * 1.5),
            Opacity(
              opacity: na ? .4 : 1,
              child: IgnorePointer(
                ignoring: na,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: body,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(_Model m, bool on, bool na, Color tint, StudioStyle s) {
    final st = m.active;
    final name = widget.card.name ?? st.friendlyName;
    final labels = partLabels([for (final p in m.parts) p.friendlyName]);
    final part = m.parts.length > 1 && on
        ? ' · ${labels[m.parts.indexOf(st)]}'
        : '';
    final status = na
        ? 'Unavailable'
        : on
        ? 'On$part · ${_ago(st.lastChanged)}'
        : st.state == 'off'
        ? 'Off'
        : 'Unknown';
    final sub = _cfg['subtitle'] is String ? _cfg['subtitle'] as String : null;
    return Row(
      children: [
        studioTile(
          s,
          size: s.icon,
          child: MdiIcon(
            name: widget.card.icon ?? st.icon ?? 'mdi:lightbulb',
            size: s.icon * .52,
            color: tint,
            fallback: Icons.lightbulb_outline,
          ),
        ),
        SizedBox(width: s.gap * 2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: s.title,
              ),
              const SizedBox(height: 2),
              Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Container(
                        width: 7,
                        height: 7,
                        margin: const EdgeInsets.only(right: 5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: on ? tint : s.look.dim,
                        ),
                      ),
                    ),
                    TextSpan(
                      text: status,
                      style: TextStyle(
                        color: on ? s.look.text : s.look.dim,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (sub != null) TextSpan(text: ' · $sub'),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: s.small,
              ),
            ],
          ),
        ),
        studioRound(
          s,
          icon: 'mdi:dots-horizontal',
          label: 'More info',
          onTap: runCardAction(_scope, const {
            'action': 'more-info',
          }, st.entityId),
        ),
        SizedBox(width: s.gap),
        studioRound(
          s,
          icon: 'mdi:power',
          label: 'Power',
          lit: on,
          onTap: na ? null : _scope.tapped(() => _power(m)),
        ),
      ],
    );
  }

  Widget _top(
    _Model m,
    _Values v,
    bool on,
    Color tint,
    List<Map<String, Object?>> presets,
    String layout,
    StudioStyle s,
    StudioLook look,
  ) {
    final Widget left;
    final double h;
    if (layout == 'studio') {
      h = s.row * 3.6;
      left = _output(m, v, on, s);
    } else {
      h = s.narrow ? 124 : 200;
      left = _dialView(m, v, on, tint, h, s, look);
    }
    return SizedBox(
      height: h,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (layout == 'studio')
            Expanded(child: left)
          else
            SizedBox(width: h, child: left),
          SizedBox(width: s.gap * 2),
          Expanded(child: _presetList(m, presets, layout == 'studio', s)),
        ],
      ),
    );
  }

  Widget _dialView(
    _Model m,
    _Values v,
    bool on,
    Color tint,
    double size,
    StudioStyle s,
    StudioLook look,
  ) {
    final f = _dial ?? (on ? (v.pct - 1) / 99 : 0.0);
    final pct = _dial == null ? v.pct : (1 + _dial! * 99).round();
    final stroke = size * .13;
    final dial = CustomPaint(
      painter: DialPainter(
        value: on || _dial != null ? f : 0,
        track: const Color(0x47808080),
        color: on || _dial != null ? tint : const Color(0x00000000),
        stroke: stroke,
        knob: on || _dial != null,
      ),
      // The hub over the ring, and the level over the hub.
      child: CustomPaint(
        painter: _HubPainter(look.theme, stroke),
        child: Center(
          child: Transform.translate(
            offset: Offset(0, look.theme == 'christmas' ? size * .1 : 0),
            child: Text(
              on || _dial != null ? '$pct%' : 'Off',
              style: TextStyle(
                fontSize:
                    size *
                    (look.theme == 'christmas'
                        ? .12
                        : on
                        ? .17
                        : .13),
                fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                color: on
                    ? hubInk(look.theme) ?? const Color(0xFF1B1C20)
                    : const Color(0xFF8D8E93),
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      slider: m.c.dim,
      label: 'Brightness',
      value: on ? '${v.pct}%' : 'Off',
      child: DialGestures(
        size: size,
        stroke: stroke,
        enabled: m.c.dim,
        onChanged: (x) => setState(() => _dial = x),
        onDone: () {
          final x = _dial;
          setState(() => _dial = null);
          if (x != null) {
            _set(m, m.active.entityId, {'pct': (1 + x * 99).round()});
          }
        },
        onTap: _scope.tapped(() => _power(m)),
        child: dial,
      ),
    );
  }

  Widget _output(_Model m, _Values v, bool on, StudioStyle s) {
    if (!m.c.dim) return const SizedBox();
    Widget step(int d) => Expanded(
      child: studioChip(
        s,
        label: '${d < 0 ? '−' : '+'} 10%',
        onTap: d < 0 && !on
            ? null
            : () => _set(m, m.active.entityId, {
                'pct': (v.pct + d * 10).clamp(1, 100),
              }),
      ),
    );
    return studioPanel(
      s,
      padding: EdgeInsets.all(s.gap * 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'OUTPUT',
            style: s.small.copyWith(
              letterSpacing: 1,
              fontWeight: FontWeight.w600,
            ),
          ),
          Expanded(
            child: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text.rich(
                TextSpan(
                  text: '${v.pct}',
                  children: [
                    TextSpan(
                      text: '%',
                      style: TextStyle(fontSize: s.row * .4, color: s.look.dim),
                    ),
                  ],
                ),
                style: TextStyle(
                  fontSize: s.row,
                  fontWeight: FontWeight.w700,
                  color: s.look.text,
                ),
              ),
            ),
          ),
          Row(
            children: [
              step(-1),
              SizedBox(width: s.gap),
              step(1),
            ],
          ),
        ],
      ),
    );
  }

  Widget _presetList(
    _Model m,
    List<Map<String, Object?>> presets,
    bool dots,
    StudioStyle s,
  ) => studioPanel(
    s,
    padding: EdgeInsets.all(s.gap * .75),
    child: ListView(
      padding: EdgeInsets.zero,
      children: [for (final p in presets) _presetRow(m, p, dots, s)],
    ),
  );

  Widget _presetRow(_Model m, Map<String, Object?> p, bool dot, StudioStyle s) {
    final sel = presetMatches(
      p,
      _state(m.own[presetKind(p, m.own, _state)] ?? m.active.entityId),
    );
    return studioPressable(
      s,
      selected: sel,
      onTap: () => _preset(m, p),
      padding: EdgeInsets.symmetric(
        horizontal: s.gap * 1.5,
        vertical: s.narrow ? 4 : s.gap * .9,
      ),
      child: Row(
        children: [
          if (dot) ...[
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _presetColor(p),
              ),
            ),
            SizedBox(width: s.gap),
          ],
          Expanded(
            child: Text(
              '${p['name']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: s.body.copyWith(color: sel ? s.look.selText : s.look.text),
            ),
          ),
          Text(
            presetTag(p),
            style: s.small.copyWith(
              color: (sel ? s.look.selText : s.look.dim).withValues(
                alpha: sel ? .75 : 1,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _presetChips(
    _Model m,
    List<Map<String, Object?>> presets,
    StudioStyle s,
  ) => SizedBox(
    height: s.row * .75,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final (i, p) in presets.indexed) ...[
          if (i > 0) SizedBox(width: s.gap * .75),
          studioChip(
            s,
            label: '${p['name']}',
            selected: presetMatches(
              p,
              _state(m.own[presetKind(p, m.own, _state)] ?? m.active.entityId),
            ),
            onTap: () => _preset(m, p),
          ),
        ],
      ],
    ),
  );

  Widget _tabRow(
    _Model m,
    _Values v,
    List<String> tabs,
    String tab,
    bool effectOn,
    EntityState? fxSt,
    String layout,
    StudioStyle s,
  ) {
    final dial = layout != 'studio';
    final readout = switch (tab) {
      'cct' => '${dial ? '' : '${kelvinName(v.kelvin)} · '}${v.kelvin} K',
      'hsi' => '${hueName(v.hue)} · ${v.hue.round()}° · ${v.sat.round()}% sat',
      _ => effectOn ? '${fxSt!.attributes['effect']}' : 'No effect',
    };
    const names = {'cct': 'White', 'hsi': 'Color', 'fx': 'Effects'};
    const single = {'cct': 'Warmth', 'hsi': 'Color', 'fx': 'Effect'};
    return Row(
      children: [
        if (tabs.length > 1)
          DecoratedBox(
            decoration: BoxDecoration(
              color: s.look.well,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final t in tabs)
                    studioPressable(
                      s,
                      selected: t == tab,
                      radius: 10,
                      onTap: () => setState(() => _tab = t),
                      padding: EdgeInsets.symmetric(
                        horizontal: s.narrow ? 12 : 20,
                        vertical: s.narrow ? 8 : 10,
                      ),
                      child: Text(
                        dial ? names[t]! : t.toUpperCase(),
                        style: s.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: t == tab ? s.look.selText : s.look.text,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          )
        else
          Text(
            single[tab]!,
            style: s.body.copyWith(fontWeight: FontWeight.w600),
          ),
        SizedBox(width: s.gap),
        Expanded(
          child: Text(
            readout,
            textAlign: TextAlign.end,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: s.body.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _tabBody(
    _Model m,
    _Values v,
    String tab,
    bool on,
    bool colorMode,
    bool effectOn,
    EntityState? fxSt,
    String layout,
    StudioStyle s,
  ) {
    final c = m.c;
    switch (tab) {
      case 'cct':
        double kf(num k) => (k - c.kmin) / (c.kmax - c.kmin);
        final rec = layout == 'studio'
            ? null
            : recommendedKelvin(DateTime.now().hour, c);
        return _StudioSlider(
          scope: _scope,
          label: 'Warmth',
          valueText: '${v.kelvin} K',
          value: kf(v.kelvin),
          height: s.slider,
          gradient: LinearGradient(
            colors: [
              for (var i = 0; i <= 4; i++)
                kelvinColor((c.kmin + (c.kmax - c.kmin) * i / 4).round()),
            ],
          ),
          marks: [
            for (final k in kelvinAnchors)
              if (k > c.kmin + 150 && k < c.kmax - 150 && k != rec) kf(k),
          ],
          suggestion: rec == null
              ? null
              : (
                  at: kf(rec),
                  label: 'Recommended now: ${kelvinName(rec)}, $rec K',
                  onTap: _scope.tapped(
                    () => _set(m, m.own['ct'], {
                      'kelvin': rec,
                    }, stopEffect(_state(m.own['ct']!))),
                  ),
                ),
          onDone: (f) => _set(m, m.own['ct'], {
            'kelvin': (c.kmin + f * (c.kmax - c.kmin)).round(),
          }, stopEffect(_state(m.own['ct']!))),
        );
      case 'hsi':
        final stop = stopEffect(_state(m.own['color']!));
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StudioSlider(
              scope: _scope,
              label: 'Hue',
              valueText: hueName(v.hue),
              value: v.hue / 360,
              height: s.slider,
              gradient: const LinearGradient(
                colors: [
                  Color(0xFFFF0000),
                  Color(0xFFFFFF00),
                  Color(0xFF00FF00),
                  Color(0xFF00FFFF),
                  Color(0xFF0000FF),
                  Color(0xFFFF00FF),
                  Color(0xFFFF0000),
                ],
              ),
              onDone: (f) =>
                  _set(m, m.own['color'], {'hue': (f * 359).round()}, stop),
            ),
            SizedBox(height: s.gap),
            _StudioSlider(
              scope: _scope,
              label: 'Saturation',
              valueText: '${v.sat.round()}%',
              value: v.sat / 100,
              height: s.slider * .65,
              gradient: LinearGradient(
                colors: [
                  Colors.white,
                  HSVColor.fromAHSV(1, v.hue % 360, 1, 1).toColor(),
                ],
              ),
              onDone: (f) =>
                  _set(m, m.own['color'], {'sat': (f * 100).round()}, stop),
            ),
            SizedBox(height: s.gap * 1.5),
            studioGrid(s, s.narrow ? 2 : 4, [
              for (final (name, h) in colorSwatches)
                studioChip(
                  s,
                  label: name,
                  dot: HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor(),
                  selected:
                      on &&
                      colorMode &&
                      math.min((v.hue - h).abs(), 360 - (v.hue - h).abs()) <=
                          4 &&
                      v.sat > 80,
                  onTap: () =>
                      _set(m, m.own['color'], {'hue': h, 'sat': 100}, stop),
                ),
            ]),
          ],
        );
      default:
        final a = fxSt!.attributes;
        final off = effectOffName(a);
        final current = effectOn ? a['effect'] : off;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: s.row * 3.4),
          child: SingleChildScrollView(
            child: studioGrid(s, s.narrow ? 2 : 3, [
              for (final e in [?off, ...lightEffects(a)])
                studioChip(
                  s,
                  label: e,
                  selected: current == e,
                  onTap: () => unawaited(_send(m, m.own['fx'], {'effect': e})),
                ),
            ]),
          ),
        );
    }
  }

  Widget _brightness(_Model m, _Values v, bool on, Color tint, StudioStyle s) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Brightness',
                  style: s.body.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${v.pct} %',
                style: s.body.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          SizedBox(height: s.gap),
          _StudioSlider(
            scope: _scope,
            label: 'Brightness',
            valueText: on ? '${v.pct}%' : 'Off',
            value: on ? (v.pct - 1) / 99 : 0,
            height: s.slider,
            gradient: LinearGradient(
              colors: [const Color(0x0DFFFFFF), tint.withValues(alpha: .95)],
            ),
            onDone: (f) =>
                _set(m, m.active.entityId, {'pct': (1 + f * 99).round()}),
          ),
        ],
      );

  String _ago(DateTime? since) {
    if (since == null) return 'now';
    final min = DateTime.now().difference(since).inMinutes;
    return min < 1
        ? 'now'
        : min < 60
        ? '$min min'
        : '${min ~/ 60} h ${min % 60} min';
  }
}

// --- small pieces in the card's look

Widget studioPanel(
  StudioStyle s, {
  required Widget child,
  EdgeInsets? padding,
}) => DecoratedBox(
  decoration: BoxDecoration(
    color: s.look.well,
    borderRadius: BorderRadius.circular(18),
  ),
  child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
);

Widget studioTile(
  StudioStyle s, {
  required double size,
  required Widget child,
}) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(
    color: s.look.chip,
    borderRadius: BorderRadius.circular(size / 4),
  ),
  alignment: Alignment.center,
  child: child,
);

Widget studioRound(
  StudioStyle s, {
  required String icon,
  required String label,
  VoidCallback? onTap,
  bool lit = false,
}) {
  final d = s.narrow ? 38.0 : 44.0;
  return Semantics(
    button: true,
    label: label,
    toggled: icon == 'mdi:power' ? lit : null,
    child: Material(
      color: lit ? s.look.sel : s.look.chip,
      shape: CircleBorder(side: BorderSide(color: s.look.edge)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox.square(
          dimension: d,
          child: Center(
            child: MdiIcon(
              name: icon,
              size: d * .5,
              color: lit ? s.look.selText : s.look.text,
              fallback: Icons.circle_outlined,
            ),
          ),
        ),
      ),
    ),
  );
}

Widget studioPressable(
  StudioStyle s, {
  required Widget child,
  required VoidCallback? onTap,
  bool selected = false,
  double radius = 12,
  EdgeInsets? padding,
}) => Semantics(
  button: true,
  selected: selected,
  child: Material(
    color: selected ? s.look.sel : Colors.transparent,
    borderRadius: BorderRadius.circular(radius),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: s.scope.tapped(onTap),
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    ),
  ),
);

Widget studioChip(
  StudioStyle s, {
  required String label,
  VoidCallback? onTap,
  bool selected = false,
  Color? dot,
}) => Opacity(
  opacity: onTap == null ? .35 : 1,
  child: Material(
    color: selected ? s.look.sel : s.look.chip,
    borderRadius: BorderRadius.circular(12),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: s.scope.tapped(onTap),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: s.gap * 1.5,
          vertical: s.gap * 1.2,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (dot != null) ...[
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(shape: BoxShape.circle, color: dot),
              ),
              SizedBox(width: s.gap),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: s.body.copyWith(
                  color: selected ? s.look.selText : s.look.text,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

Widget studioGrid(StudioStyle s, int columns, List<Widget> children) =>
    LayoutBuilder(
      builder: (context, box) {
        final w = (box.maxWidth - s.gap * (columns - 1)) / columns;
        return Wrap(
          spacing: s.gap,
          runSpacing: s.gap,
          children: [for (final c in children) SizedBox(width: w, child: c)],
        );
      },
    );

Color _presetColor(Map<String, Object?> p) {
  final k = p['kelvin'];
  if (k is num) return kelvinColor(k.round());
  final hs = presetHs(p);
  if (hs != null) {
    return HSVColor.fromAHSV(
      1,
      hs.$1 % 360,
      (hs.$2 / 100).clamp(0, 1),
      1,
    ).toColor();
  }
  return const Color(0xFFFFD6AA);
}

class _Model {
  _Model(this.parts, this.active, this.own, this.c);
  final List<EntityState> parts;
  final EntityState active;
  final Map<String, String> own;
  final LightCaps c;
}

class _Values {
  const _Values({
    required this.pct,
    required this.kelvin,
    required this.hue,
    required this.sat,
  });
  final int pct, kelvin;
  final double hue, sat;
}

/// Sizes and type the card draws in, from the dashboard's metrics.
class StudioStyle {
  StudioStyle(this.scope, this.look, this.narrow);
  final CardScope scope;
  final StudioLook look;
  final bool narrow;

  DashboardMetrics get m => scope.metrics;
  double get gap => m.gap;
  double get pad => narrow ? m.inset : m.inset + 6;
  double get row => m.rowHeight;
  double get icon => narrow ? 48 : 60;
  double get slider => narrow ? 42 : 50;
  TextStyle get title => TextStyle(
    fontSize: m.title,
    fontWeight: FontWeight.w600,
    color: look.text,
  );
  TextStyle get body => TextStyle(fontSize: m.name * 1.1, color: look.text);
  TextStyle get small => TextStyle(fontSize: m.state, color: look.dim);
}

/// The dial's hub: a disc a seasonal theme dresses up.
class _HubPainter extends CustomPainter {
  const _HubPainter(this.theme, this.stroke);
  final String theme;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r =
        (size.shortestSide / 2 - stroke / 2 - 4) -
        stroke / 2 -
        size.shortestSide * .05;
    final hub = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c + const Offset(0, 4),
      r,
      Paint()
        ..color = const Color(0x59000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(
      c,
      r,
      hubPaint(theme, hub) ?? (Paint()..color = Colors.white),
    );
    paintHubArt(canvas, theme, c, r);
  }

  @override
  bool shouldRepaint(_HubPainter old) =>
      old.theme != theme || old.stroke != stroke;
}

/// A slider in the card's look: a gradient track, a white pill thumb, dots
/// at [marks] and an optional sun at a suggested value. The value follows
/// the finger and [onDone] sends it when it lifts.
class _StudioSlider extends StatefulWidget {
  const _StudioSlider({
    required this.scope,
    required this.label,
    required this.valueText,
    required this.value,
    required this.height,
    required this.gradient,
    required this.onDone,
    this.marks = const [],
    this.suggestion,
  });

  final CardScope scope;
  final String label, valueText;
  final double value, height;
  final Gradient gradient;
  final ValueChanged<double> onDone;
  final List<double> marks;
  final ({double at, String label, VoidCallback? onTap})? suggestion;

  @override
  State<_StudioSlider> createState() => _StudioSliderState();
}

class _StudioSliderState extends State<_StudioSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) => CompassClaimTouches(
    child: LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = widget.height;
        // The thumb keeps 12 px from each end.
        double x(double f) => 12 + f.clamp(0, 1) * (w - 24);
        double at(double dx) => ((dx - 12) / (w - 24)).clamp(0, 1).toDouble();
        void done() {
          final v = _drag;
          setState(() => _drag = null);
          if (v != null) widget.onDone(v);
        }

        final v = _drag ?? widget.value;
        final sug = widget.suggestion;
        return Semantics(
          slider: true,
          label: widget.label,
          value: widget.valueText,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) =>
                setState(() => _drag = at(d.localPosition.dx)),
            onHorizontalDragUpdate: (d) =>
                setState(() => _drag = at(d.localPosition.dx)),
            onHorizontalDragEnd: (_) {
              widget.scope.feedback(TouchFeedback.tap);
              done();
            },
            onHorizontalDragCancel: () => setState(() => _drag = null),
            onTapUp: (d) {
              widget.scope.feedback(TouchFeedback.tap);
              _drag = at(d.localPosition.dx);
              done();
            },
            child: SizedBox(
              height: h,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: widget.gradient,
                        borderRadius: BorderRadius.circular(h * .32),
                      ),
                    ),
                  ),
                  for (final f in widget.marks)
                    Positioned(
                      left: x(f) - 3,
                      top: h / 2 - 3,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0x47000000),
                        ),
                      ),
                    ),
                  if (sug != null)
                    Positioned(
                      left: x(sug.at) - 16,
                      top: h / 2 - 16,
                      child: Semantics(
                        button: true,
                        label: sug.label,
                        child: GestureDetector(
                          onTap: sug.onTap,
                          child: const SizedBox.square(
                            dimension: 32,
                            child: Center(
                              child: MdiIcon(
                                name: 'mdi:white-balance-sunny',
                                size: 17,
                                color: Color(0x73000000),
                                fallback: Icons.wb_sunny_outlined,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: x(v) - 9,
                    top: h * .1,
                    bottom: h * .1,
                    child: IgnorePointer(
                      child: Container(
                        width: 18,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(9),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x73000000),
                              blurRadius: 6,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

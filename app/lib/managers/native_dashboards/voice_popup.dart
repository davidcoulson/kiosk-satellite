import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'dashboard_model.dart';

/// The sizes of a popup, as a share of the screen it takes.
const voicePopupSizes = {'small', 'medium', 'large'};

/// Where a popup stands: in a right corner (growing down from the top or up
/// from the bottom, as tall as its cards) or in the middle.
const voicePopupPositions = {'top_right', 'bottom_right', 'center'};

/// The most cards a popup draws, the most text its card list may be and the
/// longest it may stay up: it is a small answer, not a dashboard.
const maxPopupCards = 12;
const maxPopupBytes = 64 * 1024;
const maxPopupTitle = 200;
const maxPopupTimeout = 3600;

/// A small dashboard shown over whatever is on screen: the answer to a
/// voice question.
class DashboardPopup {
  const DashboardPopup({
    required this.id,
    required this.cards,
    this.title,
    this.size = 'medium',
    this.position = 'top_right',
    this.timeout,
    this.closeOnVoiceEnd = false,
  });

  /// Counts up, so a popup that replaces another draws anew.
  final int id;
  final List<DashboardCard> cards;
  final String? title;
  final String size;
  final String position;

  /// How long it stays up, null until closed.
  final Duration? timeout;

  /// Whether it closes when the voice session that opened it ends.
  final bool closeOnVoiceEnd;

  Set<String> get entityIds => {for (final c in cards) ...c.entityIds};
}

/// The cards of a popup from [text], JSON or YAML: a list of cards, a map
/// with a `cards` list, or a single card. Throws a [FormatException] with
/// what is wrong. This is the trust boundary of the ESPHome action, so the
/// text, the count, the types and the keys are all checked here.
List<Map<String, Object?>> parsePopupCards(String text) {
  if (text.length > maxPopupBytes) {
    throw const FormatException('cards too large');
  }
  Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException {
    try {
      raw = _plain(loadYaml(text), _Budget());
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('cards are neither JSON nor YAML');
    }
  }
  return normalizePopupCards(raw);
}

/// Nodes a payload may hold once YAML aliases are expanded, and how deep.
/// An alias that points at itself many times would otherwise grow a small
/// text into gigabytes.
const _maxNodes = 5000;
const _maxDepth = 12;

class _Budget {
  int nodes = 0;
}

/// [v] from the YAML parser as plain maps, lists and scalars, or a
/// [FormatException] when it holds more than [_maxNodes] nodes, nests
/// deeper than [_maxDepth] or has a value JSON cannot hold.
Object? _plain(Object? v, _Budget b, [int depth = 0]) {
  if (++b.nodes > _maxNodes || depth > _maxDepth) {
    throw const FormatException('cards too large');
  }
  if (v is Map) {
    final out = <String, Object?>{};
    for (final e in v.entries) {
      if (e.key is! String) throw const FormatException('keys must be text');
      out[e.key as String] = _plain(e.value, b, depth + 1);
    }
    return out;
  }
  if (v is List) return [for (final e in v) _plain(e, b, depth + 1)];
  if (v == null || v is String || v is num || v is bool) return v;
  throw const FormatException('cards are neither JSON nor YAML');
}

/// [raw] (a list of cards, `{cards: [...]}` or one card) as a checked list
/// of card maps.
List<Map<String, Object?>> normalizePopupCards(Object? raw) {
  if (raw is Map && raw['cards'] is List) raw = raw['cards'];
  if (raw is Map) raw = [raw];
  if (raw is! List || raw.isEmpty) {
    throw const FormatException('no cards');
  }
  if (raw.length > maxPopupCards) {
    throw const FormatException('too many cards');
  }
  return [
    for (final c in raw)
      if (_isCard(c, 2))
        (c as Map).cast<String, Object?>()
      else
        throw FormatException('not a card: ${_short(c)}'),
  ];
}

/// A card the popup can draw: a known type, or a stack of them, a stack
/// holding at most [stacks] levels of stacks, itself included.
bool _isCard(Object? c, int stacks) {
  if (c is! Map || !c.keys.every((k) => k is String)) return false;
  final type = c['type'];
  if (type == 'vertical-stack' || type == 'horizontal-stack') {
    final cards = c['cards'];
    return stacks > 0 &&
        cards is List &&
        cards.isNotEmpty &&
        cards.every((x) => _isCard(x, stacks - 1));
  }
  return type is String && nativeCardTypes.contains(type);
}

String _short(Object? v) {
  final s = '$v';
  return s.length > 40 ? '${s.substring(0, 40)}...' : s;
}

/// The size, defaulting to medium; null for one that is not a size.
String? popupSizeOf(Object? v) {
  final s = '${v ?? ''}'.trim().toLowerCase();
  if (s.isEmpty) return 'medium';
  return voicePopupSizes.contains(s) ? s : null;
}

/// The position, defaulting to top right; null for one that is not a
/// position.
String? popupPositionOf(Object? v) {
  final s = '${v ?? ''}'.trim().toLowerCase().replaceAll('-', '_');
  if (s.isEmpty) return 'top_right';
  return voicePopupPositions.contains(s) ? s : null;
}

/// The timeout in seconds from [v]: null for none (omitted, 0 or
/// negative), a [FormatException] past [maxPopupTimeout].
Duration? popupTimeoutOf(Object? v) {
  final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim());
  if (n == null || n <= 0) return null;
  if (n > maxPopupTimeout) throw const FormatException('timeout too long');
  return Duration(seconds: n);
}

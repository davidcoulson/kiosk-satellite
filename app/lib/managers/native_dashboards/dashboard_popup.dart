import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'dashboard_model.dart';

/// The sizes of a popup, as a share of the screen it takes.
const popupSizes = {'small', 'medium', 'large'};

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
    this.timeout,
    this.closeOnVoiceEnd = false,
  });

  /// Counts up, so a popup that replaces another draws anew.
  final int id;
  final List<DashboardCard> cards;
  final String? title;
  final String size;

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
      // Only plain data: jsonEncode rejects what YAML tags would build.
      raw = jsonDecode(jsonEncode(loadYaml(text)));
    } on Object {
      throw const FormatException('cards are neither JSON nor YAML');
    }
  }
  return normalizePopupCards(raw);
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
      if (c is Map &&
          c['type'] is String &&
          nativeCardTypes.contains(c['type']) &&
          c.keys.every((k) => k is String))
        c.cast<String, Object?>()
      else
        throw FormatException('not a card: ${_short(c)}'),
  ];
}

String _short(Object? v) {
  final s = '$v';
  return s.length > 40 ? '${s.substring(0, 40)}...' : s;
}

/// The size, defaulting to medium; null for one that is not a size.
String? popupSizeOf(Object? v) {
  final s = '${v ?? ''}'.trim().toLowerCase();
  if (s.isEmpty) return 'medium';
  return popupSizes.contains(s) ? s : null;
}

/// The timeout in seconds from [v]: null for none (omitted, 0 or
/// negative), a [FormatException] past [maxPopupTimeout].
Duration? popupTimeoutOf(Object? v) {
  final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim());
  if (n == null || n <= 0) return null;
  if (n > maxPopupTimeout) throw const FormatException('timeout too long');
  return Duration(seconds: n);
}

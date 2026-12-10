import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Stateless bearer tokens + per-IP login throttling for the remote server.
///
/// Tokens are HMAC-signed with a persistent secret and carry their own
/// expiry, so they survive app restarts (no in-memory token map to lose).
/// This is what keeps the remote UI logged in across the kiosk restarting —
/// an in-memory store signed the user out on every relaunch.
class AuthStore {
  AuthStore(
    this._secret, {
    String Function()? passwordVersion,
    bool Function()? acceptsUnversioned,
    bool Function(String id)? apiKeyKnown,
    // ignore: prefer_initializing_formals
  }) : _passwordVersion = passwordVersion,
       // ignore: prefer_initializing_formals
       _acceptsUnversioned = acceptsUnversioned,
       // ignore: prefer_initializing_formals
       _apiKeyKnown = apiKeyKnown;

  final String _secret;

  /// Names the password in force (PasswordHash.versionOf). A session token
  /// carries the name it was issued under as `pv` and stops validating the
  /// moment the two differ, so changing the password signs everyone out --
  /// which is what somebody changing a password after a leak is trying to
  /// do, and what a token with its own signature and a ten-year expiry
  /// otherwise shrugs off. Null (tests, mostly) checks nothing.
  final String Function()? _passwordVersion;

  /// Whether a token with no `pv` at all is still good. Every token issued
  /// before this existed is one, including the ones pasted into Home
  /// Assistant automations, and an upgrade must not break those: they stay
  /// valid until the first password change, which retires them with the
  /// rest.
  final bool Function()? _acceptsUnversioned;

  /// Whether the API key a token names (`key`) is still on the kiosk's
  /// list. An API key is the one token with state: revoking it takes its id
  /// off the list, and it then stops validating, while the password and
  /// every other token stay as they were. Null accepts no API key.
  final bool Function(String id)? _apiKeyKnown;

  static const _tokenTtl = Duration(days: 7);

  /// Ceiling for a caller-chosen expiry (issue #84): ten years is
  /// "permanent" for an automation token without literally never expiring.
  static const maxTtl = Duration(days: 3650);
  static const _maxFailures = 5;
  static const _throttleWindow = Duration(minutes: 5);

  // Throttling is fine to keep in memory (resetting on restart is harmless).
  final _failures = <String, List<DateTime>>{};

  /// A signed token. The default week suits the admin UI's session; an
  /// automation (a Home Assistant rest_command firing for years) passes its
  /// own [ttl], clamped to [maxTtl].
  ///
  /// [claims] ride in the payload beside the expiry: a fleet token names
  /// the leader it was minted for (`fleet`), which the server reads back
  /// with [claimsOf] to keep it off everything but the fleet endpoints.
  String issueToken({Duration? ttl, Map<String, Object?> claims = const {}}) {
    final effective = ttl == null || ttl <= Duration.zero
        ? _tokenTtl
        : (ttl > maxTtl ? maxTtl : ttl);
    final exp = DateTime.now().add(effective).millisecondsSinceEpoch;
    // A fleet token is the leader's, not an admin's: leaving the fleet is
    // what revokes it, and the follower's password is none of its business.
    // An API key is revoked on its own, so a password change leaves it be.
    final version = claims.containsKey('fleet') || claims.containsKey('key')
        ? null
        : _passwordVersion?.call();
    final payload = base64Url.encode(
      utf8.encode(jsonEncode({...claims, 'exp': exp, 'pv': ?version})),
    );
    return '$payload.${_sign(payload)}';
  }

  /// The payload of a token that [validate] accepts or null for any other.
  Map<String, Object?>? claimsOf(String? token) {
    if (!validate(token)) return null;
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(token!.split('.').first)),
    );
    return payload is Map ? payload.cast<String, Object?>() : null;
  }

  bool validate(String? token) {
    if (token == null) return false;
    final parts = token.split('.');
    if (parts.length != 2) return false;
    if (!_constantTimeEquals(parts[1], _sign(parts[0]))) return false;
    try {
      final payload =
          jsonDecode(utf8.decode(base64Url.decode(parts[0]))) as Map;
      final exp = payload['exp'] as int;
      if (DateTime.now().millisecondsSinceEpoch >= exp) return false;
      if (payload.containsKey('fleet')) return true;
      if (payload.containsKey('key')) {
        final id = payload['key'];
        return id is String && (_apiKeyKnown?.call(id) ?? false);
      }
      final current = _passwordVersion;
      if (current == null) return true;
      final issuedUnder = payload['pv'];
      if (issuedUnder == null) return _acceptsUnversioned?.call() ?? false;
      return issuedUnder == current();
    } catch (_) {
      return false;
    }
  }

  String _sign(String data) {
    final digest = Hmac(
      sha256,
      utf8.encode(_secret),
    ).convert(utf8.encode(data));
    return base64Url.encode(digest.bytes);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var result = 0;
    for (var i = 0; i < a.length; i++) {
      result |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return result == 0;
  }

  /// The most addresses whose failures are remembered at once.
  static const maxTrackedAddresses = 256;

  @visibleForTesting
  int get trackedAddresses => _failures.length;

  bool isThrottled(String ip) {
    final failures = _failures[ip];
    if (failures == null) return false;
    final cutoff = DateTime.now().subtract(_throttleWindow);
    failures.removeWhere((t) => t.isBefore(cutoff));
    return failures.length >= _maxFailures;
  }

  void recordFailure(String ip) {
    // Bounded: an address whose failures have all aged out throttles
    // nothing, and IPv6 gives one machine as many addresses as it likes.
    if (_failures.length >= maxTrackedAddresses && !_failures.containsKey(ip)) {
      final cutoff = DateTime.now().subtract(_throttleWindow);
      _failures.removeWhere(
        (_, times) => times.every((t) => t.isBefore(cutoff)),
      );
      // Still full of live entries (many addresses failing at once): the
      // one whose last failure is oldest makes room, so the map never
      // grows past the cap however many addresses a client rotates through.
      if (_failures.length >= maxTrackedAddresses) {
        String? oldest;
        DateTime? oldestAt;
        _failures.forEach((key, times) {
          final last = times.isEmpty ? DateTime(0) : times.last;
          if (oldestAt == null || last.isBefore(oldestAt!)) {
            oldest = key;
            oldestAt = last;
          }
        });
        _failures.remove(oldest);
      }
    }
    final times = _failures[ip] ??= [];
    times.add(DateTime.now());
    // Only the recent ones decide a throttle.
    if (times.length > _maxFailures * 2) times.removeAt(0);
  }

  void clearFailures(String ip) => _failures.remove(ip);
}

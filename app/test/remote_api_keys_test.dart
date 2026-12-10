import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/core/command_registry.dart';
import 'package:kiosk_satellite/core/event_bus.dart';
import 'package:kiosk_satellite/core/logging.dart';
import 'package:kiosk_satellite/managers/remote/auth.dart';
import 'package:kiosk_satellite/managers/remote/remote_manager.dart';
import 'package:kiosk_satellite/managers/settings/definitions.dart' as defs;
import 'package:kiosk_satellite/managers/settings/settings_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Named API keys (docs/remote-api.md#api-keys): long-lived admin tokens
/// that need no password, survive a password change and are revoked one by
/// one.
void main() {
  setUpAll(() => HttpOverrides.global = null);

  group('AuthStore', () {
    test('a key token validates only while its id is known, whatever the '
        'password', () {
      final known = <String>{'k1'};
      var password = 'v1';
      final auth = AuthStore(
        's',
        passwordVersion: () => password,
        apiKeyKnown: known.contains,
      );
      final key = auth.issueToken(claims: {'key': 'k1'});
      final session = auth.issueToken();
      expect(auth.validate(key), isTrue);
      password = 'v2';
      expect(auth.validate(key), isTrue);
      expect(auth.validate(session), isFalse);
      known.clear();
      expect(auth.validate(key), isFalse);
    });

    test('without a key list no key token validates', () {
      final auth = AuthStore('s');
      expect(auth.validate(auth.issueToken(claims: {'key': 'k1'})), isFalse);
    });
  });

  group('over the remote API', () {
    late SettingsManager settings;
    late RemoteManager remote;
    late int port;

    setUp(() async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      port = probe.port;
      await probe.close();
      SharedPreferences.setMockInitialValues({
        'ks.browser.start_url': 'http://panel.local:8787/',
        'ks.remote.enabled': true,
        'ks.remote.password': 'secret',
        'ks.remote.port': port,
      });
      final bus = EventBus();
      final log = Logger();
      final commands = CommandRegistry(log);
      settings = SettingsManager(bus, commands, log);
      await settings.init();
      remote = RemoteManager(bus, commands, log, settings);
      await remote.init();
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });

    tearDown(() async {
      await settings.set(defs.remoteEnabled, false);
      await remote.dispose();
    });

    Future<(int, Object?)> call(
      String method,
      String path, {
      Map<String, Object?>? body,
      String? token,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:$port/$path'),
        );
        if (token != null) req.headers.set('authorization', 'Bearer $token');
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final res = await req.close();
        final text = await res.transform(utf8.decoder).join();
        return (res.statusCode, text.isEmpty ? null : jsonDecode(text));
      } finally {
        client.close(force: true);
      }
    }

    Future<String> login() async {
      final (_, body) = await call(
        'POST',
        'api/login',
        body: {'password': 'secret'},
      );
      return (body as Map)['token'] as String;
    }

    test('create, use, list, survive a password change, revoke', () async {
      final session = await login();
      final (status, created) = await call(
        'POST',
        'api/commands/createApiKey',
        body: {'name': 'Claude'},
        token: session,
      );
      expect(status, 200);
      final data = (created as Map)['data'] as Map;
      final key = data['key'] as String;
      final id = data['id'] as String;

      expect((await call('GET', 'api/info', token: key)).$1, 200);
      // A key may not make more keys: revoking a leaked one must end it.
      expect(
        (await call(
          'POST',
          'api/commands/createApiKey',
          body: {'name': 'copy'},
          token: key,
        )).$1,
        403,
      );

      final (_, listed) = await call(
        'POST',
        'api/commands/listApiKeys',
        body: {},
        token: key,
      );
      final rows = (listed as Map)['data'] as List;
      expect(rows, hasLength(1));
      expect(rows.single, containsPair('name', 'Claude'));
      expect(rows.single, contains('lastUsed'));
      expect(jsonEncode(rows), isNot(contains(key)));

      await settings.set(defs.remotePassword, 'changed');
      expect((await call('GET', 'api/info', token: session)).$1, 401);
      expect((await call('GET', 'api/info', token: key)).$1, 200);

      expect(
        (await call(
          'POST',
          'api/commands/revokeApiKey',
          body: {'id': id},
          token: key,
        )).$1,
        200,
      );
      expect((await call('GET', 'api/info', token: key)).$1, 401);
    });

    test('a key needs a name', () async {
      final (status, _) = await call(
        'POST',
        'api/commands/createApiKey',
        body: {'name': '  '},
        token: await login(),
      );
      expect(status, 400);
    });
  });
}

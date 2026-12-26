import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/core/command_registry.dart';
import 'package:kiosk_satellite/core/event_bus.dart';
import 'package:kiosk_satellite/core/logging.dart';
import 'package:kiosk_satellite/managers/browser/browser_manager.dart';
import 'package:kiosk_satellite/managers/browser/frame_retry_script.dart';
import 'package:kiosk_satellite/managers/settings/definitions.dart' as defs;
import 'package:kiosk_satellite/managers/settings/settings_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A frame inside the page (an iframe card) that fails to load is loaded
/// again on its own, without touching the page around it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const frame = 'https://panel.example/';
  late BrowserManager browser;
  late SettingsManager settings;
  late List<String> scripts;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'ks.browser.start_url': 'http://192.168.1.10:8123/lovelace/home',
    });
    final bus = EventBus();
    final log = Logger();
    final commands = CommandRegistry(log);
    settings = SettingsManager(bus, commands, log);
    await settings.init();
    browser = BrowserManager(bus, commands, log, settings);
    await browser.init();
    scripts = [];
    browser.evalOverride = (source) async {
      scripts.add(source);
      return 1;
    };
  });

  tearDown(() async => browser.dispose());

  test('a failed frame is retried without failing the page', () {
    fakeAsync((async) {
      browser.onFrameLoadError(frame, 'net::ERR_CONNECTION_RESET');
      async.elapse(const Duration(seconds: 4));
      expect(scripts, isEmpty);
      async.elapse(const Duration(seconds: 1));
      expect(scripts, [
        retryFramesJs({frame}),
      ]);
      expect(browser.loadFailed.value, isFalse);
      async.elapse(const Duration(minutes: 5));
      expect(scripts, hasLength(1));
    });
  });

  test('a frame that keeps failing backs off, then starts over', () {
    fakeAsync((async) {
      for (final wait in [5, 10, 20, 40, 60, 60]) {
        scripts.clear();
        browser.onFrameLoadError(frame, 'net::ERR_CONNECTION_RESET');
        async.elapse(Duration(seconds: wait - 1));
        expect(scripts, isEmpty, reason: 'before $wait s');
        async.elapse(const Duration(seconds: 1));
        expect(scripts, hasLength(1), reason: 'at $wait s');
      }
      async.elapse(const Duration(minutes: 5));
      scripts.clear();
      browser.onFrameLoadError(frame, 'net::ERR_CONNECTION_RESET');
      async.elapse(const Duration(seconds: 5));
      expect(scripts, hasLength(1));
    });
  });

  test('failures that no frame of the page owns do not slow the retry', () {
    fakeAsync((async) {
      browser.evalOverride = (source) async {
        scripts.add(source);
        return 0;
      };
      for (var i = 0; i < 4; i++) {
        browser.onFrameLoadError('$frame$i.png', 'net::ERR_FAILED');
        async.elapse(const Duration(seconds: 5));
      }
      expect(scripts, hasLength(4));
    });
  });

  test('a page that does not answer is asked again', () {
    fakeAsync((async) {
      browser.evalOverride = (source) async {
        scripts.add(source);
        throw StateError('renderer gone');
      };
      browser.onFrameLoadError(frame, 'net::ERR_CONNECTION_RESET');
      async.elapse(const Duration(seconds: 15));
      expect(scripts, [
        retryFramesJs({frame}),
        retryFramesJs({frame}),
      ]);
    });
  });

  test('a refused frame is left alone', () {
    fakeAsync((async) {
      browser.onFrameLoadError(frame, 'net::ERR_BLOCKED_BY_RESPONSE');
      async.elapse(const Duration(minutes: 5));
      expect(scripts, isEmpty);
    });
  });

  test('auto-reload off means no retry', () async {
    await settings.set(defs.autoReloadOnError, false);
    fakeAsync((async) {
      browser.onFrameLoadError(frame, 'net::ERR_CONNECTION_RESET');
      async.elapse(const Duration(minutes: 5));
      expect(scripts, isEmpty);
    });
  });

  test('the script reloads only the failed frame, in a real browser', () async {
    final available = await Process.run('python', ['-c', 'import playwright']);
    if (available.exitCode != 0) {
      markTestSkipped('Python Playwright is required for this browser test');
      return;
    }
    final result = await Process.run(
      'python',
      ['test/browser_frame_retry.py'],
      environment: {
        'KS_FRAME_SCRIPT': retryFramesJs({
          'http://frame.test/',
          'http://frame.test/hash',
          'http://frame.test/picture.png',
        }),
      },
    );
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(jsonDecode(result.stdout as String), {
      'reloaded': 2,
      'failed': 'loaded',
      'hash': 'loaded',
      'healthyLoads': 1,
      'pageLoads': 1,
    });
  }, timeout: const Timeout(Duration(minutes: 1)));
}

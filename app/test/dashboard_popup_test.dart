import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/core/command_registry.dart';
import 'package:kiosk_satellite/core/event_bus.dart';
import 'package:kiosk_satellite/core/events.dart';
import 'package:kiosk_satellite/core/logging.dart';
import 'package:kiosk_satellite/managers/btproxy/esp_entities.dart';
import 'package:kiosk_satellite/managers/kiosk/kiosk_link.dart';
import 'package:kiosk_satellite/managers/native_dashboards/dashboard_popup.dart';
import 'package:kiosk_satellite/managers/native_dashboards/dashboard_socket.dart';
import 'package:kiosk_satellite/managers/native_dashboards/native_dashboard_manager.dart';
import 'package:kiosk_satellite/managers/settings/settings_manager.dart';
import 'package:kiosk_satellite/managers/native_dashboards/floor_plan.dart';
import 'package:kiosk_satellite/ui/native_dashboard/dashboard_cards.dart'
    show StackCard;
import 'package:kiosk_satellite/ui/native_dashboard/floor_plan_card.dart';
import 'package:kiosk_satellite/ui/native_dashboard/native_dashboard_overlay.dart';
import 'package:kiosk_satellite/ui/native_dashboard/native_popup.dart';
import 'package:kiosk_satellite/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The answer popup: what its payload may be, and how it opens, replaces,
/// times out and closes.
class _Socket extends DashboardHaSocket {
  _Socket(Logger log)
    : super(baseUrl: () => '', token: () => '', log: log, onEntities: (_) {});

  @override
  void watch(Set<String> ids, {bool keepOpen = false}) {}
}

const _markdown = '{"type": "markdown", "content": "Dune, 2021"}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the payload', () {
    test('JSON, YAML, one card and a cards map all give cards', () {
      expect(parsePopupCards('[$_markdown]'), hasLength(1));
      expect(parsePopupCards(_markdown).single['type'], 'markdown');
      expect(
        parsePopupCards('{"cards": [$_markdown, $_markdown]}'),
        hasLength(2),
      );
      final yaml = parsePopupCards(
        '- type: picture\n  image: https://x/poster.jpg\n- type: markdown\n  content: |\n    # Dune\n    2021\n',
      );
      expect(yaml.map((c) => c['type']), ['picture', 'markdown']);
      expect(yaml.last['content'], '# Dune\n2021\n');
    });

    test('a stack, and one stack inside it, are cards', () {
      final cards = parsePopupCards(
        '[{"type": "horizontal-stack", "cards": [$_markdown, '
        '{"type": "vertical-stack", "cards": [$_markdown, $_markdown]}]}]',
      );
      expect(cards.single['type'], 'horizontal-stack');
    });

    test('anything else is refused', () {
      void refused(String text) => expect(
        () => parsePopupCards(text),
        throwsFormatException,
        reason: text,
      );
      refused('');
      refused('[]');
      refused('42');
      refused('just words: [');
      refused('[{"type": "no-such-card"}]');
      refused('[{"content": "no type"}]');
      refused('["markdown"]');
      // A stack of stacks of stacks, an empty stack, a bad card in one.
      refused(
        '[{"type": "horizontal-stack", "cards": [{"type": "vertical-stack", '
        '"cards": [{"type": "vertical-stack", "cards": [$_markdown]}]}]}]',
      );
      refused('[{"type": "vertical-stack", "cards": []}]');
      refused(
        '[{"type": "vertical-stack", "cards": [{"type": "no-such-card"}]}]',
      );
      refused('[${List.filled(maxPopupCards + 1, _markdown).join(',')}]');
      refused('[$_markdown]${' ' * maxPopupBytes}');
      // A small text whose aliases expand into millions of nodes.
      refused(
        'a: &a [x, x, x, x, x, x, x, x, x, x]\n'
        'b: &b [*a, *a, *a, *a, *a, *a, *a, *a, *a, *a]\n'
        'c: &c [*b, *b, *b, *b, *b, *b, *b, *b, *b, *b]\n'
        'd: [*c, *c, *c, *c, *c, *c, *c, *c, *c, *c]',
      );
      // YAML that would build an object is plain data or nothing.
      refused('- !!python/object:os.system x');
    });

    test('size and timeout', () {
      expect(popupSizeOf(null), 'medium');
      expect(popupSizeOf(' Large '), 'large');
      expect(popupSizeOf('huge'), isNull);
      expect(popupPositionOf(''), 'top_right');
      expect(popupPositionOf('Bottom-Right'), 'bottom_right');
      expect(popupPositionOf('center'), 'center');
      expect(popupPositionOf('left'), isNull);
      expect(popupTimeoutOf(null), isNull);
      expect(popupTimeoutOf(0), isNull);
      expect(popupTimeoutOf(-1), isNull);
      expect(popupTimeoutOf('20'), const Duration(seconds: 20));
      expect(() => popupTimeoutOf(maxPopupTimeout + 1), throwsFormatException);
    });
  });

  test('a ks://popup link names a dashboard and a view', () {
    expect(kioskLinkAction('ks://popup/movie'), {
      'type': 'native_popup',
      'dashboard': 'movie',
    });
    expect(kioskLinkAction('ks://popup/Movie/Cast'), {
      'type': 'native_popup',
      'dashboard': 'movie',
      'view': 'cast',
    });
    expect(kioskLinkAction('ks://popup'), isNull);
    expect(kioskLinkAction('ks://popup/a/b/c'), isNull);
  });

  group('the manager', () {
    late Directory dir;
    late NativeDashboardManager manager;
    late CommandRegistry commands;
    late EventBus bus;
    late List<bool> lit;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('popup');
      final log = Logger();
      bus = EventBus();
      lit = [];
      bus.on<PopupChanged>().listen((e) => lit.add(e.showing));
      commands = CommandRegistry(log);
      manager = NativeDashboardManager(
        bus,
        commands,
        log,
        baseUrl: () => '',
        token: () => '',
        language: () => 'en',
        directory: () async => dir,
        socket: _Socket(log),
      );
      await manager.init();
      await manager.put({
        'schema': 1,
        'id': 'movie',
        'path': 'movie',
        'title': 'Movie',
        'views': [
          {
            'path': 'main',
            'sections': [
              {
                'cards': [
                  {'type': 'markdown', 'content': 'Dune'},
                  {'type': 'markdown', 'content': 'Arrakis'},
                ],
              },
            ],
          },
        ],
      });
    });

    tearDown(() async {
      await manager.dispose();
      await dir.delete(recursive: true);
    });

    Future<CommandResult> show(Map<String, Object?> p) =>
        commands.execute('showPopup', p);

    test('cards open a popup, and closePopup takes it down', () async {
      final r = await show({
        'cards': '[$_markdown]',
        'title': 'Dune',
        'size': 'large',
        'position': 'bottom_right',
      });
      expect(r.ok, isTrue, reason: r.error);
      expect(manager.popup.value!.position, 'bottom_right');
      final popup = manager.popup.value!;
      expect(popup.cards.single.type, 'markdown');
      expect(popup.title, 'Dune');
      expect(popup.size, 'large');
      await Future<void>.delayed(Duration.zero);
      expect(lit, [true]);
      await commands.execute('closePopup', const {});
      expect(manager.popup.value, isNull);
      await commands.execute('closePopup', const {});
      await Future<void>.delayed(Duration.zero);
      // Closing what is not up announces nothing more.
      expect(lit, [true, false]);
    });

    test('a stored dashboard opens as its view\'s cards', () async {
      expect((await show({'dashboard': 'Movie', 'view': 'main'})).ok, isTrue);
      expect(manager.popup.value!.cards, hasLength(2));
      expect((await show({'dashboard': 'nope'})).error, 'no such dashboard');
    });

    test('a new popup replaces the old one', () async {
      await show({'cards': '[$_markdown]', 'title': 'First'});
      final first = manager.popup.value!.id;
      await show({'cards': '[$_markdown]', 'title': 'Second'});
      expect(manager.popup.value!.title, 'Second');
      expect(manager.popup.value!.id, isNot(first));
    });

    test('bad input leaves the popup that was up alone', () async {
      await show({'cards': '[$_markdown]', 'title': 'Keep'});
      for (final bad in [
        {'cards': '[{"type":"nope"}]'},
        {'cards': '[$_markdown]', 'size': 'huge'},
        {'cards': '[$_markdown]', 'position': 'middle'},
        {'cards': '[$_markdown]', 'timeout': 99999},
        {'cards': '[$_markdown]', 'title': 'x' * (maxPopupTitle + 1)},
        <String, Object?>{},
      ]) {
        expect((await show(bad)).ok, isFalse, reason: '$bad');
      }
      expect(manager.popup.value!.title, 'Keep');
    });

    test('the timeout closes it, and never the popup that replaced it', () {
      fakeAsync((async) {
        show({'cards': '[$_markdown]', 'timeout': 10});
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 9));
        expect(manager.popup.value, isNotNull);
        // A new one, longer, before the first runs out.
        show({'cards': '[$_markdown]', 'timeout': 30});
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 5));
        expect(manager.popup.value, isNotNull);
        async.elapse(const Duration(seconds: 25));
        expect(manager.popup.value, isNull);
        // No timeout, no timer.
        show({'cards': '[$_markdown]'});
        async.flushMicrotasks();
        async.elapse(const Duration(hours: 2));
        expect(manager.popup.value, isNotNull);
      });
    });

    test('it goes with the voice session only when asked', () async {
      await show({'cards': '[$_markdown]', 'close_on_voice_end': true});
      bus.publish(const VoiceInteractionChanged(active: true));
      await Future<void>.delayed(Duration.zero);
      expect(manager.popup.value, isNotNull);
      bus.publish(const VoiceInteractionChanged(active: false));
      await Future<void>.delayed(Duration.zero);
      expect(manager.popup.value, isNull);
      await show({'cards': '[$_markdown]'});
      bus.publish(const VoiceInteractionChanged(active: false));
      await Future<void>.delayed(Duration.zero);
      expect(manager.popup.value, isNotNull);
    });

    testWidgets(
      'it draws over the screen and closes on a tap outside or the X',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.white),
                DashboardUiScale(
                  manager: manager,
                  child: AnswerPopupLayer(manager: manager),
                ),
              ],
            ),
          ),
        );
        expect(find.text('Where is Socks'), findsNothing);
        manager.showPopup(
          title: 'Where is Socks',
          cards: [
            {
              'type': 'vertical-stack',
              'cards': [
                {'type': 'markdown', 'content': 'Socks is in the Great Room'},
                {'type': 'heading', 'heading': 'On the couch'},
              ],
            },
            {
              'type': 'floor-plan',
              'entities': ['sensor.socks_area_stable'],
              'rooms': {
                'great_room': [
                  [0, 0],
                  [1, 0],
                  [1, 1],
                ],
              },
            },
          ],
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Where is Socks'), findsOneWidget);
        // In the top right corner by default, a third of the width at most.
        // The dialog's panel: the one Material clipped to its round frame.
        final frame = find.byWidgetPredicate(
          (w) =>
              w is Material &&
              w.shape is RoundedRectangleBorder &&
              w.clipBehavior == Clip.antiAlias,
        );
        final panel = tester.getRect(frame.first);
        expect(panel.width, lessThanOrEqualTo(1920 * .35));
        expect(panel.right, 1920 - 16);
        expect(panel.top, 16);
        expect(find.byType(FloorPlanCard), findsOneWidget);
        expect(find.byType(StackCard), findsOneWidget);
        expect(find.textContaining('On the couch'), findsOneWidget);
        // The scrim closes it...
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
        expect(manager.popup.value, isNull);
        expect(find.text('Where is Socks'), findsNothing);
        // ...and so does the X. A bottom right popup grows up from the
        // bottom.
        manager.showPopup(
          position: 'bottom_right',
          cards: [
            {'type': 'markdown', 'content': 'Hi'},
          ],
        );
        await tester.pumpAndSettle();
        final low = tester.getRect(frame.first);
        expect(low.bottom, 1080 - 16);
        expect(low.right, 1920 - 16);
        expect(low.height, lessThan(1080 / 2));
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(manager.popup.value, isNull);
      },
    );

    testWidgets('the rooms painter draws lit and unlit rooms', (tester) async {
      await tester.pumpWidget(
        CustomPaint(
          size: const Size(200, 100),
          painter: FloorRoomsPainter(
            rooms: parseFloorRooms({
              'a': [
                [0, 0],
                [.5, 0],
                [.5, 1],
              ],
            }),
            lit: const {'a'},
            color: Colors.red,
            outline: Colors.grey,
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    test('edit mode refuses it', () async {
      expect(manager.edit('movie'), isTrue);
      final r = await show({'cards': '[$_markdown]'});
      expect(r.ok, isFalse);
      expect(r.error, startsWith('kiosk_editing'));
      expect(manager.popup.value, isNull);
    });
  });

  group('the ESPHome actions', () {
    late CommandRegistry commands;
    late EspEntitySurface surface;
    late List<(String, Map<String, Object?>)> ran;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final log = Logger();
      final bus = EventBus();
      commands = CommandRegistry(log);
      final settings = SettingsManager(bus, commands, log);
      await settings.init();
      surface = EspEntitySurface(bus, commands, log, settings);
      ran = [];
      for (final name in ['showPopup', 'closePopup']) {
        commands.register(
          Command(
            name: name,
            description: 'stub',
            handler: (p) async {
              ran.add((name, p));
              return const CommandResult.ok();
            },
          ),
        );
      }
    });

    Map<String, Object?> args(Map<String, Object?> given) => {
      'cards': '',
      'dashboard': '',
      'view': '',
      'title': '',
      'timeout': 0,
      'size': '',
      'position': '',
      'close_on_voice_end': false,
      ...given,
    };

    test('they are declared in a fixed order', () {
      final services = surface.buildServices();
      final popup = services.singleWhere((s) => s['name'] == 'popup');
      expect(
        [for (final a in popup['args']! as List) (a as Map)['name']],
        [
          'cards',
          'dashboard',
          'view',
          'title',
          'timeout',
          'size',
          'position',
          'close_on_voice_end',
        ],
      );
      expect(services.any((s) => s['name'] == 'popup_close'), isTrue);
    });

    test('a good payload reaches the command, parsed', () async {
      await surface.handleService(
        'popup',
        args({
          'cards': '- type: markdown\n  content: hi',
          'title': ' Hi ',
          'timeout': 20,
          'size': 'small',
        }),
      );
      final (name, p) = ran.single;
      expect(name, 'showPopup');
      expect((p['cards']! as List).single, {
        'type': 'markdown',
        'content': 'hi',
      });
      expect(p['title'], 'Hi');
      expect(p['timeout'], 20);
      await surface.handleService(
        'popup',
        args({'dashboard': 'Movie', 'view': 'cast'}),
      );
      expect(ran.last.$2['dashboard'], 'movie');
      expect(ran.last.$2['view'], 'cast');
      await surface.handleService('popup_close', const {});
      expect(ran.last.$1, 'closePopup');
    });

    test('a bad one is refused before anything runs', () async {
      for (final bad in [
        args({}),
        args({'cards': '[{"type": "nope"}]'}),
        args({'cards': '{not json or yaml: ['}),
        args({'cards': '[${List.filled(13, _markdown).join(',')}]'}),
        args({'dashboard': '../etc/passwd'}),
        args({'dashboard': 'movie', 'view': 'A B'}),
        args({'dashboard': 'movie', 'size': 'huge'}),
        args({'dashboard': 'movie', 'position': 'left'}),
        args({'dashboard': 'movie', 'timeout': 100000}),
        args({'dashboard': 'movie', 'title': 'x' * 300}),
      ]) {
        await expectLater(
          surface.handleService('popup', bad),
          throwsStateError,
          reason: '$bad',
        );
      }
      expect(ran, isEmpty);
    });
  });
}

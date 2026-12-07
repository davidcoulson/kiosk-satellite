import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/managers/native_dashboards/dashboard_share.dart';
import 'package:kiosk_satellite/managers/native_dashboards/entity_store.dart';
import 'package:kiosk_satellite/managers/native_dashboards/light_studio.dart';

EntityState light(
  String id,
  String state, [
  Map<String, Object?> a = const {},
]) => EntityState(entityId: id, state: state, attributes: a);

const ctAttrs = {
  'supported_color_modes': ['color_temp'],
  'color_mode': 'color_temp',
  'brightness': 204,
  'color_temp_kelvin': 4000,
};
const rgbFx = {
  'supported_color_modes': ['hs'],
  'color_mode': 'hs',
  'effect_list': ['None', 'Candle'],
  'hs_color': [2, 95],
  'brightness': 230,
};

void main() {
  test('names', () {
    expect(hueName(23), 'Orange');
    expect(hueName(355), 'Red');
    expect(hueName(230), 'Blue');
    expect(kelvinName(2200), 'Candle');
    expect(partLabels(['Office Center Lights', 'Office Accent Lights']), [
      'Center',
      'Accent',
    ]);
  });

  test('caps: off counts as no effect', () {
    expect(
      LightCaps.of({
        'effect_list': ['off'],
      }).fx,
      isFalse,
    );
    expect(LightCaps.of(rgbFx).fx, isTrue);
    expect(LightCaps.of(rgbFx).color, isTrue);
    expect(
      LightCaps.of({
        'supported_color_modes': ['onoff'],
      }).dim,
      isFalse,
    );
  });

  test('presets match within a little', () {
    final ct = light('light.a', 'on', ctAttrs);
    expect(presetMatches({'brightness': 80, 'kelvin': 4000}, ct), isTrue);
    expect(presetMatches({'brightness': 80, 'kelvin': 5000}, ct), isFalse);
    expect(
      presetMatches({
        'brightness': 80,
        'kelvin': 4000,
      }, light('light.a', 'off', ctAttrs)),
      isFalse,
    );
    final col = light('light.b', 'on', {
      ...rgbFx,
      'hs_color': [358, 95],
    });
    expect(
      presetMatches({
        'brightness': 90,
        'color': [2, 95],
      }, col),
      isTrue,
      reason: 'hue wraps around 360',
    );
  });

  test('default presets fit the light', () {
    final narrow = defaultPresets(
      const LightCaps(dim: true, ct: true, kmin: 3000, kmax: 4000),
    ).map((p) => p['kelvin']).whereType<int>().toList();
    expect(narrow.every((k) => k >= 3000), isTrue);
    expect(narrow.toSet().length, narrow.length);
    expect(defaultPresets(const LightCaps()), [
      {'name': 'On'},
    ]);
    expect(
      defaultPresets(const LightCaps(dim: true, color: true)).first['name'],
      'Bright',
    );
  });

  test('preset kind and data', () {
    final parts = [
      light('light.center', 'on', ctAttrs),
      light('light.accent', 'off', rgbFx),
    ];
    final own = partOwners(parts);
    expect(own, {
      'ct': 'light.center',
      'color': 'light.accent',
      'fx': 'light.accent',
    });
    EntityState? of(String id) => parts.firstWhere((s) => s.entityId == id);
    expect(presetKind({'effect': 'Candle'}, own, of), 'fx');
    expect(presetKind({'effect': 'Nope'}, own, of), isNull);
    expect(presetKind({'kelvin': 3000}, own, of), 'ct');
    final running = light('light.x', 'on', {
      ...rgbFx,
      'effect_list': ['off', 'Candle'],
      'effect': 'Candle',
    });
    expect(stopEffect(running), {'effect': 'off'});
    final data = presetData(
      {'brightness': 40, 'kelvin': 9000},
      'ct',
      const LightCaps(ct: true, kmin: 2000, kmax: 6535),
      stopEffect(running),
    );
    expect(data, {
      'effect': 'off',
      'brightness_pct': 40,
      'color_temp_kelvin': 6535,
    });
  });

  test('warmth suggestion by hour', () {
    const c = LightCaps(ct: true, kmin: 2700, kmax: 6500);
    expect(recommendedKelvin(3, c), 2700);
    expect(recommendedKelvin(12, c), 5000);
    expect(recommendedKelvin(18, c), 3500);
  });

  test('us-holiday and birthdays', () {
    // Thanksgiving 2026 is 26 November.
    expect(holidayTheme(DateTime(2026, 11, 26)), 'thanksgiving');
    expect(holidayTheme(DateTime(2026, 11, 27)), 'christmas');
    expect(holidayTheme(DateTime(2026, 12, 25)), 'christmas');
    expect(holidayTheme(DateTime(2026, 12, 26)), 'winter');
    expect(holidayTheme(DateTime(2026, 12, 31)), 'newyear');
    expect(holidayTheme(DateTime(2027, 1, 1)), 'newyear');
    expect(holidayTheme(DateTime(2027, 2, 28)), 'winter');
    expect(holidayTheme(DateTime(2027, 3, 1)), isNull);
    // 2025: 1 November is a Saturday, Thanksgiving the 27th.
    expect(holidayTheme(DateTime(2025, 11, 27)), 'thanksgiving');
    expect(holidayTheme(DateTime(2025, 11, 28)), 'christmas');

    final june = DateTime(2026, 6, 15);
    expect(themeFor({'theme': 'us-holiday'}, june, dark: true), 'midnight');
    expect(themeFor({'theme': 'auto'}, june, dark: false), 'paper');
    expect(themeFor({}, june, dark: false), 'skin');
    expect(themeFor({'theme': 'nonsense'}, june, dark: false), 'skin');
    expect(
      themeFor(
        {
          'theme': 'ocean',
          'birthdays': ['06-15'],
        },
        june,
        dark: false,
      ),
      'birthday',
    );
  });

  group('two parts of one bulb', () {
    final center = light('light.center', 'on', ctAttrs);
    final accent = light('light.accent', 'off', rgbFx);

    test('the lit part shows, else the last used', () {
      expect(activePart([center, accent], null).entityId, 'light.center');
      final allOff = [light('light.center', 'off', ctAttrs), accent];
      expect(activePart(allOff, 'light.accent').entityId, 'light.accent');
      final gone = [
        light('light.center', 'unavailable', ctAttrs),
        light('light.accent', 'off', rgbFx),
      ];
      expect(activePart(gone, 'light.center').entityId, 'light.accent');
    });

    test('moving keeps the brightness and turns the lit part off', () {
      final plan = switchPlan(
        parts: [center, accent],
        id: 'light.accent',
        data: {
          'hs_color': [120, 100],
        },
        pct: 60,
      )!;
      expect(plan.on, {
        'hs_color': [120, 100],
        'brightness_pct': 60,
      });
      expect(plan.off, ['light.center']);
      expect(plan.lit, ['light.center']);
    });

    test('a part on its way is turned off too', () {
      final plan = switchPlan(
        parts: [center, accent],
        id: 'light.center',
        data: const {},
        pct: 50,
        pending: 'light.accent',
      )!;
      expect(plan.off, ['light.accent']);
    });

    test('an unavailable part gets nothing', () {
      expect(
        switchPlan(
          parts: [center, light('light.accent', 'unavailable', rgbFx)],
          id: 'light.accent',
          data: const {},
          pct: 50,
        ),
        isNull,
      );
    });

    test('a switch while nothing is lit yet sends no zero level', () {
      final plan = switchPlan(
        parts: [
          light('light.center', 'off', ctAttrs),
          light('light.accent', 'off', rgbFx),
        ],
        id: 'light.center',
        data: {'color_temp_kelvin': 3000},
        pct: 0,
        pending: 'light.accent',
      )!;
      expect(plan.off, ['light.accent']);
      expect(plan.on, {'color_temp_kelvin': 3000});
    });

    test('an on/off part is never sent a level', () {
      final plug = light('light.plug', 'off', {
        'supported_color_modes': ['onoff'],
      });
      final plan = switchPlan(
        parts: [center, plug],
        id: 'light.plug',
        data: {'brightness_pct': 40},
        pct: 50,
      )!;
      expect(plan.on.containsKey('brightness_pct'), isFalse);
    });
  });

  test('presets and favorites round trip through the editor text', () {
    const presets = [
      {'name': 'Focus', 'brightness': 100, 'kelvin': 5000},
      {
        'name': 'Sunset',
        'brightness': 90,
        'color': [23, 95],
      },
      {'name': 'Candle', 'brightness': 40, 'effect': 'Candle Flicker'},
      {'name': 'On'},
    ];
    final text = presetsText(presets);
    expect(text.split('\n').first, 'Focus | 100% | 5000 K');
    expect(text.split('\n')[1], 'Sunset | 90% | 23/95');
    expect(parsePresets(text), presets);
    expect(parsePresets('\n | 50%\nNight|10 %|2200k'), [
      {'name': 'Night', 'brightness': 10, 'kelvin': 2200},
    ]);

    const favorites = [
      {
        'name': 'Jazz',
        'media_content_id': 'library://playlist/12',
        'media_content_type': 'playlist',
      },
      {'name': 'Radio', 'media_content_id': 'radio://1'},
    ];
    expect(parseFavorites(favoritesText(favorites)), favorites);
    expect(parseFavorites('No id |'), isEmpty);
    expect(parseBirthdays('06-15, 13-01, 11-02 and 02-30'), [
      '06-15',
      '11-02',
      '02-30',
    ]);
  });

  test(
    'a shared dashboard keeps the parts as slots and leaves birthdays home',
    () {
      final file = exportDashboard(
        {
          'schema': 1,
          'id': 'd',
          'path': 'd',
          'title': 'D',
          'views': [
            {
              'path': 'v',
              'sections': [
                {
                  'cards': [
                    {
                      'type': 'light-studio',
                      'entity': 'light.center',
                      'entities': ['light.accent'],
                      'birthdays': ['06-15'],
                    },
                  ],
                },
              ],
            },
          ],
          'docks': <Object?>[],
        },
        entityIds: false,
        appVersion: '2026.12.3',
        kinds: const {},
      );
      final d = file['dashboard'] as Map;
      final card =
          ((((d['views'] as List).single as Map)['sections'] as List).single
                  as Map)['cards']
              .single;
      expect(card['birthdays'], isNull);
      expect(card['entity'], startsWith('@e'));
      expect((card['entities'] as List).single, startsWith('@e'));
      expect((d['slots'] as Map).length, 2);
    },
  );
}

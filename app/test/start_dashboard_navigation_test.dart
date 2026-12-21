import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/app_container.dart';
import 'package:kiosk_satellite/managers/home_assistant/custom_pages.dart';
import 'package:kiosk_satellite/ui/dashboard_view_picker.dart';
import 'package:kiosk_satellite/ui/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The start-dashboard picker is gone (Compass picks a view on each tile of
/// its layout); neither Navigation nor Home Assistant shows a Default
/// dashboard row.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppContainer> open(
    WidgetTester tester, {
    String style = 'classic',
    bool connected = true,
  }) async {
    SharedPreferences.setMockInitialValues({
      'ks.ha.url': 'http://ha.local:8123',
      'ks.ha.token': 'token',
      'ks.nav.style': style,
    });
    final container = AppContainer();
    await container.settings.init();
    container.homeAssistant.connectionOk.value = connected;
    tester.view.physicalSize = const Size(500, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: SettingsScreen(container: container)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return container;
  }

  Future<void> tab(WidgetTester tester, String title) async {
    await tester.tap(find.text(title).first);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  testWidgets('Compass hides the Default dashboard', (tester) async {
    await open(tester, style: 'compass');
    await tab(tester, 'Navigation');
    expect(find.text('Default dashboard'), findsNothing);
  });

  testWidgets('the row waits for a working Home Assistant connection', (
    tester,
  ) async {
    await open(tester, connected: false);
    await tab(tester, 'Navigation');
    expect(find.text('Default dashboard'), findsNothing);
  });

  testWidgets('Home Assistant no longer carries the Default dashboard', (
    tester,
  ) async {
    await open(tester);
    await tab(tester, 'Home Assistant');
    expect(find.text('Default dashboard'), findsNothing);
    expect(find.text('Custom Pages'), findsWidgets);
  });

  test('a native dashboard link is its own navigation path', () {
    expect(
      dashboardPathOfUrl('ks://dashboard/office/main/', 'http://ha.local:8123'),
      'ks://dashboard/office/main',
    );
    expect(
      viewPathUrl('http://ha.local:8123', 'ks://dashboard/office/main'),
      'ks://dashboard/office/main',
    );
    expect(
      viewPathUrl('http://ha.local:8123', 'lovelace/0'),
      'http://ha.local:8123/lovelace/0',
    );
  });
}

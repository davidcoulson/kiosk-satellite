import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/core/command_registry.dart';
import 'package:kiosk_satellite/core/event_bus.dart';
import 'package:kiosk_satellite/core/logging.dart';
import 'package:kiosk_satellite/managers/settings/definitions.dart' as defs;
import 'package:kiosk_satellite/managers/settings/settings_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A fleet push or a backup brings a provider's key and its model in one
/// batch. The model list comes from the provider only after the key works,
/// so the model must not be checked against a list that is not there yet:
/// it was dropped, and the follower still reported the push as applied.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a model the catalog does not list yet is kept on import', () async {
    SharedPreferences.setMockInitialValues({});
    final log = Logger();
    final settings = SettingsManager(EventBus(), CommandRegistry(log), log);
    await settings.init();
    final applied = await settings.import({
      defs.voiceRealtimeOpenAiModel.key: 'gpt-realtime-2.1',
      defs.voiceRealtimeOpenAiVoice.key: 'marin',
    }, source: 'fleet');
    expect(applied, 2);
    expect(settings.get(defs.voiceRealtimeOpenAiModel), 'gpt-realtime-2.1');
    // Every other select still takes only what it offers.
    expect(await settings.import({defs.voiceRuntime.key: 'nowhere'}), 0);
  });
}

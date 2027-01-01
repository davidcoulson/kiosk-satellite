import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/managers/kiosk/kiosk_link.dart';

void main() {
  group('popupLinkTarget', () {
    test('names a popup and the dashboard that holds it', () {
      expect(
        popupLinkTarget('ks://dashboard/weather#forecast'),
        'weather#forecast',
      );
      expect(popupLinkTarget(' KS:dashboard/weather/#Rain '), 'weather#Rain');
      // Refused when it opens, with the reason.
      expect(popupLinkTarget('ks://dashboard/weather#'), 'weather#');
      expect(popupLinkTarget('ks://dashboard/a/b#c'), 'a/b#c');
    });

    test('leaves every other link alone', () {
      for (final url in [
        '#forecast',
        'ks://dashboard/weather',
        'ks://calendar#x',
        'https://example.com/dashboard/weather#forecast',
      ]) {
        expect(popupLinkTarget(url), isNull, reason: url);
      }
    });

    test('is no action of its own, so nothing else takes one', () {
      expect(kioskLinkAction('ks://dashboard/weather#forecast'), isNull);
    });
  });

  group('kioskLinkAction', () {
    test('names the kiosk features a gesture can', () {
      expect(kioskLinkAction('ks://apps'), {'type': 'app_launcher'});
      expect(kioskLinkAction('ks://launcher'), {'type': 'app_launcher'});
      expect(kioskLinkAction('ks://now-playing'), {'type': 'now_playing'});
      expect(kioskLinkAction('ks://player'), {'type': 'sendspin_player'});
      expect(kioskLinkAction('ks://music-assistant'), {
        'type': 'music_assistant',
      });
      expect(kioskLinkAction('ks://screensaver'), {'type': 'screensaver'});
      expect(kioskLinkAction('ks://screensaver/stop'), {
        'type': 'screensaver_stop',
      });
      expect(kioskLinkAction('ks://intercom'), {'type': 'intercom_open'});
      expect(kioskLinkAction('ks://hold'), {'type': 'hold_mode'});
      expect(kioskLinkAction('ks://ha-kiosk'), {'type': 'ha_kiosk'});
      expect(kioskLinkAction('ks://android-settings'), {
        'type': 'android_settings',
      });
      expect(kioskLinkAction('ks://alarms'), {'type': 'alarms'});
      expect(kioskLinkAction('ks://alarms/next'), {'type': 'alarm_next'});
      expect(kioskLinkAction('ks://calendar'), {'type': 'calendar'});
      expect(kioskLinkAction('ks://calendar/month'), {
        'type': 'calendar',
        'view': 'month',
      });
      expect(kioskLinkAction('ks://calendar/year'), isNull);
      expect(kioskLinkAction('ks://music-library'), {'type': 'music_library'});
      expect(kioskLinkAction('ks://music-library/albums'), isNull);
      expect(kioskLinkAction('ks://voice'), {'type': 'voice_wake'});
      expect(kioskLinkAction('ks://voice/stop'), {'type': 'voice_stop'});
      expect(kioskLinkAction('ks://voice/mute'), {'type': 'voice_mute'});
      expect(kioskLinkAction('ks://voice/unmute'), isNull);
    });

    test('camera links pick a view, the default view or close', () {
      expect(kioskLinkAction('ks://camera'), {
        'type': 'camera_view',
        'mode': 'show',
        'viewId': '',
      });
      expect(kioskLinkAction('ks://camera/front-door'), {
        'type': 'camera_view',
        'mode': 'show',
        'viewId': 'front-door',
      });
      expect(kioskLinkAction('ks://camera/close'), {
        'type': 'camera_view',
        'mode': 'hide',
      });
    });

    test('an intercom link with a kiosk id calls that kiosk', () {
      expect(kioskLinkAction('ks://intercom/kitchen'), {
        'type': 'intercom_call',
        'kioskId': 'kitchen',
      });
    });

    test('an intercom link ending in /video places a video call', () {
      expect(kioskLinkAction('ks://intercom/kitchen/video'), {
        'type': 'intercom_video_call',
        'kioskId': 'kitchen',
      });
      expect(kioskLinkAction('ks://intercom/Kiosk-A/Video/'), {
        'type': 'intercom_video_call',
        'kioskId': 'Kiosk-A',
      });
      expect(kioskLinkAction('ks://intercom/kitchen/voice'), isNull);
      expect(kioskLinkAction('ks://intercom/kitchen/video/x'), isNull);
      expect(kioskLinkAction('ks://intercom//video'), isNull);
    });

    test('a plugin link runs that plugin action', () {
      expect(kioskLinkAction('ks://plugin/reolink-doorbell/showCamera'), {
        'type': 'plugin_action',
        'pluginId': 'reolink-doorbell',
        'command': 'showCamera',
      });
      expect(kioskLinkAction('KS://Plugin/hello-world/showWindow/'), {
        'type': 'plugin_action',
        'pluginId': 'hello-world',
        'command': 'showWindow',
      });
      expect(kioskLinkAction('ks://plugin'), isNull);
      expect(kioskLinkAction('ks://plugin/hello-world'), isNull);
      expect(kioskLinkAction('ks://plugin//showWindow'), isNull);
    });

    test('a plugin link passes the parts after the action as args', () {
      expect(
        kioskLinkAction('ks://plugin/reolink-doorbell/showCamera/Front%20Door'),
        {
          'type': 'plugin_action',
          'pluginId': 'reolink-doorbell',
          'command': 'showCamera',
          'args': ['Front Door'],
        },
      );
      expect(kioskLinkAction('ks://plugin/demo/run/a/b/'), {
        'type': 'plugin_action',
        'pluginId': 'demo',
        'command': 'run',
        'args': ['a', 'b'],
      });
      expect(kioskLinkAction('ks://plugin/demo/run/a//b'), isNull);
      final nine = List.filled(9, 'x').join('/');
      expect(kioskLinkAction('ks://plugin/demo/run/$nine'), isNull);
      expect(kioskLinkAction('ks://plugin/demo/run/${'x' * 257}'), isNull);
      expect(
        kioskLinkAction(
          'ks://plugin/demo/run/${List.filled(8, 'x').join('/')}',
        ),
        isNotNull,
      );
    });

    test('tolerates the hostless form, a trailing slash and space', () {
      expect(kioskLinkAction('ks:apps'), {'type': 'app_launcher'});
      expect(kioskLinkAction(' ks://apps/ '), {'type': 'app_launcher'});
      expect(kioskLinkAction('KS://Apps'), {'type': 'app_launcher'});
    });

    test('keeps the case of an id and decodes it', () {
      expect(
        kioskLinkAction('ks://camera/Front%20Door')!['viewId'],
        'Front Door',
      );
      expect(kioskLinkAction('ks://intercom/Kiosk-A')!['kioskId'], 'Kiosk-A');
    });

    test('opens a native dashboard, on a view when the link names one', () {
      expect(kioskLinkAction('ks://dashboard/home'), {
        'type': 'native_dashboard',
        'path': 'home',
      });
      expect(kioskLinkAction('ks://dashboard/Home/Cameras/'), {
        'type': 'native_dashboard',
        'path': 'home',
        'view': 'cameras',
      });
      expect(kioskLinkAction('ks://dashboard'), isNull);
      expect(kioskLinkAction('ks://dashboard/home/cameras/extra'), isNull);
    });

    test('leaves other schemes alone', () {
      expect(kioskLinkAction('https://home.example/lovelace'), isNull);
      expect(kioskLinkAction('app://com.android.deskclock'), isNull);
      expect(kioskLinkAction('intent://scan/#Intent;end'), isNull);
      expect(kioskLinkAction(''), isNull);
    });

    test('refuses what the scheme does not offer', () {
      expect(kioskLinkAction('ks://'), isNull);
      expect(kioskLinkAction('ks://exit'), isNull);
      expect(kioskLinkAction('ks://restart'), isNull);
      expect(kioskLinkAction('ks://settings'), isNull);
      expect(kioskLinkAction('ks://apps/extra'), isNull);
      expect(kioskLinkAction('ks://alarms/new'), isNull);
      expect(kioskLinkAction('ks://screensaver/pause'), isNull);
      expect(kioskLinkAction('ks://camera/a/b'), isNull);
      expect(kioskLinkAction('ks://apps?x=1'), isNull);
      expect(kioskLinkAction('ks://apps#top'), isNull);
      expect(kioskLinkAction('ks://camera/%E0%A4%A'), isNull);
    });
  });

  group('T-40 theater links', () {
    test('ks://theater toggles, and on, off and peek name themselves', () {
      expect(kioskLinkAction('ks://theater'), {'type': 'theater_toggle'});
      expect(kioskLinkAction('ks://theater/on'), {'type': 'theater_on'});
      expect(kioskLinkAction('ks://theater/off'), {'type': 'theater_off'});
      expect(kioskLinkAction('ks://theater/peek'), {'type': 'theater_peek'});
    });

    test('the hostless form and a trailing slash parse too', () {
      expect(kioskLinkAction('ks:theater'), {'type': 'theater_toggle'});
      expect(kioskLinkAction('ks:theater/on/'), {'type': 'theater_on'});
    });

    test('an unknown subpath is no action', () {
      expect(kioskLinkAction('ks://theater/dance'), isNull);
      expect(kioskLinkAction('ks://theater/on/now'), isNull);
    });
  });

  group('dashboardNavigationAllowed', () {
    final ha = Uri.parse('http://ha.local:8123/lovelace/0');
    bool trusted(Uri u) => u.host == 'ha.local' && u.port == 8123;
    bool go(String url, {bool main = true, bool page = true}) =>
        dashboardNavigationAllowed(
          Uri.parse(url),
          mainFrame: main,
          pageTrusted: page,
          trustedOrigin: trusted,
        );

    test('kiosk and app links only from the dashboard page itself', () {
      expect(go('ks://apps'), isTrue);
      expect(go('app://com.example.clock'), isTrue);
      // An iframe in the dashboard: an ad, a third-party card.
      expect(go('ks://android-settings', main: false), isFalse);
      expect(go('app://com.android.settings', main: false), isFalse);
      // The main frame, but showing a page that is not configured.
      expect(go('ks://ha-kiosk', page: false), isFalse);
    });

    test('the main frame shows web pages only', () {
      expect(go(ha.toString()), isTrue);
      expect(go('https://example.com/'), isTrue);
      expect(go('about:blank'), isTrue);
      expect(go('data:text/html,<script>x</script>'), isFalse);
      expect(go('file:///sdcard/page.html'), isFalse);
      expect(go('javascript:alert(1)'), isFalse);
      expect(go('intent://x#Intent;end'), isFalse);
      expect(go('blob:http://ha.local:8123/1234'), isTrue);
      expect(go('blob:https://evil.example/1234'), isFalse);
    });

    test('sub-frames load as they always have', () {
      expect(go('data:text/html,hi', main: false), isTrue);
      expect(go('https://example.com/', main: false, page: false), isTrue);
    });
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/command_registry.dart';
import '../../core/events.dart';
import '../../core/manager.dart';
import '../audio/mic_hub.dart';
import 'page_ha_socket.dart';
import 'user_script.dart';

/// The `window.kioskSatellite` bridge (see docs/js-api.md).
///
/// Page → app: the injected user script forwards method calls to the
/// `ksApi` JavaScript handler; every method resolves through the
/// [CommandRegistry], so the JS API automatically exposes exactly what the
/// remote API exposes.
///
/// App → page: bus events with a [AppEvent.wireName] are dispatched into the
/// page as `kiosksatellite:<name>` CustomEvents.
class JsApiManager extends Manager {
  JsApiManager(super.bus, super.commands, super.log, this.appVersion);

  final String appVersion;

  @override
  String get name => 'js_api';

  InAppWebViewController? _controller;
  final _pageInteractions = <String>{};

  /// The managed Home Assistant connection custom pages open through
  /// `kioskSatellite.ha` (see page_ha_socket.dart). Set by the composition
  /// root; without it the page hears `not_allowed`.
  PageHaSockets? get haSockets => _haSockets;
  set haSockets(PageHaSockets? value) {
    _haSockets?.dispose();
    _haSockets = value;
    value?.run = _controller == null ? null : _runInPage;
  }

  PageHaSockets? _haSockets;
  final _browserMicrophones = <String>{};

  /// The origins that may learn who Face Recognition sees at the kiosk
  /// (BrowserManager.faceRecognitionOrigins). Set by the composition root.
  /// Without it no page does.
  Set<String> Function()? faceRecognitionOrigins;

  /// Methods pages may call, mapped to registry command names. Anything not
  /// listed here is not reachable from page JS regardless of registry
  /// contents (pages are less trusted than the authenticated remote API).
  static const _exposedMethods = <String, String>{
    'setVoiceTimers': 'setVoiceTimers',
    'getVoiceChimeDurations': 'getVoiceChimeDurations',
    'setVoiceTimerAlert': 'setVoiceTimerAlert',
    'voiceTimerActionFailed': 'voiceTimerActionFailed',
    'getVoiceTimers': 'voiceTimers',
    'controlVoiceTimer': 'voiceTimerControl',
    'getTimers': 'timersStatus',
    'controlTimer': 'timerControl',
    'startTimer': 'timerStart',
    'getDeviceInfo': 'getDeviceInfo',
    'getTheme': 'getTheme',
    'getKioskState': 'getKioskState',
    'getBrightness': 'getBrightness',
    'setBrightness': 'setBrightness',
    'setTheaterMode': 'setTheaterMode',
    'getTheaterMode': 'getTheaterMode',
    'theaterPeek': 'theaterPeek',
    'screenOn': 'screenOn',
    'screenOff': 'screenOff',
    'isScreenOn': 'isScreenOn',
    'stopScreensaver': 'stopScreensaver',
    'pauseScreensaver': 'pauseScreensaver',
    'setInteractionActive': 'setInteractionActive',
    'getScreensaverSuppressed': 'getScreensaverSuppressed',
    'bringToFront': 'bringToFront',
    'getMotionEnabled': 'getMotionEnabled',
    'getFaceEnabled': 'getFaceEnabled',
    'getProximityEnabled': 'getProximityEnabled',
    'setWakeWordConfig': 'setWakeWordConfig',
    'setWakeWordActive': 'setWakeWordActive',
    'releaseWakeWord': 'releaseWakeWord',
    'setStopWordActive': 'setStopWordActive',
    'getWakeWordState': 'getWakeWordState',
    'startAudioStream': 'startAudioStream',
    'stopAudioStream': 'stopAudioStream',
    'pipelineRun': 'pipelineRun',
    'pipelineStop': 'pipelineStop',
    'pipelineOpenMic': 'pipelineOpenMic',
    'pipelineCloseMic': 'pipelineCloseMic',
    'pipelineSetMuted': 'pipelineSetMuted',
    'pipelineStartBuffering': 'pipelineStartBuffering',
    'pipelineStopBuffering': 'pipelineStopBuffering',
    'pipelineClearBuffer': 'pipelineClearBuffer',
    'pipelineStartSending': 'pipelineStartSending',
    'pipelineStopSending': 'pipelineStopSending',
    'playSound': 'playSound',
    'prefetchSound': 'prefetchSound',
    'stopSound': 'stopSound',
    'setSoundVolume': 'setSoundVolume',
  };

  @override
  Future<void> init() async {
    // The page's generic "an interaction is running" signal. Voice Satellite
    // brackets voice turns, ringing timer alerts and media playback with it;
    // every ambient feature (view rotation, the screensaver) listens for the
    // resulting event and stands down. Registered here, on the bridge, because
    // it is an app-wide signal that belongs to no single feature — it used to
    // be smuggled through pauseScreensaver, which stays as a fallback for
    // older Voice Satellite versions.
    commands.register(
      Command(
        name: 'setInteractionActive',
        description:
            'Signal that a page interaction (voice turn, timer alert, media '
            'playback) started or ended; ambient features stand down while '
            'one is active',
        params: const {
          'active': 'true while the interaction runs',
          'reason':
              "what kind: 'voice', 'announcement', 'ask_question', "
              "'start_conversation', 'timer', 'media' (optional)",
        },
        handler: (p) async {
          _setPageInteraction(
            p['active'] == true,
            p['reason'] is String ? p['reason'] as String : '',
          );
          return const CommandResult.ok();
        },
      ),
    );
    bus.stream.listen((event) {
      final wireName = event.wireName;
      if (wireName != null) _dispatchToPage(wireName, event.toJson());
    });
    // Mic audio for the page. AudioChunk has no wireName (it must not reach
    // the remote admin feed), so it is dispatched here explicitly.
    bus.on<AudioChunk>().listen((e) => _dispatchToPage('audio', e.toJson()));
    // Native pipeline transport events, explicit for the same reason:
    // streaming intent-progress deltas and ~15/s mic levels have no
    // business on the remote admin WebSocket.
    bus.on<PipelineEvent>().listen(
      (e) => _dispatchToPage('pipeline', e.toJson()),
    );
    bus.on<PipelineClosed>().listen(
      (e) => _dispatchToPage('pipeline-closed', e.toJson()),
    );
    bus.on<PipelineMicLevel>().listen(
      (e) => _dispatchToPage('pipeline-level', e.toJson()),
    );
    // Who is at the kiosk, explicit like the pipeline: only Home
    // Assistant and custom pages hear it, and never the remote admin feed
    // through a wireName.
    bus.on<FaceRecognitionChanged>().listen(
      (e) =>
          _dispatchToPage('face-recognition', e.state, origins: _faceOrigins()),
    );
    // Where the face in view is, for pages that follow the person. The
    // same pages as Face Recognition, on or off: a position says someone
    // is there and where, which no other site loaded in the kiosk gets.
    bus.on<FacePositionChanged>().listen(
      (e) =>
          _dispatchToPage('face-position', e.toJson(), origins: _faceOrigins()),
    );
    bus.on<FaceArrivalReported>().listen((e) {
      final origins = _faceOrigins();
      _dispatchToPage('face-arrival', e.toJson(), origins: origins);
      _dispatchToPage('vision-arrival', {
        'event': e.type,
        'who': e.who,
      }, origins: origins);
    });
    // Vision Match and Voice Match with each person's Home Assistant
    // person and user and the match scores, to the same pages.
    bus.on<VisionMatchChanged>().listen(
      (e) => _dispatchToPage('vision-match', e.state, origins: _faceOrigins()),
    );
    bus.on<VoiceMatchChanged>().listen(
      (e) => _dispatchToPage('voice-match', e.state, origins: _faceOrigins()),
    );
  }

  /// The origins allowed to hear Face Recognition, empty without a source.
  Set<String> _faceOrigins() => faceRecognitionOrigins?.call() ?? const {};

  /// The script the UI layer injects at document start.
  UserScript buildUserScript(String os) => UserScript(
    source: buildKioskSatelliteScript(version: appVersion, os: os),
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
  );

  /// Called by the UI layer from onWebViewCreated.
  void attach(InAppWebViewController controller) {
    detach();
    _controller = controller;
    _haSockets?.run = _runInPage;
    controller.addJavaScriptHandler(
      handlerName: 'ksApi',
      // The form that says who is calling, not only what they sent.
      callback: (JavaScriptHandlerFunctionData data) =>
          identical(_controller?.platform, controller.platform)
          ? _onCall(data.args, origin: data.origin, mainFrame: data.isMainFrame)
          : null,
    );
    // The managed Home Assistant connection, on a handler of its own: its
    // answers are not the ksApi call shapes, and only the top document of
    // the page may use it.
    controller.addJavaScriptHandler(
      handlerName: 'ksHaSocket',
      callback: (JavaScriptHandlerFunctionData data) =>
          identical(_controller?.platform, controller.platform) &&
              data.isMainFrame
          ? handleHaSocket(data.args)
          : null,
    );
  }

  void _runInPage(String js) {
    final controller = _controller;
    if (controller == null) return;
    controller.evaluateJavascript(source: js).catchError((Object e) {
      log.debug(name, 'page socket delivery failed: $e');
      return null;
    });
  }

  /// The ksHaSocket handler body: `[op, doc, sid, frame?]` with op `open`,
  /// `send` or `close`.
  @visibleForTesting
  Future<Object?> handleHaSocket(List<dynamic> args) async {
    if (args.length < 3) return null;
    final op = args[0], doc = args[1], sid = args[2];
    if (op is! String || doc is! String || sid is! String) return null;
    if (doc.isEmpty || doc.length > 64 || sid.isEmpty || sid.length > 64) {
      return null;
    }
    final sockets = _haSockets;
    switch (op) {
      case 'open':
        return sockets == null
            ? {'ok': false, 'error': 'not_allowed'}
            : await sockets.open(doc, sid);
      case 'send':
        final frame = args.length > 3 ? args[3] : null;
        return frame is String && (sockets?.send(doc, sid, frame) ?? false);
      case 'close':
        sockets?.close(doc, sid);
        return true;
    }
    return null;
  }

  /// Whether the page at an origin is one the kiosk was pointed at: Home
  /// Assistant, the start URL or the loopback proxy standing in for them.
  /// Set by the container, which knows those; null trusts every origin,
  /// which is what a test with no settings behind it wants.
  bool Function(Uri origin)? isTrustedOrigin;

  /// Whether a main-frame call from [origin] comes from a configured page.
  /// A WebView that does not say where a call came from is asked for the
  /// page it is showing instead: only the main frame has a bridge, so that
  /// page is the caller. With neither to go on the call is refused, so a
  /// missing origin is never a way around the gate.
  Future<bool> isConfiguredPage(Uri? origin) async {
    final trusted = isTrustedOrigin;
    if (trusted == null) return true;
    Uri? page = origin;
    if (page == null) {
      try {
        page = await _controller?.getUrl();
      } catch (_) {}
    }
    return page != null && trusted(page);
  }

  /// Whether a frame at [origin] may use theater mode through the
  /// dashboard's relay (theater_relay_script.dart): the "Page allowed from a
  /// frame" setting. Null refuses every frame, unlike [isTrustedOrigin]: a
  /// frame is never trusted by default.
  bool Function(Uri origin)? isTheaterFrameOrigin;

  /// The methods that open the microphone or send its audio somewhere.
  /// Everything else a page may call is about the panel it is drawn on --
  /// its brightness, its screensaver -- and the API is documented for any
  /// dashboard, so those stay open. These are different in kind: Android
  /// asks nobody before the app's own recorder starts, so the only thing
  /// standing between a page and a live microphone is this list. A kiosk
  /// that follows a link off Home Assistant, or is pointed at the wrong
  /// page, must not hand that page a room to listen to.
  /// Theater mode's methods, held to the same rule as the microphone's: the
  /// start page or Home Assistant may dim this panel and hold its touches,
  /// and nothing else may (JS-1). A page that followed a link off the
  /// dashboard has no business turning the display dark under the person
  /// using it.
  static const _theaterMethods = {
    'setTheaterMode',
    'getTheaterMode',
    'theaterPeek',
  };

  static const _microphoneMethods = {
    'startAudioStream',
    'pipelineRun',
    'pipelineOpenMic',
    'pipelineStartBuffering',
    'pipelineStartSending',
    'setWakeWordConfig',
    'setWakeWordActive',
    // The other side of the same microphone: these stop, mute or release
    // it. A page that is not the dashboard has no business silencing the
    // room's voice satellite either, and only Voice Satellite on Home
    // Assistant calls them.
    'releaseWakeWord',
    'setStopWordActive',
    'stopAudioStream',
    'pipelineStop',
    'pipelineCloseMic',
    'pipelineSetMuted',
    'pipelineStopBuffering',
    'pipelineClearBuffer',
    'pipelineStopSending',
    // Internal handlers of the dashboard's own scripts: the browser
    // microphone lock and the voice settings refresh.
    'browserMicrophone',
    'remoteSettingsChanged',
  };

  void _setPageInteraction(bool active, String reason) {
    if (!active && reason.isEmpty && _pageInteractions.isNotEmpty) {
      final pendingReasons = _pageInteractions.toList();
      _pageInteractions.clear();
      for (final pending in pendingReasons) {
        _setPageInteraction(false, pending);
      }
      return;
    }
    if (active) {
      _pageInteractions.add(reason);
    } else {
      _pageInteractions.remove(reason);
    }
    bus.publish(
      VoiceInteractionChanged(
        active: active,
        reason: reason,
        source: InteractionSource.page,
      ),
    );
  }

  /// A full navigation replaces the document. SPA view switches do not.
  void onPageStarted() {
    // The document's Home Assistant sockets go with it. The page is told,
    // in case the new document already opened one before this news
    // arrived: it opens it again.
    _haSockets?.closeAll('navigation', notify: true);
    bus.publish(const VoiceTimersCleared());
    _browserMicrophones.clear();
    unawaited(MicHub.instance.setBrowserCapturing(false));
    if (_pageInteractions.isEmpty) return;
    log.info(
      name,
      'page replaced, releasing interactions: '
      '${_pageInteractions.map((reason) => reason.isEmpty ? "legacy" : reason).join(", ")}',
    );
    final pending = _pageInteractions.toList();
    _pageInteractions.clear();
    for (final reason in pending) {
      bus.publish(
        VoiceInteractionChanged(
          active: false,
          reason: reason,
          source: InteractionSource.page,
        ),
      );
    }
  }

  /// Stop dispatching to a discarded WebView and release its holds.
  void detach() {
    _haSockets?.closeAll('webview detached');
    _haSockets?.run = null;
    _controller = null;
    onPageStarted();
  }

  @override
  Future<void> dispose() async {
    detach();
    _haSockets?.dispose();
  }

  /// The ksApi handler body, reachable for tests (attach needs a live
  /// WebView controller).
  @visibleForTesting
  Future<Object?> handleCall(
    List<dynamic> args, {
    Uri? origin,
    bool mainFrame = true,
  }) => _onCall(args, origin: origin, mainFrame: mainFrame);

  /// Whether the top document on [origin] may learn who is at the kiosk.
  bool _mayKnowFaces(Uri? uri) {
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      return false;
    }
    return _faceOrigins().contains(uri.origin);
  }

  Future<Object?> _onCall(
    List<dynamic> args, {
    Uri? origin,
    bool mainFrame = true,
  }) async {

    if (args.isEmpty || args.first is! String) return null;
    final method = args.first as String;
    // The WebView is told not to give sub-frames a bridge at all; this is
    // the same rule for a platform or plugin version that does not honour it.
    if (!mainFrame) {
      log.warn(name, 'refused $method from a sub-frame ($origin)');
      return null;
    }
    if ((_microphoneMethods.contains(method) ||
            _theaterMethods.contains(method) ||
            method == 'theaterRelay') &&
        !await isConfiguredPage(origin)) {
      log.warn(name, 'refused $method from $origin: not a configured page');
      return null;
    }
    // A copy, not cast()'s view: the bridge rewrites params below (the
    // legacy pauseScreensaver, theater mode's source), and a view writes
    // through to the caller's map, which throws when that map is typed.
    final params = args.length > 1 && args[1] is Map
        ? Map<String, Object?>.from(args[1] as Map)
        : <String, Object?>{};

    if (method == 'theaterRelay') return _relayTheater(params);

    if (method == 'remoteSettingsChanged') {
      bus.publish(const RemoteStatusChanged('voice'));
      return true;
    }

    // Who is at the kiosk, for Home Assistant and custom pages only. Any
    // other page, and any frame inside one, reads null.
    const recognition = {
      'getFaceRecognition': 'faceRecognitionState',
      'getVisionMatch': 'visionMatchState',
      'getVoiceMatch': 'voiceMatchState',
    };
    final state = recognition[method];
    if (state != null) {
      if (!_mayKnowFaces(origin)) return null;
      final result = await commands.execute(state, const {});
      return result.ok ? result.data : null;
    }

    if (method == 'browserMicrophone') {
      final id = params['id'];
      if (id is! String || id.length > 64) return false;
      if (params['active'] == true) {
        _browserMicrophones.add(id);
      } else {
        _browserMicrophones.remove(id);
      }
      await MicHub.instance.setBrowserCapturing(_browserMicrophones.isNotEmpty);
      return true;
    }
    var commandName = _exposedMethods[method];
    if (commandName == null) {
      log.warn(name, 'page called unknown method $method');
      return null;
    }
    if (method == 'pauseScreensaver') {
      // Legacy page calls need the same document ownership as the modern API.
      commandName = 'setInteractionActive';
      params['active'] = params.remove('paused') == true;
      params.remove('reason');
    }
    // Assistant loudness belongs to this app, not the page (issue #294):
    // Voice Satellite scales every sound it delegates by its own HA
    // media_player entity volume, a slider nothing on the device surfaces,
    // and stacked under the Assistant volume fader it turned "everything
    // at 100%" into near-silence. Sounds the page hands over play at the
    // Assistant volume alone; its volume opinion is dropped here at the
    // bridge, so the command log records what actually plays. The remote
    // API keeps the explicit volume parameter for testing.
    if (method == 'playSound' || method == 'setSoundVolume') {
      params.remove('volume');
    }
    // Who turned theater mode on is the bridge's to say, not the page's:
    // a page claiming 'ha' would read in the logs and on the event as Home
    // Assistant having done it.
    if (_theaterMethods.contains(method)) params['source'] = 'page';
    final result = await commands.execute(
      commandName,
      method == 'bringToFront' ? {...params, 'voiceInteraction': true} : params,
    );
    // Queries resolve to their data; commands resolve to true/false. Never
    // reject — matching the defensive style of the VS kiosk wrapper.
    if (!result.ok) return result.data == null ? false : null;
    return result.data ?? true;
  }

  /// Sees every event dispatched to the page, for tests: the real dispatch
  /// needs a live WebView controller.
  @visibleForTesting
  void Function(String wireName, Map<String, Object?> detail)? debugDispatch;

  /// A theater call a framed page made through the dashboard's relay. The
  /// dashboard is trusted (the caller checked); the frame is trusted only at
  /// the configured origin, and only for theater mode. The answer says
  /// whether it was accepted, so the relay knows which frames to send the
  /// theatermode event to.
  Future<Map<String, Object?>> _relayTheater(
    Map<String, Object?> params,
  ) async {
    const refused = {'accepted': false};
    final inner = params['method'];
    final raw = params['frameOrigin'];
    final frameOrigin = raw is String ? Uri.tryParse(raw) : null;
    if (inner is! String || !_theaterMethods.contains(inner)) return refused;
    if (frameOrigin == null ||
        isTheaterFrameOrigin?.call(frameOrigin) != true) {
      log.warn(name, 'refused $inner from a frame at $raw: not allowed');
      return refused;
    }
    final innerParams = params['params'] is Map
        ? Map<String, Object?>.from(params['params'] as Map)
        : <String, Object?>{};
    innerParams['source'] = 'page';
    final result = await commands.execute(_exposedMethods[inner]!, innerParams);
    return {
      'accepted': true,
      'result': result.ok
          ? (result.data ?? true)
          : (result.data == null ? false : null),
    };
  }

  /// With [origins], the event reaches the page only while the document
  /// that runs it is on one of them, checked in the page itself, so a
  /// navigation between the check and the delivery cannot leak it.
  void _dispatchToPage(
    String wireName,
    Map<String, Object?> detail, {
    Set<String>? origins,
  }) {
    debugDispatch?.call(wireName, detail);
    final controller = _controller;
    if (controller == null) return;
    if (origins != null && origins.isEmpty) return;
    final dispatch =
        'window.dispatchEvent(new CustomEvent('
        '${jsonEncode('kiosksatellite:$wireName')}, '
        '{detail: ${jsonEncode(detail)}}));';
    final js = origins == null
        ? dispatch
        : 'if (${jsonEncode(origins.toList())}.indexOf(location.origin) >= 0) '
              '{ $dispatch }';
    controller.evaluateJavascript(source: js).catchError((Object e) {
      log.debug(name, 'event dispatch failed: $e');
      return null;
    });
  }
}

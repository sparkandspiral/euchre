import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:euchre/services/audio_service.dart';

/// Android's low-latency players never report "complete". With audioplayers'
/// default position updater each sound then asks for a new frame forever, so
/// the app redraws on every screen refresh until it is closed. The player here
/// behaves the same way: it plays and never says it has finished.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const player = MethodChannel('xyz.luan/audioplayers');
  const global = MethodChannel('xyz.luan/audioplayers.global');
  const globalEvents = EventChannel('xyz.luan/audioplayers.global/events');
  var started = 0;
  final modes = <Object?>{};

  setUp(() {
    started = 0;
    modes.clear();
    AudioCache.instance = _NoFiles();
    messenger.setMockMethodCallHandler(global, (_) async => null);
    messenger.setMockStreamHandler(
        globalEvents, MockStreamHandler.inline(onListen: (_, __) {}));
    messenger.setMockMethodCallHandler(player, (call) async {
      final id = (call.arguments as Map)['playerId'] as String;
      if (call.method == 'create') {
        messenger.setMockStreamHandler(
          EventChannel('xyz.luan/audioplayers/events/$id'),
          MockStreamHandler.inline(onListen: (_, sink) => _sinks[id] = sink),
        );
      } else if (call.method == 'setSourceUrl') {
        _sinks[id]!.success({'event': 'audio.onPrepared', 'value': true});
      } else if (call.method == 'setPlayerMode') {
        modes.add((call.arguments as Map)['playerMode']);
      } else if (call.method == 'resume') {
        started++;
      }
      return null;
    });
  });

  Future<void> playAndWait(void Function() play) async {
    final before = started;
    play();
    for (var k = 0; k < 200 && started == before; k++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(started, before + 1, reason: 'the sound must really have started');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  test('the check notices a player that keeps asking for frames', () async {
    final plain = AudioPlayer();
    await playAndWait(() =>
        plain.play(AssetSource('sounds/x.wav'), mode: PlayerMode.lowLatency));
    expect(SchedulerBinding.instance.transientCallbackCount, 1);
    await plain.stop();
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
  });

  test('no sound leaves a frame callback pending', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    final audio = container.read(audioServiceProvider);
    final sounds = {
      'playPlace': audio.playPlace,
      'playDraw': audio.playDraw,
      'playWin': audio.playWin,
    };
    for (final MapEntry(key: name, value: play) in sounds.entries) {
      // Six times, so every player in the pool has had a turn.
      for (var k = 0; k < 6; k++) {
        await playAndWait(play);
        expect(SchedulerBinding.instance.transientCallbackCount, 0,
            reason: name);
      }
    }
    expect(modes, {'PlayerMode.lowLatency'});
  });
}

final _sinks = <String, MockStreamHandlerEventSink>{};

/// Assets are not copied to disk; nothing is played.
class _NoFiles extends AudioCache {
  @override
  Future<String> loadPath(String fileName) async => '/$fileName';
}

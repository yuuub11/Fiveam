import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ui_prefs_service.dart';
import '../../core/utils/error_log.dart';

/// Sound and vibration when something is marked done
/// (Settings → Personalization → Feedback).
class DoneFeedback {
  static AudioPlayer? _player;

  /// A task, plan item or habit was marked done.
  static Future<void> done() async {
    final sound = UiPrefsService().doneSound;
    if (sound == 'off') return;
    try {
      // Made at once (no await before it): two quick taps share one player.
      var player = _player;
      if (player == null) {
        player = _player = AudioPlayer();
        unawaited(player.setReleaseMode(ReleaseMode.stop));
        // A short UI click: no audio focus on Android, so the user's music
        // keeps playing instead of being paused.
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          unawaited(player.setAudioContext(AudioContext(
            android: const AudioContextAndroid(
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.assistanceSonification,
              audioFocus: AndroidAudioFocus.none,
            ),
          )));
        }
      }
      await player.stop();
      await player.play(
        AssetSource(sound == 'bell' ? 'sounds/done_bell.wav' : 'sounds/done_click.wav'),
        volume: sound == 'bell' ? 0.6 : 0.8,
      );
    } catch (e) {
      ErrorLog.note('DONE SOUND', e);
    }
  }

  /// An item was swiped to done.
  static Future<void> swipe() async {
    switch (UiPrefsService().swipeHaptic) {
      case 'strong':
        await HapticFeedback.heavyImpact();
      case 'light':
        await HapticFeedback.lightImpact();
    }
  }
}

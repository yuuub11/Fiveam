import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ui_prefs_service.dart';
import '../../core/utils/error_log.dart';

class DoneFeedback {
  static AudioPlayer? _player;

  static Future<void> done() async {
    final sound = UiPrefsService().doneSound;
    if (sound == 'off') return;
    try {
      var player = _player;
      if (player == null) {
        player = _player = AudioPlayer();
        unawaited(player.setReleaseMode(ReleaseMode.stop));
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

  static Future<void> swipe() async {
    switch (UiPrefsService().swipeHaptic) {
      case 'strong':
        await HapticFeedback.heavyImpact();
      case 'light':
        await HapticFeedback.lightImpact();
    }
  }
}

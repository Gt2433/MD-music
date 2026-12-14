import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'app_preferences.dart';
import 'audio_service.dart';

class VolumeService {
  static final VolumeService _instance = VolumeService._internal();
  factory VolumeService() => _instance;

  static const MethodChannel _channel = MethodChannel('com.mbd.music/volume');
  static const int maxPercentage = 300;
  static const double normalBarSplit = 0.68;

  /// Custom stepped scale:
  /// 0..5 by 1, 5..100 by 5, and above 100 by 50 (100, 150, 200, 250, 300).
  static const List<int> validLevels = [
    0, 1, 2, 3, 4, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75,
    80, 85, 90, 95, 100, 150, 200, 250, 300,
  ];

  final ValueNotifier<double> volume = ValueNotifier<double>(0.75); // 0.0 to 3.0 (0% to 300%)
  final ValueNotifier<bool> isVisible = ValueNotifier<bool>(false);

  Timer? _hideTimer;
  bool _initialized = false;
  double _lastNonZeroVolume = 0.50;

  VolumeService._internal();

  int get currentPercentage => (volume.value * 100).round();
  bool get isBoosted => currentPercentage > 100;

  static int getNextStepUp(int current) {
    for (final lvl in validLevels) {
      if (lvl > current) return lvl;
    }
    return maxPercentage;
  }

  static int getNextStepDown(int current) {
    for (int i = validLevels.length - 1; i >= 0; i--) {
      if (validLevels[i] < current) return validLevels[i];
    }
    return 0;
  }

  static int snapToNearestLevel(int rawPercentage) {
    final clamped = rawPercentage.clamp(0, maxPercentage);
    int closest = validLevels.first;
    int minDiff = 10000;
    for (final lvl in validLevels) {
      final diff = (lvl - clamped).abs();
      if (diff < minDiff) {
        minDiff = diff;
        closest = lvl;
      }
    }
    return closest;
  }

  static double ratioToBarFraction(double volRatio) {
    final pct = (volRatio * 100.0).clamp(0.0, maxPercentage.toDouble());
    if (pct <= 100.0) {
      return (pct / 100.0) * normalBarSplit;
    }
    return normalBarSplit + ((pct - 100.0) / 200.0) * (1.0 - normalBarSplit);
  }

  static int barFractionToPercentage(double fraction) {
    final f = fraction.clamp(0.0, 1.0);
    if (f <= normalBarSplit) {
      return snapToNearestLevel(((f / normalBarSplit) * 100.0).round());
    }
    final boostFrac = (f - normalBarSplit) / (1.0 - normalBarSplit);
    return snapToNearestLevel((100.0 + boostFrac * 200.0).round());
  }

  static double toAcousticGain(int percentage) {
    if (percentage <= 0) return 0.0;
    if (percentage >= 100) return 1.0;
    switch (percentage) {
      case 1:
        return 0.025;
      case 2:
        return 0.050;
      case 3:
        return 0.080;
      case 4:
        return 0.115;
      case 5:
        return 0.160;
      default:
        return (0.160 + ((percentage - 5) / 95.0) * (1.0 - 0.160)).clamp(0.0, 1.0);
    }
  }

  /// Maps boosted volume (150% -> 300%) to hardware LoudnessEnhancer gain in dB.
  static double toBoostDb(int percentage) {
    if (percentage <= 100) return 0.0;
    return (((percentage - 100) / 200.0) * 14.0).clamp(0.0, 14.0);
  }

  void init() {
    if (_initialized) return;
    _initialized = true;

    AppPreferences.getSavedVolume().then((saved) async {
      if (saved != null) {
        final pct = snapToNearestLevel((saved * 100).round());
        final normalized = pct / 100.0;
        volume.value = normalized;
        if (pct > 0) _lastNonZeroVolume = normalized;
        await AudioService().setMasterVolumeOutput(
          toAcousticGain(pct),
          toBoostDb(pct),
        );
      }
      await _fetchCurrentVolume();
    });

    AudioService().onSessionEffectsResync.listen((_) {
      final pct = currentPercentage;
      AudioService().setMasterVolumeOutput(
        toAcousticGain(pct),
        toBoostDb(pct),
      );
    });

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'adjustVolume') {
        final args = call.arguments as Map?;
        final direction = args?['direction'] as String? ?? 'up';
        if (direction == 'up') {
          stepUp();
        } else {
          stepDown();
        }
      } else if (call.method == 'onVolumeChanged') {
        final args = call.arguments as Map?;
        final vol = (args?['volume'] as num?)?.toDouble();
        if (vol != null) {
          setVolume(vol);
        }
      }
    });
  }

  Future<void> _fetchCurrentVolume() async {
    try {
      final vol = await _channel.invokeMethod<double>('getVolume');
      if (vol != null) {
        // If user saved a >100% boost and system media volume is at max, keep boost
        if (vol >= 0.98 && currentPercentage > 100) {
          await AudioService().setMasterVolumeOutput(
            1.0,
            toBoostDb(currentPercentage),
          );
          return;
        }
        final pct = snapToNearestLevel((vol * 100).round());
        final snapped = pct / 100.0;
        volume.value = snapped;
        await AudioService().setMasterVolumeOutput(
          toAcousticGain(pct),
          toBoostDb(pct),
        );
      }
    } catch (_) {}
  }

  void stepUp() {
    final nextLevel = getNextStepUp(currentPercentage);
    setVolume(nextLevel / 100.0);
  }

  void stepDown() {
    final nextLevel = getNextStepDown(currentPercentage);
    setVolume(nextLevel / 100.0);
  }

  void toggleMute() {
    if (currentPercentage == 0) {
      setVolume(_lastNonZeroVolume > 0 ? _lastNonZeroVolume : 0.50);
    } else {
      setVolume(0.0);
    }
  }

  void showVolume(double vol) {
    volume.value = vol;
    isVisible.value = true;

    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 2600), () {
      isVisible.value = false;
    });
  }

  void dismiss() {
    _hideTimer?.cancel();
    isVisible.value = false;
  }

  Future<void> setVolume(double ratio, {bool showHud = true}) async {
    final rawPercentage = (ratio * 100).round();
    final snapped = snapToNearestLevel(rawPercentage);
    final normalized = snapped / 100.0;

    if (snapped > 0) {
      _lastNonZeroVolume = normalized;
    }

    if (showHud) {
      showVolume(normalized);
    } else {
      volume.value = normalized;
    }

    AppPreferences.setSavedVolume(normalized);

    final acousticGain = toAcousticGain(snapped);
    final boostDb = toBoostDb(snapped);
    try {
      await AudioService().setMasterVolumeOutput(acousticGain, boostDb);
      await _channel.invokeMethod('setVolume', {
        'volume': normalized.clamp(0.0, 1.0),
      });
    } catch (_) {}
  }
}

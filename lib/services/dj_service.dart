import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'audio_service.dart';
import 'equalizer_service.dart';
import 'language_service.dart';

class DjPreset {
  final String id;
  final String nameAr;
  final String nameEn;
  final String nameFr;
  final int bassBoost; // 0..1000
  final double lowDb; // -12..12
  final double midDb; // -12..12
  final double highDb; // -12..12
  final int reverbLevel; // 0..6
  final int virtualizer; // 0..1000
  final double loudnessDb; // 0..12
  final double speed; // 0.5..2.0
  final double pitch; // 0.5..1.5
  final bool autoPan8d;

  const DjPreset({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    this.bassBoost = 0,
    this.lowDb = 0.0,
    this.midDb = 0.0,
    this.highDb = 0.0,
    this.reverbLevel = 0,
    this.virtualizer = 0,
    this.loudnessDb = 0.0,
    this.speed = 1.0,
    this.pitch = 1.0,
    this.autoPan8d = false,
  });

  String get displayName {
    final code = LanguageService().activeLanguageCode;
    if (code == 'ar') return nameAr;
    if (code == 'fr') return nameFr;
    return nameEn;
  }
}

class DjService extends ChangeNotifier {
  static final DjService _instance = DjService._internal();
  factory DjService() => _instance;
  DjService._internal();

  static const MethodChannel _channel = MethodChannel('com.mbd.music/artwork');
  static const String _fileName = 'dj_settings_v1.json';

  bool _enabled = false;
  String _presetId = 'club';

  // Bass & 3-Band EQ Isolator
  int _bassBoost = 450; // 0..1000
  double _lowDb = 4.0; // -12..12
  double _midDb = 0.0; // -12..12
  double _highDb = 2.0; // -12..12
  bool _killLow = false;
  bool _killMid = false;
  bool _killHigh = false;

  // Effects
  int _reverbLevel = 0; // 0..6
  int _virtualizer = 250; // 0..1000
  double _loudnessDb = 2.0; // 0..12
  double _pan = 0.0; // -1.0..1.0
  bool _autoPan8d = false;
  double _autoPanSpeed = 1.0; // 0.4..2.5

  // Full Song Speed & Pitch
  double _speed = 1.0;
  double _pitch = 1.0;

  // Hot cues per songId (4 slots)
  final Map<int, List<Duration?>> _hotCues = {};

  // Hardware capability info
  double _minDb = -12.0;
  double _maxDb = 12.0;
  bool _bassSupported = true;
  bool _virtualizerSupported = true;
  bool _reverbSupported = true;
  bool _panSupported = true;

  Timer? _saveDebounce;
  Timer? _autoPanTimer;
  double _autoPanPhase = 0.0;
  bool _initialized = false;

  // Getters
  bool get enabled => _enabled;
  String get presetId => _presetId;
  int get bassBoost => _bassBoost;
  double get lowDb => _lowDb;
  double get midDb => _midDb;
  double get highDb => _highDb;
  bool get killLow => _killLow;
  bool get killMid => _killMid;
  bool get killHigh => _killHigh;
  int get reverbLevel => _reverbLevel;
  int get virtualizer => _virtualizer;
  double get loudnessDb => _loudnessDb;
  double get pan => _pan;
  bool get autoPan8d => _autoPan8d;
  double get autoPanSpeed => _autoPanSpeed;
  double get speed => _speed;
  double get pitch => _pitch;
  double get minDb => _minDb;
  double get maxDb => _maxDb;
  bool get bassSupported => _bassSupported;
  bool get virtualizerSupported => _virtualizerSupported;
  bool get reverbSupported => _reverbSupported;
  bool get panSupported => _panSupported;

  static const List<DjPreset> presets = [
    DjPreset(
      id: 'flat',
      nameAr: 'متوازن',
      nameEn: 'Flat',
      nameFr: 'Neutre',
    ),
    DjPreset(
      id: 'club',
      nameAr: 'كلوب DJ',
      nameEn: 'Club DJ',
      nameFr: 'Club DJ',
      bassBoost: 550,
      lowDb: 5.0,
      midDb: 0.5,
      highDb: 3.0,
      reverbLevel: 2,
      virtualizer: 350,
      loudnessDb: 3.0,
    ),
    DjPreset(
      id: 'mega_bass',
      nameAr: 'باص فائق',
      nameEn: 'Mega Bass',
      nameFr: 'Méga Bass',
      bassBoost: 950,
      lowDb: 8.5,
      midDb: -1.0,
      highDb: 2.0,
      reverbLevel: 1,
      virtualizer: 200,
      loudnessDb: 5.0,
    ),
    DjPreset(
      id: 'slowed_reverb',
      nameAr: 'بطيء + صدى',
      nameEn: 'Slowed + Reverb',
      nameFr: 'Slowed + Reverb',
      bassBoost: 450,
      lowDb: 4.5,
      midDb: 0.0,
      highDb: -1.5,
      reverbLevel: 5,
      virtualizer: 650,
      loudnessDb: 2.0,
      speed: 0.85,
      pitch: 0.90,
    ),
    DjPreset(
      id: 'nightcore',
      nameAr: 'نايت كور',
      nameEn: 'Nightcore',
      nameFr: 'Nightcore',
      bassBoost: 300,
      lowDb: 2.5,
      midDb: 1.0,
      highDb: 4.5,
      reverbLevel: 1,
      virtualizer: 300,
      loudnessDb: 2.5,
      speed: 1.24,
      pitch: 1.18,
    ),
    DjPreset(
      id: 'arena_8d',
      nameAr: 'محيطي 8D',
      nameEn: '8D Arena',
      nameFr: 'Arène 8D',
      bassBoost: 450,
      lowDb: 3.5,
      midDb: 0.0,
      highDb: 2.5,
      reverbLevel: 4,
      virtualizer: 950,
      loudnessDb: 2.5,
      autoPan8d: true,
    ),
    DjPreset(
      id: 'beat_focus',
      nameAr: 'تركيز الإيقاع',
      nameEn: 'Beat Focus',
      nameFr: 'Focus Rythme',
      bassBoost: 750,
      lowDb: 7.0,
      midDb: -7.5,
      highDb: 3.5,
      reverbLevel: 0,
      virtualizer: 400,
      loudnessDb: 3.0,
    ),
  ];

  String reverbLabel(int level) {
    final code = LanguageService().activeLanguageCode;
    if (code == 'ar') {
      const labels = [
        'إيقاف',
        'غرفة صغيرة',
        'غرفة متوسطة',
        'قاعة متوسطة',
        'صالة كبيرة',
        'صدى عميق',
        'استوديو بليت',
      ];
      return labels[level.clamp(0, 6)];
    } else if (code == 'fr') {
      const labels = [
        'Désactivé',
        'Petite salle',
        'Salle moyenne',
        'Grande salle',
        'Hall moyen',
        'Grand hall',
        'Plaque studio',
      ];
      return labels[level.clamp(0, 6)];
    } else {
      const labels = [
        'Off',
        'Small Room',
        'Medium Room',
        'Large Room',
        'Medium Hall',
        'Large Hall',
        'Studio Plate',
      ];
      return labels[level.clamp(0, 6)];
    }
  }

  Future<File> _getFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final file = await _getFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        if (content.trim().isNotEmpty) {
          final Map<String, dynamic> data = jsonDecode(content);
          _enabled = data['enabled'] == true;
          _presetId = data['presetId'] as String? ?? 'club';
          _bassBoost = ((data['bassBoost'] as num?)?.toInt() ?? 450).clamp(0, 1000);
          _lowDb = ((data['lowDb'] as num?)?.toDouble() ?? 4.0).clamp(-12.0, 12.0);
          _midDb = ((data['midDb'] as num?)?.toDouble() ?? 0.0).clamp(-12.0, 12.0);
          _highDb = ((data['highDb'] as num?)?.toDouble() ?? 2.0).clamp(-12.0, 12.0);
          _killLow = data['killLow'] == true;
          _killMid = data['killMid'] == true;
          _killHigh = data['killHigh'] == true;
          _reverbLevel = ((data['reverbLevel'] as num?)?.toInt() ?? 0).clamp(0, 6);
          _virtualizer = ((data['virtualizer'] as num?)?.toInt() ?? 250).clamp(0, 1000);
          _loudnessDb = ((data['loudnessDb'] as num?)?.toDouble() ?? 2.0).clamp(0.0, 12.0);
          _pan = ((data['pan'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0);
          _autoPan8d = data['autoPan8d'] == true;
          _autoPanSpeed = ((data['autoPanSpeed'] as num?)?.toDouble() ?? 1.0).clamp(0.4, 2.5);
          _speed = ((data['speed'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0);
          _pitch = ((data['pitch'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 1.5);

          if (data['hotCues'] is Map) {
            final rawCues = data['hotCues'] as Map<String, dynamic>;
            for (final entry in rawCues.entries) {
              final songId = int.tryParse(entry.key);
              if (songId != null && entry.value is List) {
                final list = (entry.value as List)
                    .map((ms) => ms is num ? Duration(milliseconds: ms.toInt()) : null)
                    .toList();
                while (list.length < 4) {
                  list.add(null);
                }
                _hotCues[songId] = list.take(4).toList();
              }
            }
          }
        }
      }

      AudioService().player.androidAudioSessionIdStream.listen((sessionId) {
        if (_enabled && sessionId != null && sessionId > 0) {
          _syncNativeEffects(sessionId: sessionId);
          AudioService().setDjLoudnessGain(_loudnessDb);
        }
      });
      AudioService().onSessionEffectsResync.listen((sessionId) {
        if (_enabled && sessionId > 0) {
          _syncNativeEffects(sessionId: sessionId);
          AudioService().setDjLoudnessGain(_loudnessDb);
        }
      });

      if (_enabled) {
        await _activateDjEngine();
      }
    } catch (e) {
      debugPrint('DjService init error: $e');
    }
  }

  Future<void> _activateDjEngine() async {
    final audio = AudioService();
    await audio.setDjModeOverride(true);
    await audio.setPlaybackSpeed(_speed);
    await audio.setCustomPitch(_pitch);
    await audio.setDjLoudnessGain(_loudnessDb);
    await _syncNativeEffects();
    _updateAutoPanTimer();
  }

  Future<void> _deactivateDjEngine() async {
    _stopAutoPanTimer();
    _pan = 0.0;
    await _syncNativeEffects(forceDisable: true);
    final audio = AudioService();
    await audio.setPlaybackSpeed(1.0);
    await audio.setDjModeOverride(false);
    await EqualizerService().resync();
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    if (_enabled) {
      await _activateDjEngine();
    } else {
      await _deactivateDjEngine();
    }
    _scheduleSave();
    notifyListeners();
  }

  Future<void> applyPreset(String presetId) async {
    final preset = presets.firstWhere(
      (p) => p.id == presetId,
      orElse: () => presets.first,
    );
    _presetId = preset.id;
    _bassBoost = preset.bassBoost;
    _lowDb = preset.lowDb;
    _midDb = preset.midDb;
    _highDb = preset.highDb;
    _killLow = false;
    _killMid = false;
    _killHigh = false;
    _reverbLevel = preset.reverbLevel;
    _virtualizer = preset.virtualizer;
    _loudnessDb = preset.loudnessDb;
    _speed = preset.speed;
    _pitch = preset.pitch;
    _autoPan8d = preset.autoPan8d;
    if (!_autoPan8d) _pan = 0.0;

    if (!_enabled) {
      _enabled = true;
      await _activateDjEngine();
    } else {
      final audio = AudioService();
      await audio.setPlaybackSpeed(_speed);
      await audio.setCustomPitch(_pitch);
      await audio.setDjLoudnessGain(_loudnessDb);
      await _syncNativeEffects();
      _updateAutoPanTimer();
    }
    _scheduleSave();
    notifyListeners();
  }

  Future<void> resetAll() async {
    await applyPreset('flat');
    _pan = 0.0;
    _autoPan8d = false;
    _autoPanSpeed = 1.0;
    _stopAutoPanTimer();
    AudioService().clearAbLoop();
    await AudioService().setTrackVolume(1.0);
    await _syncNativeEffects();
    _scheduleSave();
    notifyListeners();
  }

  // Individual Effect Controls
  Future<void> setBassBoost(int value) async {
    _bassBoost = value.clamp(0, 1000);
    _presetId = 'custom';
    await _ensureEnabledAndSync();
  }

  Future<void> setLowDb(double value) async {
    _lowDb = double.parse(value.clamp(-12.0, 12.0).toStringAsFixed(1));
    _presetId = 'custom';
    await _ensureEnabledAndSync();
  }

  Future<void> setMidDb(double value) async {
    _midDb = double.parse(value.clamp(-12.0, 12.0).toStringAsFixed(1));
    _presetId = 'custom';
    await _ensureEnabledAndSync();
  }

  Future<void> setHighDb(double value) async {
    _highDb = double.parse(value.clamp(-12.0, 12.0).toStringAsFixed(1));
    _presetId = 'custom';
    await _ensureEnabledAndSync();
  }

  Future<void> toggleKillLow() async {
    _killLow = !_killLow;
    await _ensureEnabledAndSync();
  }

  Future<void> toggleKillMid() async {
    _killMid = !_killMid;
    await _ensureEnabledAndSync();
  }

  Future<void> toggleKillHigh() async {
    _killHigh = !_killHigh;
    await _ensureEnabledAndSync();
  }

  Future<void> setReverbLevel(int level) async {
    _reverbLevel = level.clamp(0, 6);
    _presetId = 'custom';
    await _ensureEnabledAndSync();
  }

  Future<void> setVirtualizer(int value) async {
    _virtualizer = value.clamp(0, 1000);
    _presetId = 'custom';
    await _ensureEnabledAndSync();
  }

  Future<void> setLoudnessDb(double db) async {
    _loudnessDb = double.parse(db.clamp(0.0, 12.0).toStringAsFixed(1));
    _presetId = 'custom';
    if (!_enabled) {
      _enabled = true;
      await _activateDjEngine();
    } else {
      await AudioService().setDjLoudnessGain(_loudnessDb);
    }
    _scheduleSave();
    notifyListeners();
  }

  Future<void> setPan(double value) async {
    _autoPan8d = false;
    _stopAutoPanTimer();
    _pan = double.parse(value.clamp(-1.0, 1.0).toStringAsFixed(2));
    await _ensureEnabledAndSync();
  }

  Future<void> setAutoPan8d(bool value) async {
    _autoPan8d = value;
    if (!value) {
      _stopAutoPanTimer();
      _pan = 0.0;
      await _syncNativeEffects();
    } else {
      if (!_enabled) {
        _enabled = true;
        await _activateDjEngine();
      } else {
        _updateAutoPanTimer();
      }
    }
    _scheduleSave();
    notifyListeners();
  }

  void setAutoPanSpeed(double value) {
    _autoPanSpeed = double.parse(value.clamp(0.4, 2.5).toStringAsFixed(2));
    _scheduleSave();
    notifyListeners();
  }

  Future<void> setSpeed(double value) async {
    _speed = double.parse(value.clamp(0.5, 2.0).toStringAsFixed(2));
    _presetId = 'custom';
    if (!_enabled) {
      _enabled = true;
      await _activateDjEngine();
    } else {
      await AudioService().setPlaybackSpeed(_speed);
    }
    _scheduleSave();
    notifyListeners();
  }

  Future<void> setPitch(double value) async {
    _pitch = double.parse(value.clamp(0.5, 1.5).toStringAsFixed(2));
    _presetId = 'custom';
    if (!_enabled) {
      _enabled = true;
      await _activateDjEngine();
    } else {
      await AudioService().setCustomPitch(_pitch);
    }
    _scheduleSave();
    notifyListeners();
  }

  Future<void> _ensureEnabledAndSync() async {
    if (!_enabled) {
      _enabled = true;
      await _activateDjEngine();
    } else {
      await _syncNativeEffects();
    }
    _scheduleSave();
    notifyListeners();
  }

  // Hot Cues (4 per song)
  List<Duration?> getHotCues(int songId) {
    return _hotCues.putIfAbsent(songId, () => [null, null, null, null]);
  }

  Future<void> triggerHotCue(int songId, int slot) async {
    if (slot < 0 || slot >= 4) return;
    final cues = getHotCues(songId);
    final audio = AudioService();
    if (cues[slot] == null) {
      cues[slot] = audio.player.position;
      _scheduleSave();
      notifyListeners();
    } else {
      await audio.seek(cues[slot]!);
      if (!audio.player.playing) {
        await audio.player.play();
      }
    }
  }

  void clearHotCue(int songId, int slot) {
    if (slot < 0 || slot >= 4) return;
    final cues = getHotCues(songId);
    cues[slot] = null;
    _scheduleSave();
    notifyListeners();
  }

  // Auto-Pan 8D Loop
  void _updateAutoPanTimer() {
    _stopAutoPanTimer();
    if (!_enabled || !_autoPan8d) return;
    _autoPanTimer = Timer.periodic(const Duration(milliseconds: 90), (_) {
      final audio = AudioService();
      if (!_enabled || !_autoPan8d || !audio.player.playing) return;
      _autoPanPhase += 0.14 * _autoPanSpeed;
      if (_autoPanPhase > math.pi * 2) {
        _autoPanPhase -= math.pi * 2;
      }
      _pan = double.parse(math.sin(_autoPanPhase).toStringAsFixed(2));
      _sendPanOnly(_pan);
      notifyListeners();
    });
  }

  void _stopAutoPanTimer() {
    _autoPanTimer?.cancel();
    _autoPanTimer = null;
  }

  Future<void> _sendPanOnly(double panValue) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setStereoPan', {'pan': panValue});
    } catch (_) {}
  }

  List<double> _computeFiveBands() {
    final effLow = _killLow ? -15.0 : _lowDb;
    final effMid = _killMid ? -15.0 : _midDb;
    final effHigh = _killHigh ? -15.0 : _highDb;
    return [
      effLow, // ~60 Hz
      (effLow * 0.7 + effMid * 0.3), // ~230 Hz
      effMid, // ~910 Hz
      (effMid * 0.3 + effHigh * 0.7), // ~3.6 kHz
      effHigh, // ~14 kHz
    ];
  }

  Future<void> _syncNativeEffects({int? sessionId, bool forceDisable = false}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    final sid = sessionId ?? AudioService().player.androidAudioSessionId;
    if (sid == null || sid <= 0) return;

    try {
      final active = !forceDisable && _enabled;
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('applyDjEffects', {
        'sessionId': sid,
        'enabled': active,
        'bassBoost': _bassBoost,
        'virtualizer': _virtualizer,
        'reverbPreset': _reverbLevel,
        'bands': _computeFiveBands(),
        'pan': _pan,
        'preGainDb': 0.0,
      });
      if (res != null && res['supported'] == true) {
        if (res['minDb'] != null) _minDb = (res['minDb'] as num).toDouble();
        if (res['maxDb'] != null) _maxDb = (res['maxDb'] as num).toDouble();
        _bassSupported = res['bassSupported'] == true;
        _virtualizerSupported = res['virtualizerSupported'] == true;
        _reverbSupported = res['reverbSupported'] == true;
        _panSupported = res['panSupported'] == true;
      }
    } catch (e) {
      debugPrint('Error syncing DJ native effects: $e');
    }
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 350), _saveToFile);
  }

  Future<void> _saveToFile() async {
    try {
      final file = await _getFile();
      final encodedCues = <String, List<int?>>{};
      for (final entry in _hotCues.entries) {
        if (entry.value.any((d) => d != null)) {
          encodedCues[entry.key.toString()] =
              entry.value.map((d) => d?.inMilliseconds).toList();
        }
      }
      final data = {
        'enabled': _enabled,
        'presetId': _presetId,
        'bassBoost': _bassBoost,
        'lowDb': _lowDb,
        'midDb': _midDb,
        'highDb': _highDb,
        'killLow': _killLow,
        'killMid': _killMid,
        'killHigh': _killHigh,
        'reverbLevel': _reverbLevel,
        'virtualizer': _virtualizer,
        'loudnessDb': _loudnessDb,
        'pan': _pan,
        'autoPan8d': _autoPan8d,
        'autoPanSpeed': _autoPanSpeed,
        'speed': _speed,
        'pitch': _pitch,
        'hotCues': encodedCues,
      };
      await file.writeAsString(jsonEncode(data), flush: true);
    } catch (e) {
      debugPrint('Error saving DjService settings: $e');
    }
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'analytics_service.dart';
import 'language_service.dart';

class DjSfxItem {
  final String id;
  final String titleAr;
  final String titleEn;
  final String titleFr;
  final String assetPath;
  final IconData icon;
  final Color color;

  const DjSfxItem({
    required this.id,
    required this.titleAr,
    required this.titleEn,
    required this.titleFr,
    required this.assetPath,
    required this.icon,
    required this.color,
  });

  String get displayName {
    final code = LanguageService().activeLanguageCode;
    if (code == 'ar') return titleAr;
    if (code == 'fr') return titleFr;
    return titleEn;
  }
}

class DjSfxService extends ChangeNotifier {
  static final DjSfxService _instance = DjSfxService._internal();
  factory DjSfxService() => _instance;
  DjSfxService._internal() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSfxCompleted') {
        _activeId = null;
        _isPlaying = false;
        notifyListeners();
      }
    });
  }

  static const MethodChannel _channel = MethodChannel('com.mbd.music/sfx');

  static const List<DjSfxItem> pads = [
    DjSfxItem(
      id: 'zaghareed',
      titleAr: 'زغاريد',
      titleEn: 'Zaghareed',
      titleFr: 'Youyous',
      assetPath: 'assets/sfx/zaghareed.mp3',
      icon: Icons.celebration_rounded,
      color: Color(0xFFFF4081),
    ),
  ];

  String? _activeId;
  bool _isPlaying = false;
  double _volume = 1.0;

  String? get activeId => _activeId;
  double get volume => _volume;
  bool get isPlaying => _isPlaying && _activeId != null;

  Future<void> trigger(String id) async {
    final item = pads.where((p) => p.id == id).firstOrNull;
    if (item == null) return;

    try {
      if (_activeId == id && _isPlaying) {
        await stop();
        return;
      }

      _activeId = id;
      _isPlaying = true;
      notifyListeners();

      final ok = await _channel.invokeMethod<bool>('playSfx', {
        'id': item.id,
        'assetPath': item.assetPath,
        'volume': _volume,
      });

      if (ok != true) {
        _activeId = null;
        _isPlaying = false;
        notifyListeners();
      } else {
        AnalyticsService().logSfxTriggered(item.id);
      }
    } catch (e) {
      debugPrint('Error playing DJ SFX ($id): $e');
      _activeId = null;
      _isPlaying = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod('stopSfx');
    } catch (_) {}
    _activeId = null;
    _isPlaying = false;
    notifyListeners();
  }

  Future<void> setVolume(double value) async {
    _volume = double.parse(value.clamp(0.0, 1.0).toStringAsFixed(2));
    try {
      await _channel.invokeMethod('setSfxVolume', {'volume': _volume});
    } catch (_) {}
    notifyListeners();
  }
}

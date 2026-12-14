import 'dart:io';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'language_service.dart';

class AnalyticsService {
  static final AnalyticsService _instance = AnalyticsService._internal();
  factory AnalyticsService() => _instance;
  AnalyticsService._internal();

  FirebaseAnalytics? _analytics;
  bool _initialized = false;

  bool get isInitialized => _initialized;

  Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;

    try {
      await Firebase.initializeApp();
      _analytics = FirebaseAnalytics.instance;
      await _analytics!.setAnalyticsCollectionEnabled(true);
      await _analytics!.setUserProperty(
        name: 'app_language',
        value: LanguageService().activeLanguageCode,
      );
      await _analytics!.logAppOpen();
      _initialized = true;
      debugPrint('Firebase Analytics initialized successfully');
    } catch (e) {
      debugPrint('Firebase Analytics init error: $e');
    }
  }

  Future<void> logDjModeOpened() async {
    if (!_initialized || _analytics == null) return;
    try {
      await _analytics!.logEvent(name: 'dj_mode_opened');
    } catch (_) {}
  }

  Future<void> logSfxTriggered(String sfxId) async {
    if (!_initialized || _analytics == null) return;
    try {
      await _analytics!.logEvent(
        name: 'dj_sfx_triggered',
        parameters: {'sfx_id': sfxId},
      );
    } catch (_) {}
  }

  Future<void> logEqualizerToggled(bool enabled) async {
    if (!_initialized || _analytics == null) return;
    try {
      await _analytics!.logEvent(
        name: 'equalizer_toggled',
        parameters: {'enabled': enabled ? 'on' : 'off'},
      );
    } catch (_) {}
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'analytics_service.dart';

class UserStatsService {
  static final UserStatsService _instance = UserStatsService._internal();
  factory UserStatsService() => _instance;
  UserStatsService._internal();

  static const String _stateFileName = 'app_install_state_v1.json';
  final ValueNotifier<int?> totalUsers = ValueNotifier<int?>(null);

  bool _initialized = false;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _statsSub;

  String get _platformName {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'windows';
  }

  Future<File> _getStateFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_stateFileName');
  }

  Future<Map<String, dynamic>> _loadLocalState() async {
    try {
      final file = await _getStateFile();
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            return decoded;
          }
        }
      }
    } catch (e) {
      debugPrint('UserStatsService read local state error: $e');
    }
    return {};
  }

  Future<void> _saveLocalState(Map<String, dynamic> state) async {
    try {
      final file = await _getStateFile();
      await file.writeAsString(jsonEncode(state), flush: true);
    } catch (e) {
      debugPrint('UserStatsService save local state error: $e');
    }
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    if (!AnalyticsService().isInitialized) return;

    try {
      final localState = await _loadLocalState();
      final cachedCount = localState['cachedTotalUsers'];
      if (cachedCount is int && cachedCount > 0) {
        totalUsers.value = cachedCount;
      }

      String installId = localState['installId'] as String? ?? '';
      if (installId.isEmpty) {
        installId = const Uuid().v4();
        localState['installId'] = installId;
        localState['registered'] = false;
        await _saveLocalState(localState);
      }

      final db = FirebaseFirestore.instance;
      final statsRef = db.collection('app_meta').doc('stats');

      // Listen to live user count updates
      _statsSub = statsRef.snapshots().listen((snap) {
        final data = snap.data();
        final count = data?['totalUsers'];
        if (count is int && count >= 0) {
          totalUsers.value = count;
          localState['cachedTotalUsers'] = count;
          _saveLocalState(localState);
        }
      }, onError: (e) {
        debugPrint('UserStatsService stats stream error: $e');
      });

      final pkg = await PackageInfo.fromPlatform();
      final version = pkg.version.isNotEmpty ? pkg.version : '2.1.0';
      final registered = localState['registered'] == true;
      final installRef = db.collection('installs').doc(installId);

      if (!registered) {
        await _registerNewInstall(db, installRef, statsRef, version);
        localState['registered'] = true;
        localState['lastVersion'] = version;
        await _saveLocalState(localState);
      } else {
        // Lightweight heartbeat / version update
        try {
          await installRef.update({
            'version': version,
            'lastSeenAt': FieldValue.serverTimestamp(),
          });
        } catch (e) {
          // If install doc didn't exist on server for some reason, register it
          if (e.toString().contains('not-found') ||
              e.toString().contains('NOT_FOUND')) {
            await _registerNewInstall(db, installRef, statsRef, version);
          }
        }
      }
    } catch (e) {
      debugPrint('UserStatsService init error: $e');
    }
  }

  Future<void> _registerNewInstall(
    FirebaseFirestore db,
    DocumentReference<Map<String, dynamic>> installRef,
    DocumentReference<Map<String, dynamic>> statsRef,
    String version,
  ) async {
    // 1. Create unique anonymous install record (fails if already exists)
    await installRef.set({
      'platform': _platformName,
      'version': version,
      'createdAt': FieldValue.serverTimestamp(),
      'lastSeenAt': FieldValue.serverTimestamp(),
    });

    // 2. Atomically increment global counter
    await db.runTransaction((tx) async {
      final snap = await tx.get(statsRef);
      if (!snap.exists) {
        tx.set(statsRef, {
          'totalUsers': 1,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        tx.update(statsRef, {
          'totalUsers': FieldValue.increment(1),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }

  Future<void> refreshCount() async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    if (!AnalyticsService().isInitialized) return;
    try {
      final snap =
          await FirebaseFirestore.instance.collection('app_meta').doc('stats').get();
      final count = snap.data()?['totalUsers'];
      if (count is int && count >= 0) {
        totalUsers.value = count;
      }
    } catch (e) {
      debugPrint('UserStatsService refresh error: $e');
    }
  }

  void dispose() {
    _statsSub?.cancel();
  }
}

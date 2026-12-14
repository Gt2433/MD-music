import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:audio_session/audio_session.dart';
import 'settings_repository.dart';
import 'song_edit_service.dart';
import 'default_songs_service.dart';
import 'language_service.dart';

enum SongSortOrder {
  dateAddedDesc, // تاريخ الإضافة (الأحدث أولاً)
  dateAddedAsc,  // تاريخ الإضافة (الأقدم أولاً)
  titleAsc,      // اسم الأغنية (أ - ي)
  titleDesc,     // اسم الأغنية (ي - أ)
  artistAsc,     // اسم الفنان (أ - ي)
  sizeDesc,      // حجم الملف (الأكبر أولاً)
  sizeAsc,       // حجم الملف (الأصغر أولاً)
  durationDesc,  // المدة الزمنية (الأطول أولاً)
  durationAsc,   // المدة الزمنية (الأقصر أولاً)
}

class AudioService extends ChangeNotifier {
  static final AudioService _instance = AudioService._internal();
  factory AudioService() => _instance;
  AudioService._internal() {
    _loadDeletedSongs();
    _initPlayer();
    _initAudioSession();
    SettingsRepository().onSettingChanged.listen((key) {
      if (key == SettingsRepository.keyFilterShortAudios || key == 'reset') {
        loadSongs();
      } else if (key == SettingsRepository.keySongSortOrder) {
        _applySorting();
        notifyListeners();
      }
    });
  }

  static final AndroidLoudnessEnhancer _loudnessEnhancer = AndroidLoudnessEnhancer();
  static final AudioPipeline _pipeline = AudioPipeline(
    androidAudioEffects: [
      _loudnessEnhancer,
    ],
  );

  final OnAudioQuery _audioQuery = OnAudioQuery();
  final AudioPlayer _player = AudioPlayer(audioPipeline: _pipeline);

  final StreamController<int> _sessionResyncController =
      StreamController<int>.broadcast();
  Stream<int> get onSessionEffectsResync => _sessionResyncController.stream;

  void _emitSessionEffectsResync() {
    final sid = _player.androidAudioSessionId;
    if (sid != null && sid > 0) {
      _sessionResyncController.add(sid);
    }
  }

  OnAudioQuery get audioQuery => _audioQuery;
  AudioPlayer get player => _player;
  AndroidLoudnessEnhancer get loudnessEnhancer => _loudnessEnhancer;

  List<SongModel> _allSongs = [];
  List<SongModel> _currentPlaylist = [];
  List<SongModel> _originalPlaylist = [];
  final List<SongModel> _recentlyPlayed = [];
  final Set<int> _favoriteIds = {};
  final Set<int> _deletedSongIds = {};
  ConcatenatingAudioSource? _playlistSource;
  List<int> _loadedPlaylistSongIds = [];

  bool _isSamePlaylistAs(List<SongModel> list) {
    if (_playlistSource == null || _player.audioSource == null) return false;
    if (_loadedPlaylistSongIds.length != list.length) return false;
    for (int i = 0; i < list.length; i++) {
      if (_loadedPlaylistSongIds[i] != list[i].id) return false;
    }
    return true;
  }

  List<SongModel> get allSongs => _allSongs;
  List<SongModel> get currentPlaylist => _currentPlaylist;
  List<SongModel> get originalPlaylist => _originalPlaylist;
  List<SongModel> get recentlyPlayed => _recentlyPlayed;
  Set<int> get favoriteIds => _favoriteIds;
  Set<int> get deletedSongIds => _deletedSongIds;

  SongModel? _currentSong;
  SongModel? get currentSong => _currentSong;

  int _currentIndex = -1;
  int get currentIndex => _currentIndex;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  bool _hasPermission = false;
  bool get hasPermission => _hasPermission;

  bool _isShuffle = false;
  bool get isShuffle => _isShuffle;

  LoopMode _loopMode = LoopMode.off;
  LoopMode get loopMode => _loopMode;

  bool _isTemporarySelectedQueue = false;
  bool get isTemporarySelectedQueue => _isTemporarySelectedQueue;

  double _playbackSpeed = 1.0;
  bool _linkPitchToSpeed = false;
  double? _customPitch;
  double _trackVolume = 1.0;
  double _masterVolumeGain = 1.0;
  double _volumeBoostDb = 0.0;
  double _djLoudnessDb = 0.0;
  double _effectLoudnessDb = 0.0;
  bool _djModeOverride = false;

  Duration? _abLoopStart;
  Duration? _abLoopEnd;
  bool _abLoopEnabled = false;
  bool _isSeekingAbLoop = false;

  double get playbackSpeed => _playbackSpeed;
  bool get linkPitchToSpeed => _linkPitchToSpeed;
  double get currentPitch => _customPitch ?? (_linkPitchToSpeed ? _playbackSpeed : 1.0);
  double get trackVolume => _trackVolume;
  double get effectivePlayerVolume =>
      (_masterVolumeGain * _trackVolume).clamp(0.0, 1.0);
  bool get djModeOverride => _djModeOverride;
  Duration? get abLoopStart => _abLoopStart;
  Duration? get abLoopEnd => _abLoopEnd;
  bool get abLoopEnabled => _abLoopEnabled;

  Future<void> setPlaybackSpeed(double speed) async {
    _playbackSpeed = double.parse(speed.clamp(0.1, 3.0).toStringAsFixed(2));
    try {
      await _player.setSpeed(_playbackSpeed);
      await _applyPitch();
    } catch (e) {
      debugPrint('Error setting playback speed: $e');
    }
    notifyListeners();
  }

  Future<void> setLinkPitchToSpeed(bool link) async {
    _linkPitchToSpeed = link;
    if (link) {
      _customPitch = null;
    }
    await _applyPitch();
    notifyListeners();
  }

  Future<void> setCustomPitch(double? pitch) async {
    _customPitch = pitch == null
        ? null
        : double.parse(pitch.clamp(0.25, 2.5).toStringAsFixed(2));
    if (_customPitch != null) {
      _linkPitchToSpeed = false;
    }
    await _applyPitch();
    notifyListeners();
  }

  Future<void> setTrackVolume(double volume) async {
    _trackVolume = double.parse(volume.clamp(0.0, 1.0).toStringAsFixed(2));
    _preMuteVolume = effectivePlayerVolume;
    try {
      if (!_isMutedForScrubbing) {
        await _player.setVolume(effectivePlayerVolume);
      }
    } catch (e) {
      debugPrint('Error setting track volume: $e');
    }
    notifyListeners();
  }

  Future<void> setMasterVolumeOutput(double acousticGain, double boostDb) async {
    _masterVolumeGain = acousticGain.clamp(0.0, 1.0);
    _volumeBoostDb = boostDb.clamp(0.0, 15.0);
    _preMuteVolume = effectivePlayerVolume;
    try {
      if (!_isMutedForScrubbing) {
        await _player.setVolume(effectivePlayerVolume);
      }
      await _syncCombinedLoudness();
    } catch (e) {
      debugPrint('Error setting master volume output: $e');
    }
  }

  Future<void> _syncCombinedLoudness() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final extraDb = _djModeOverride ? _djLoudnessDb : _effectLoudnessDb;
      final totalDb = (_volumeBoostDb + extraDb).clamp(0.0, 18.0);
      if (totalDb > 0.05) {
        await _loudnessEnhancer.setEnabled(true);
        await _loudnessEnhancer.setTargetGain(totalDb);
      } else {
        await _loudnessEnhancer.setTargetGain(0.0);
        await _loudnessEnhancer.setEnabled(false);
      }
    } catch (e) {
      debugPrint('Error syncing combined loudness: $e');
    }
  }

  Future<void> setDjLoudnessGain(double gainDb) async {
    _djLoudnessDb = gainDb.clamp(0.0, 15.0);
    await _syncCombinedLoudness();
  }

  Future<void> setDjModeOverride(bool active) async {
    _djModeOverride = active;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        if (!active) {
          _djLoudnessDb = 0.0;
          _customPitch = null;
          await _syncCombinedLoudness();
          await applyAudioEffect(_currentEffect);
        }
      } catch (e) {
        debugPrint('Error toggling DJ mode override: $e');
      }
    }
    notifyListeners();
  }

  Future<void> setAbLoop(Duration? start, Duration? end, {bool enabled = true}) async {
    _abLoopStart = start;
    _abLoopEnd = end;
    _abLoopEnabled = enabled && start != null && end != null && end > start;
    if (_abLoopEnabled && _player.position >= _abLoopEnd!) {
      await _player.seek(_abLoopStart!);
    }
    notifyListeners();
  }

  void clearAbLoop() {
    _abLoopStart = null;
    _abLoopEnd = null;
    _abLoopEnabled = false;
    _isSeekingAbLoop = false;
    notifyListeners();
  }

  Future<void> seekBy(Duration offset) async {
    final dur = _player.duration ?? Duration.zero;
    var target = _player.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (dur > Duration.zero && target > dur) target = dur;
    await _player.seek(target);
  }

  // -------------------------------------------------------------
  // Song Sorting Strategy & State
  // -------------------------------------------------------------
  SongSortOrder get currentSortOrder {
    final raw = SettingsRepository().songSortOrder;
    for (final order in SongSortOrder.values) {
      if (order.name == raw) return order;
    }
    return SongSortOrder.dateAddedDesc;
  }

  Future<void> setSortOrder(SongSortOrder order) async {
    await SettingsRepository().setSongSortOrder(order.name);
    _applySorting();
    notifyListeners();
  }

  String get currentSortLabel {
    switch (currentSortOrder) {
      case SongSortOrder.dateAddedDesc:
        return LanguageService().t('sort_date_added_desc');
      case SongSortOrder.dateAddedAsc:
        return LanguageService().t('sort_date_added_asc');
      case SongSortOrder.titleAsc:
        return LanguageService().t('sort_title_asc');
      case SongSortOrder.titleDesc:
        return LanguageService().t('sort_title_desc');
      case SongSortOrder.artistAsc:
        return LanguageService().t('sort_artist_asc');
      case SongSortOrder.sizeDesc:
        return LanguageService().t('sort_size_desc');
      case SongSortOrder.sizeAsc:
        return LanguageService().t('sort_size_asc');
      case SongSortOrder.durationDesc:
        return LanguageService().t('sort_duration_desc');
      case SongSortOrder.durationAsc:
        return LanguageService().t('sort_duration_asc');
    }
  }

  String get currentSortShortLabel {
    switch (currentSortOrder) {
      case SongSortOrder.dateAddedDesc:
        return LanguageService().t('sort_short_date_added');
      case SongSortOrder.dateAddedAsc:
        return LanguageService().t('sort_short_oldest');
      case SongSortOrder.titleAsc:
        return 'A-Z';
      case SongSortOrder.titleDesc:
        return 'Z-A';
      case SongSortOrder.artistAsc:
        return LanguageService().t('sort_short_artist');
      case SongSortOrder.sizeDesc:
        return LanguageService().t('sort_short_size_desc');
      case SongSortOrder.sizeAsc:
        return LanguageService().t('sort_short_size_asc');
      case SongSortOrder.durationDesc:
        return LanguageService().t('sort_short_duration_desc');
      case SongSortOrder.durationAsc:
        return LanguageService().t('sort_short_duration_asc');
    }
  }

  void _applySorting() {
    switch (currentSortOrder) {
      case SongSortOrder.dateAddedDesc:
        _allSongs.sort((a, b) => (b.dateAdded ?? 0).compareTo(a.dateAdded ?? 0));
        break;
      case SongSortOrder.dateAddedAsc:
        _allSongs.sort((a, b) => (a.dateAdded ?? 0).compareTo(b.dateAdded ?? 0));
        break;
      case SongSortOrder.titleAsc:
        _allSongs.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
      case SongSortOrder.titleDesc:
        _allSongs.sort((a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()));
        break;
      case SongSortOrder.artistAsc:
        _allSongs.sort((a, b) => (a.artist ?? '').toLowerCase().compareTo((b.artist ?? '').toLowerCase()));
        break;
      case SongSortOrder.sizeDesc:
        _allSongs.sort((a, b) => b.size.compareTo(a.size));
        break;
      case SongSortOrder.sizeAsc:
        _allSongs.sort((a, b) => a.size.compareTo(b.size));
        break;
      case SongSortOrder.durationDesc:
        _allSongs.sort((a, b) => (b.duration ?? 0).compareTo(a.duration ?? 0));
        break;
      case SongSortOrder.durationAsc:
        _allSongs.sort((a, b) => (a.duration ?? 0).compareTo(b.duration ?? 0));
        break;
    }
  }

  String _currentEffect = 'none';
  String get currentEffect => _currentEffect;

  Future<void> applyAudioEffect(String effectId) async {
    _currentEffect = effectId;
    if (_djModeOverride) {
      notifyListeners();
      return;
    }
    try {
      if (effectId == 'deep_echo') {
        if (!kIsWeb && Platform.isAndroid) {
          try {
            final sid = _player.androidAudioSessionId ?? 0;
            if (sid > 0) {
              await _artworkChannel.invokeMethod('setEqualizerBands', {
                'sessionId': sid,
                'enabled': true,
                'bands': [7.0, 7.0, 2.0, 0.0, -2.0],
                'bassBoost': 350,
              });
            }
            _effectLoudnessDb = 1.2;
            await _syncCombinedLoudness();
          } catch (e) {
            debugPrint('Equalizer hardware effect not available: $e');
          }
        }
        await _applyPitch();
      } else {
        // 'none' - restore natural effect loudness & pitch, and resync EqualizerService
        _effectLoudnessDb = 0.0;
        if (!kIsWeb && Platform.isAndroid) {
          await _syncCombinedLoudness();
        }
        await _applyPitch();
        _emitSessionEffectsResync();
      }
    } catch (e) {
      debugPrint('Error applying audio effect: $e');
    }
    notifyListeners();
  }

  Future<void> _applyPitch() async {
    try {
      if (_customPitch != null) {
        await _player.setPitch(_customPitch!.clamp(0.25, 2.5));
        return;
      }
      if (_currentEffect == 'deep_echo' && !_djModeOverride) {
        final base = _linkPitchToSpeed ? (_playbackSpeed * 0.91) : 0.91;
        await _player.setPitch(base.clamp(0.1, 3.0));
      } else {
        final targetPitch = _linkPitchToSpeed ? _playbackSpeed : 1.0;
        await _player.setPitch(targetPitch.clamp(0.1, 3.0));
      }
    } catch (e) {
      debugPrint('Error setting pitch: $e');
    }
  }

  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      session.becomingNoisyEventStream.listen((_) {
        if (_player.playing) {
          _player.pause();
        }
      });
    } catch (e) {
      debugPrint('AudioSession init error: $e');
    }
  }

  Future<void> _saveLastPlaybackState(Duration pos) async {
    if (_currentSong != null) {
      try {
        final dir = await getApplicationDocumentsDirectory();
        final file = File('${dir.path}/last_playback_state.json');
        await file.writeAsString(jsonEncode({
          'songId': _currentSong!.id,
          'positionMs': pos.inMilliseconds,
        }));
      } catch (_) {}
    }
  }

  void _recordRecentlyPlayed(SongModel song) {
    _recentlyPlayed.removeWhere((s) => s.id == song.id);
    _recentlyPlayed.insert(0, song);
    if (_recentlyPlayed.length > 15) {
      _recentlyPlayed.removeLast();
    }
  }

  void _initPlayer() {
    // Synchronize current song when player advances or switches tracks
    // Priority: verify via source MediaItem tag (unique song ID) to prevent any index drift
    _player.sequenceStateStream.listen((sequenceState) {
      final prevSongId = _currentSong?.id;
      final currentSource = sequenceState.currentSource;
      final tag = currentSource?.tag;
      if (tag is MediaItem) {
        final songId = int.tryParse(tag.id);
        if (songId != null) {
          final matchedIdx = _currentPlaylist.indexWhere((s) => s.id == songId);
          if (matchedIdx != -1) {
            _currentIndex = matchedIdx;
            _currentSong = _currentPlaylist[matchedIdx];
            if (prevSongId != null && prevSongId != _currentSong?.id) {
              clearAbLoop();
            }
            _recordRecentlyPlayed(_currentSong!);
            notifyListeners();
            _syncActiveSongMediaItem(_currentSong!);
            return;
          }
        }
      }

      final index = sequenceState.currentIndex;
      if (index != null && index >= 0 && index < _currentPlaylist.length) {
        _currentIndex = index;
        _currentSong = _currentPlaylist[index];
        if (prevSongId != null && prevSongId != _currentSong?.id) {
          clearAbLoop();
        }
        _recordRecentlyPlayed(_currentSong!);
        notifyListeners();
        _syncActiveSongMediaItem(_currentSong!);
      }
    });

    // Player state (playing, buffering, completed)
    _player.playerStateStream.listen((state) {
      notifyListeners();
      if (state.processingState == ProcessingState.completed) {
        _handleTrackCompleted();
      }
    });

    // Position listener for last playback state tracking & DJ A-B Loop
    _player.positionStream.listen((pos) {
      _saveLastPlaybackState(pos);
      if (_abLoopEnabled &&
          _abLoopStart != null &&
          _abLoopEnd != null &&
          _abLoopEnd! > _abLoopStart! &&
          pos >= _abLoopEnd! &&
          !_isSeekingAbLoop) {
        _isSeekingAbLoop = true;
        _player.seek(_abLoopStart!).whenComplete(() {
          _isSeekingAbLoop = false;
        });
      }
    });

    _player.durationStream.listen((_) {
      notifyListeners();
    });
  }

  Future<bool> checkAndRequestPermissions() async {
    bool permissionGranted = false;

    if (!kIsWeb && Platform.isAndroid) {
      // 1. Request POST_NOTIFICATIONS (Android 13+)
      final notifStatus = await Permission.notification.status;
      if (!notifStatus.isGranted) {
        await Permission.notification.request();
      }

      // 2. Request Audio / Storage
      final audioStatus = await Permission.audio.status;
      if (audioStatus.isGranted) {
        permissionGranted = true;
      } else {
        final storageStatus = await Permission.storage.status;
        if (storageStatus.isGranted) {
          permissionGranted = true;
        } else {
          // Request audio permission first (Android 13+)
          final audioReq = await Permission.audio.request();
          if (audioReq.isGranted) {
            permissionGranted = true;
          } else {
            // Fallback for Android 12 and below
            final storageReq = await Permission.storage.request();
            if (storageReq.isGranted) {
              permissionGranted = true;
            }
          }
        }
      }

      // Also ensure on_audio_query's internal check passes
      final queryStatus = await _audioQuery.permissionsStatus();
      if (!queryStatus && !permissionGranted) {
        permissionGranted = await _audioQuery.permissionsRequest();
      }
    } else {
      permissionGranted = true;
    }

    _hasPermission = permissionGranted;
    notifyListeners();

    if (_hasPermission) {
      await loadSongs();
    }

    return _hasPermission;
  }

  List<SongModel> _filterSongs(List<SongModel> songs) {
    final filterShort = SettingsRepository().filterShortAudios;
    return songs.where((s) {
      if (_deletedSongIds.contains(s.id)) return false;
      if (filterShort) {
        final dur = s.duration;
        // Ignore audio clips shorter than 60 seconds (60,000 ms - e.g. WhatsApp voice notes, ringtones)
        if (dur != null && dur > 0 && dur < 60000) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  Future<Map<String, int>> rescanLibrary() async {
    _isLoading = true;
    notifyListeners();
    try {
      final oldCount = _allSongs.length;
      List<SongModel> songs = [];
      if (!kIsWeb) {
        songs = await _audioQuery.querySongs(
          sortType: SongSortType.DATE_ADDED,
          orderType: OrderType.DESC_OR_GREATER,
          uriType: UriType.EXTERNAL,
          ignoreCase: true,
        );
      }
      final userSongs = _filterSongs(songs);
      if (userSongs.isEmpty) {
        _allSongs = List<SongModel>.from(DefaultSongsService().defaultSongs);
      } else {
        _allSongs = userSongs;
      }
      _applySorting();
      final added = (_allSongs.length - oldCount).clamp(0, 999999);
      final removed = (oldCount - _allSongs.length).clamp(0, 999999);
      return {'total': _allSongs.length, 'added': added, 'removed': removed};
    } catch (e) {
      debugPrint('Error rescanning library: $e');
      if (_allSongs.isEmpty) {
        _allSongs = List<SongModel>.from(DefaultSongsService().defaultSongs);
      }
      return {'total': _allSongs.length, 'added': 0, 'removed': 0};
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> loadSongs() async {
    _isLoading = true;
    notifyListeners();

    try {
      List<SongModel> songs = [];
      if (!kIsWeb) {
        songs = await _audioQuery.querySongs(
          sortType: SongSortType.DATE_ADDED,
          orderType: OrderType.DESC_OR_GREATER,
          uriType: UriType.EXTERNAL,
          ignoreCase: true,
        );
      }

      final userSongs = _filterSongs(songs);
      if (userSongs.isEmpty) {
        _allSongs = List<SongModel>.from(DefaultSongsService().defaultSongs);
      } else {
        _allSongs = userSongs;
      }
      _applySorting();
    } catch (e) {
      debugPrint('Error loading songs: $e');
      if (_allSongs.isEmpty) {
        _allSongs = List<SongModel>.from(DefaultSongsService().defaultSongs);
        _applySorting();
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }


  Uri? _fallbackArtworkUriCache;

  Future<Uri?> _getFallbackArtworkUri() async {
    if (_fallbackArtworkUriCache != null) return _fallbackArtworkUriCache;
    try {
      final tempDir = await getTemporaryDirectory();
      final fallbackFile = File('${tempDir.path}/app_icon_art.png');
      if (await fallbackFile.exists() && await fallbackFile.length() > 0) {
        _fallbackArtworkUriCache = Uri.file(fallbackFile.path);
        return _fallbackArtworkUriCache;
      }
      final byteData = await rootBundle.load('assets/images/app_icon.png');
      await fallbackFile.writeAsBytes(byteData.buffer.asUint8List());
      _fallbackArtworkUriCache = Uri.file(fallbackFile.path);
      return _fallbackArtworkUriCache;
    } catch (e) {
      debugPrint('Error getting fallback artwork URI: $e');
      return null;
    }
  }

  static const MethodChannel _artworkChannel = MethodChannel('com.mbd.music/artwork');
  final Map<int, Uint8List?> _artworkBytesCache = {};

  void updateArtworkCache(int songId, Uint8List? bytes) {
    if (bytes != null) {
      _artworkBytesCache[songId] = bytes;
    } else {
      _artworkBytesCache.remove(songId);
    }
    notifyListeners();
  }

  Future<Uint8List?> getSongArtworkBytes(int songId, {String? filePath}) async {
    if (_artworkBytesCache.containsKey(songId) && _artworkBytesCache[songId] != null) {
      return _artworkBytesCache[songId];
    }

    // 0. Check custom artwork edited via SongEditService or Default MD Music songs
    final customArt = SongEditService().getCustomArtworkPath(songId) ??
        DefaultSongsService().getCoverPath(songId);
    if (customArt != null && !kIsWeb && File(customArt).existsSync()) {
      try {
        final bytes = await File(customArt).readAsBytes();
        if (bytes.isNotEmpty) {
          _artworkBytesCache[songId] = bytes;
          return bytes;
        }
      } catch (_) {}
    }

    // 1. Try to extract original embedded artwork directly from audio file
    String? path = filePath;
    if (path == null) {
      for (final s in _allSongs) {
        if (s.id == songId) {
          path = s.data;
          break;
        }
      }
    }

    if (path != null && path.isNotEmpty) {
      try {
        final dynamic rawBytes = await _artworkChannel.invokeMethod('getEmbeddedArtwork', {'path': path});
        if (rawBytes != null) {
          final Uint8List embeddedBytes = rawBytes is Uint8List ? rawBytes : Uint8List.fromList(List<int>.from(rawBytes));
          if (embeddedBytes.isNotEmpty) {
            _artworkBytesCache[songId] = embeddedBytes;
            try {
              final tempDir = await getTemporaryDirectory();
              final artFile = File('${tempDir.path}/artwork_$songId.jpg');
              await artFile.writeAsBytes(embeddedBytes, flush: true);
            } catch (_) {}
            return embeddedBytes;
          }
        }
      } catch (e) {
        debugPrint('Error getting embedded artwork from file $path: $e');
      }
    }

    // 2. Query MediaStore for ArtworkType.AUDIO with sizes [500, 300, 200]
    for (final size in [500, 300, 200]) {
      try {
        final bytes = await _audioQuery.queryArtwork(
          songId,
          ArtworkType.AUDIO,
          format: ArtworkFormat.JPEG,
          size: size,
          quality: 95,
        );
        if (bytes != null && bytes.isNotEmpty) {
          _artworkBytesCache[songId] = bytes;
          try {
            final tempDir = await getTemporaryDirectory();
            final artFile = File('${tempDir.path}/artwork_$songId.jpg');
            await artFile.writeAsBytes(bytes, flush: true);
          } catch (_) {}
          return bytes;
        }
      } catch (e) {
        debugPrint('Error querying audio artwork for ID $songId at size $size: $e');
      }
    }

    // 3. Fallback: Query MediaStore for ArtworkType.ALBUM using song's albumId
    SongModel? matchedSong;
    for (final s in _allSongs) {
      if (s.id == songId) {
        matchedSong = s;
        break;
      }
    }
    if (matchedSong?.albumId != null) {
      for (final size in [500, 300, 200]) {
        try {
          final bytes = await _audioQuery.queryArtwork(
            matchedSong!.albumId!,
            ArtworkType.ALBUM,
            format: ArtworkFormat.JPEG,
            size: size,
            quality: 95,
          );
          if (bytes != null && bytes.isNotEmpty) {
            _artworkBytesCache[songId] = bytes;
            try {
              final tempDir = await getTemporaryDirectory();
              final artFile = File('${tempDir.path}/artwork_$songId.jpg');
              await artFile.writeAsBytes(bytes, flush: true);
            } catch (_) {}
            return bytes;
          }
        } catch (_) {}
      }
    }

    return null;
  }

  final Map<int, Uri> _songArtworkUriCache = {};

  Future<Uri?> _getSongArtworkUri(SongModel song) async {
    // 0. Check custom artwork edited via SongEditService or Default MD Music songs
    final customArt = SongEditService().getCustomArtworkPath(song.id) ??
        DefaultSongsService().getCoverPath(song.id);
    if (customArt != null && !kIsWeb && File(customArt).existsSync()) {
      final uri = Uri.file(customArt);
      _songArtworkUriCache[song.id] = uri;
      return uri;
    }

    if (_songArtworkUriCache.containsKey(song.id)) {
      final cachedUri = _songArtworkUriCache[song.id];
      if (cachedUri != null && !cachedUri.path.contains('app_icon_art')) {
        return cachedUri;
      }
    }

    try {
      final tempDir = await getTemporaryDirectory();
      final artFile = File('${tempDir.path}/artwork_${song.id}.jpg');
      if (await artFile.exists() && (await artFile.length()) > 200) {
        final uri = Uri.file(artFile.path);
        _songArtworkUriCache[song.id] = uri;
        return uri;
      }

      final bytes = await getSongArtworkBytes(song.id, filePath: song.data);
      if (bytes != null && bytes.isNotEmpty) {
        await artFile.writeAsBytes(bytes, flush: true);
        final uri = Uri.file(artFile.path);
        _songArtworkUriCache[song.id] = uri;
        return uri;
      }
    } catch (e) {
      debugPrint('Error getting artwork URI for song ${song.title}: $e');
    }

    final fallback = await _getFallbackArtworkUri();
    return fallback;
  }

  MediaItem createMediaItemForSong(SongModel song, {Uri? artUri}) {
    final String title = SongEditService().getDisplayTitle(song);
    final String artist = SongEditService().getDisplayArtist(song);
    final String album = (song.album != null && song.album!.trim().isNotEmpty)
        ? song.album!.trim()
        : 'MD Music';

    final extras = <String, dynamic>{};
    if (artUri != null && artUri.isScheme('file')) {
      extras['artCacheFile'] = artUri.toFilePath();
    }

    return MediaItem(
      id: '${song.id}',
      album: album,
      title: title,
      artist: artist,
      duration: Duration(milliseconds: song.duration ?? 0),
      artUri: artUri,
      extras: extras.isNotEmpty ? extras : null,
    );
  }

  Future<void> _syncActiveSongMediaItem(SongModel song) async {
    try {
      final artUri = await _getSongArtworkUri(song);
      if (_currentSong?.id == song.id) {
        final item = createMediaItemForSong(song, artUri: artUri);
        JustAudioBackground.setMediaItem(item);
      }
    } catch (e) {
      debugPrint('Error syncing active song media item: $e');
    }
  }

  AudioSource _createAudioSource(SongModel song, {Uri? artUri}) {
    if (song.data.startsWith('assets/')) {
      return AudioSource.asset(
        song.data,
        tag: createMediaItemForSong(song, artUri: artUri),
      );
    }
    final uri = (song.uri != null && song.uri!.isNotEmpty)
        ? Uri.parse(song.uri!)
        : Uri.file(song.data);

    return AudioSource.uri(
      uri,
      tag: createMediaItemForSong(song, artUri: artUri),
    );
  }

  Future<void> playWithShuffle(List<SongModel> playlist, {SongModel? initialSong}) async {
    if (playlist.isEmpty) return;
    _isShuffle = true;
    _originalPlaylist = List.from(playlist);

    final list = List<SongModel>.from(playlist);
    final chosen = initialSong ?? (List<SongModel>.from(list)..shuffle()).first;

    final remaining = list.where((s) => s.id != chosen.id).toList()..shuffle();
    final queue = [chosen, ...remaining];

    await playSong(chosen, playlist: queue, preserveShuffleOrder: true);
  }

  /// Plays ONLY the selected songs strictly in the sequential order they were selected
  /// in a temporary looping album/playlist. When all selected songs finish, it loops
  /// back to the first selected song and repeats continuously.
  Future<void> playSelectedSongsQueue(List<SongModel> selectedSongs) async {
    if (selectedSongs.isEmpty) return;

    _isTemporarySelectedQueue = true;

    // 1. Maintain exact sequential order chosen by the user
    final orderedList = List<SongModel>.from(selectedSongs);

    // 2. Disable shuffle to preserve exact 1-to-N selection order
    _isShuffle = false;

    // 3. Set loop mode to ALL so when queue reaches the end it wraps to the first selected song
    _loopMode = LoopMode.all;
    _player.setLoopMode(LoopMode.off);

    // 4. Update playlists to ONLY contain these selected songs
    _originalPlaylist = List.from(orderedList);
    _currentPlaylist = List.from(orderedList);
    _currentIndex = 0;

    // 5. Play from the first selected song
    await playSong(
      orderedList.first,
      playlist: orderedList,
      preserveShuffleOrder: true,
    );
  }

  /// Checks whether [songId] is queued as the very next song in the active playlist
  bool isNextSong(int songId) {
    if (_currentSong == null || _currentPlaylist.isEmpty) return false;
    final nextIdx = _currentIndex + 1;
    if (nextIdx >= 0 && nextIdx < _currentPlaylist.length) {
      return _currentPlaylist[nextIdx].id == songId;
    }
    return false;
  }

  /// Sets [song] to play immediately after the currently playing song ("التشغيل التالي").
  /// When the current song finishes or when user taps "next", this song will play next.
  Future<void> setAsNextSong(SongModel song) async {
    // If no song is loaded yet, simply play it
    if (_currentSong == null) {
      await playSong(song);
      return;
    }

    // If it's already the currently playing song, do nothing
    if (_currentSong!.id == song.id) {
      return;
    }

    // If repeat one is on, switch to repeat all so it actually advances to next track
    if (_loopMode == LoopMode.one) {
      _loopMode = LoopMode.all;
    }

    // Refresh valid current index
    if (_currentIndex < 0 || _currentIndex >= _currentPlaylist.length) {
      final found = _currentPlaylist.indexWhere((s) => s.id == _currentSong!.id);
      _currentIndex = found != -1 ? found : 0;
    }

    final int targetInsertIndex = _currentIndex + 1;
    final int existingIdx = _currentPlaylist.indexWhere((s) => s.id == song.id);

    // If it is already immediately next, done!
    if (existingIdx == targetInsertIndex) {
      notifyListeners();
      return;
    }

    try {
      final fallbackUri = await _getFallbackArtworkUri();
      final artUri = await _getSongArtworkUri(song);
      final newSource = _createAudioSource(
        song,
        artUri: _songArtworkUriCache[song.id] ?? artUri ?? fallbackUri,
      );

      if (existingIdx != -1) {
        // Song is already somewhere in _currentPlaylist
        if (_playlistSource != null && _playlistSource!.length == _currentPlaylist.length) {
          // Remove from old position and insert at new position in ConcatenatingAudioSource
          _currentPlaylist.removeAt(existingIdx);
          _loadedPlaylistSongIds.removeAt(existingIdx);

          if (existingIdx < _currentIndex) {
            _currentIndex--;
          }
          final int adjustedInsertPos = _currentIndex + 1;

          _currentPlaylist.insert(adjustedInsertPos, song);
          _loadedPlaylistSongIds.insert(adjustedInsertPos, song.id);

          await _playlistSource!.removeAt(existingIdx);
          await _playlistSource!.insert(adjustedInsertPos, newSource);
        } else {
          _currentPlaylist.removeAt(existingIdx);
          _loadedPlaylistSongIds.removeAt(existingIdx);
          if (existingIdx < _currentIndex) {
            _currentIndex--;
          }
          final int adjustedInsertPos = _currentIndex + 1;
          _currentPlaylist.insert(adjustedInsertPos, song);
          _loadedPlaylistSongIds.insert(adjustedInsertPos, song.id);
          await _rebuildPlaylistSourcePreservingCurrent();
        }
      } else {
        // Song is NOT currently in _currentPlaylist (e.g. from search or another album)
        _currentPlaylist.insert(targetInsertIndex, song);
        _loadedPlaylistSongIds.insert(targetInsertIndex, song.id);

        if (_playlistSource != null) {
          await _playlistSource!.insert(targetInsertIndex, newSource);
        } else {
          await _rebuildPlaylistSourcePreservingCurrent();
        }
      }
    } catch (e) {
      debugPrint('Error setting song as next: $e, rebuilding playlist source fallback');
      await _rebuildPlaylistSourcePreservingCurrent();
    }

    notifyListeners();
  }

  Future<void> _rebuildPlaylistSourcePreservingCurrent() async {
    try {
      if (_currentSong == null || _currentPlaylist.isEmpty) return;
      final currentPos = _player.position;
      final isPlaying = _player.playing;
      final fallbackUri = await _getFallbackArtworkUri();

      final sources = <AudioSource>[];
      for (final s in _currentPlaylist) {
        final sArtUri = _songArtworkUriCache[s.id] ?? fallbackUri;
        sources.add(_createAudioSource(s, artUri: sArtUri));
      }

      final newPlaylistSource = ConcatenatingAudioSource(children: sources);
      _playlistSource = newPlaylistSource;
      _loadedPlaylistSongIds = _currentPlaylist.map((s) => s.id).toList();

      await _player.setAudioSource(
        newPlaylistSource,
        initialIndex: _currentIndex,
        initialPosition: currentPos,
      );

      if (_playbackSpeed != 1.0) {
        await _player.setSpeed(_playbackSpeed);
      }
      await _applyPitch();

      if (isPlaying) {
        await _player.play();
      }
      _emitSessionEffectsResync();
    } catch (e) {
      debugPrint('Error rebuilding playlist source: $e');
    }
  }

  Future<void> playSong(
    SongModel song, {
    List<SongModel>? playlist,
    bool preserveShuffleOrder = false,
  }) async {
    final list = playlist ?? (_allSongs.isNotEmpty ? _allSongs : [song]);

    if (!preserveShuffleOrder) {
      _isTemporarySelectedQueue = false;
      _originalPlaylist = List.from(list);
      if (_isShuffle && list.length > 1) {
        // Guaranteed non-repeating shuffle queue:
        // The clicked song plays first, all remaining songs are shuffled
        final remaining = list.where((s) => s.id != song.id).toList()..shuffle();
        _currentPlaylist = [song, ...remaining];
        _currentIndex = 0;
      } else {
        _currentPlaylist = List.from(list);
        final index = _currentPlaylist.indexWhere((s) => s.id == song.id);
        _currentIndex = index != -1 ? index : 0;
      }
    } else {
      _currentPlaylist = List.from(list);
      final index = _currentPlaylist.indexWhere((s) => s.id == song.id);
      _currentIndex = index != -1 ? index : 0;
    }

    final targetIndex = _currentIndex;
    _currentSong = _currentPlaylist[targetIndex];

    // Add to recently played (keep up to 15)
    _recentlyPlayed.removeWhere((s) => s.id == song.id);
    _recentlyPlayed.insert(0, song);
    if (_recentlyPlayed.length > 15) {
      _recentlyPlayed.removeLast();
    }

    notifyListeners();

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final notifStatus = await Permission.notification.status;
        if (!notifStatus.isGranted) {
          await Permission.notification.request();
        }
      } catch (_) {}
    }

    try {
      final fallbackUri = await _getFallbackArtworkUri();
      final artUri = await _getSongArtworkUri(song);

      // Check if the current playlist is already active
      final isSamePlaylist = _isSamePlaylistAs(list) && !preserveShuffleOrder && !_isShuffle;

      if (isSamePlaylist && _player.audioSource != null) {
        await _player.seek(Duration.zero, index: targetIndex);
        if (_playbackSpeed != 1.0) {
          await _player.setSpeed(_playbackSpeed);
        }
        await _applyPitch();
        await _player.play();
        _syncActiveSongMediaItem(song);
        _emitSessionEffectsResync();
      } else {
        final sources = <AudioSource>[];
        for (final s in _currentPlaylist) {
          final sArtUri = _songArtworkUriCache[s.id] ?? (s.id == song.id ? artUri : fallbackUri);
          sources.add(_createAudioSource(
            s,
            artUri: sArtUri,
          ));
        }

        final playlistSource = ConcatenatingAudioSource(children: sources);
        _playlistSource = playlistSource;
        _loadedPlaylistSongIds = _currentPlaylist.map((s) => s.id).toList();
        await _player.setAudioSource(playlistSource, initialIndex: targetIndex);
        if (_playbackSpeed != 1.0) {
          await _player.setSpeed(_playbackSpeed);
        }
        await _applyPitch();
        await _player.play();
        _syncActiveSongMediaItem(song);
        _emitSessionEffectsResync();
      }
    } catch (e) {
      debugPrint('Error playing song with playlist: $e');
      // Direct single-track fallback
      try {
        _playlistSource = null;
        _loadedPlaylistSongIds = [song.id];
        final artUri = await _getSongArtworkUri(song);
        final singleSource = _createAudioSource(song, artUri: artUri);
        await _player.setAudioSource(singleSource);
        if (_playbackSpeed != 1.0) {
          await _player.setSpeed(_playbackSpeed);
        }
        await _applyPitch();
        await _player.play();
        _syncActiveSongMediaItem(song);
        _emitSessionEffectsResync();
      } catch (e2) {
        debugPrint('Direct fallback error: $e2');
      }
    }
  }

  Future<void> togglePlayPause() async {
    if (_player.playing) {
      await _player.pause();
    } else {
      if (_currentSong != null) {
        await _player.play();
      } else if (_allSongs.isNotEmpty) {
        await playSong(_allSongs.first);
      }
    }
  }

  Future<void> _handleTrackCompleted() async {
    if (_loopMode == LoopMode.one) {
      await _player.seek(Duration.zero);
      await _player.play();
    } else if (_loopMode == LoopMode.all) {
      if (_isShuffle && _originalPlaylist.length > 1) {
        await _startNewShuffleCycle();
      } else if (_currentPlaylist.isNotEmpty) {
        await _player.seek(Duration.zero, index: 0);
        await _player.play();
      }
    } else {
      // LoopMode.off: All songs in the album / playlist have been played once!
      // Do not repeat any song; stop playback cleanly.
      await _player.pause();
      if (_currentPlaylist.isNotEmpty) {
        await _player.seek(Duration.zero, index: 0);
      }
    }
  }

  Future<void> _startNewShuffleCycle() async {
    if (_originalPlaylist.isEmpty) return;
    final lastSongId = _currentSong?.id;
    final newShuffled = List<SongModel>.from(_originalPlaylist)..shuffle();

    // Ensure the first song of the new cycle is not identical to the last song
    if (newShuffled.length > 1 && newShuffled.first.id == lastSongId) {
      final item = newShuffled.removeAt(0);
      newShuffled.add(item);
    }

    await playSong(newShuffled.first, playlist: newShuffled, preserveShuffleOrder: true);
  }

  Future<void> playNext() async {
    if (_currentPlaylist.isEmpty && _allSongs.isEmpty) return;

    if (_player.playing) {
      await _player.setVolume((effectivePlayerVolume * 0.3).clamp(0.0, 1.0));
      await Future.delayed(const Duration(milliseconds: 150));
      await _player.setVolume(effectivePlayerVolume);
    }

    if (_player.hasNext) {
      await _player.seekToNext();
      if (!_player.playing) {
        await _player.play();
      }
    } else {
      // Reached the end of the current queue (all songs played)
      if (_loopMode == LoopMode.all) {
        if (_isShuffle && _originalPlaylist.length > 1) {
          await _startNewShuffleCycle();
        } else if (_currentPlaylist.isNotEmpty) {
          await _player.seek(Duration.zero, index: 0);
          await _player.play();
        }
      } else {
        // LoopMode.off: Stopped after playing all songs
        if (_currentPlaylist.isNotEmpty) {
          await _player.seek(Duration.zero, index: 0);
        }
        await _player.pause();
      }
    }
  }

  Future<void> playPrevious() async {
    if (_currentPlaylist.isEmpty && _allSongs.isEmpty) return;

    if (_player.playing) {
      await _player.setVolume((effectivePlayerVolume * 0.3).clamp(0.0, 1.0));
      await Future.delayed(const Duration(milliseconds: 150));
      await _player.setVolume(effectivePlayerVolume);
    }

    // If played more than 3 seconds, restart current track
    if (_player.position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      return;
    }

    if (_player.hasPrevious) {
      await _player.seekToPrevious();
    } else if (_currentPlaylist.isNotEmpty) {
      // Wrap to end
      await _player.seek(Duration.zero, index: _currentPlaylist.length - 1);
    }
    if (!_player.playing) {
      await _player.play();
    }
  }

  double _preMuteVolume = 1.0;
  bool _isMutedForScrubbing = false;

  Future<void> setScrubbingMuted(bool muted) async {
    try {
      if (muted && !_isMutedForScrubbing) {
        _isMutedForScrubbing = true;
        _preMuteVolume = _player.volume;
        await _player.setVolume(0.0);
      } else if (!muted && _isMutedForScrubbing) {
        _isMutedForScrubbing = false;
        await _player.setVolume(_preMuteVolume > 0 ? _preMuteVolume : 1.0);
      }
    } catch (e) {
      debugPrint('Error setting scrubbing mute: $e');
    }
  }

  Future<void> seek(Duration position) async {
    await _player.seek(position);
  }

  Future<void> toggleShuffle() async {
    _isShuffle = !_isShuffle;

    if (_currentPlaylist.isEmpty) {
      notifyListeners();
      return;
    }

    final current = _currentSong;
    if (_isShuffle) {
      // Shuffle activated:
      // Keep current song at index 0, shuffle remaining songs from _originalPlaylist
      final baseList = _originalPlaylist.isNotEmpty ? _originalPlaylist : _currentPlaylist;
      _originalPlaylist = List.from(baseList);

      if (current != null && baseList.length > 1) {
        final remaining = baseList.where((s) => s.id != current.id).toList()..shuffle();
        final newQueue = [current, ...remaining];
        final currentPos = _player.position;
        final wasPlaying = _player.playing;

        _currentPlaylist = newQueue;
        _currentIndex = 0;
        await _loadActivePlaylist(
          initialIndex: 0,
          initialPosition: currentPos,
          autoPlay: wasPlaying,
        );
      }
    } else {
      // Shuffle deactivated:
      // Restore original playlist order and seek to current song
      if (_originalPlaylist.isNotEmpty && current != null) {
        final origIndex = _originalPlaylist.indexWhere((s) => s.id == current.id);
        final targetIndex = origIndex != -1 ? origIndex : 0;
        final currentPos = _player.position;
        final wasPlaying = _player.playing;

        _currentPlaylist = List.from(_originalPlaylist);
        _currentIndex = targetIndex;
        await _loadActivePlaylist(
          initialIndex: targetIndex,
          initialPosition: currentPos,
          autoPlay: wasPlaying,
        );
      }
    }

    notifyListeners();
  }

  Future<void> _loadActivePlaylist({
    required int initialIndex,
    Duration initialPosition = Duration.zero,
    bool autoPlay = true,
  }) async {
    try {
      final fallbackUri = await _getFallbackArtworkUri();
      final sources = <AudioSource>[];
      for (int i = 0; i < _currentPlaylist.length; i++) {
        final s = _currentPlaylist[i];
        final sArtUri = _songArtworkUriCache[s.id] ?? fallbackUri;
        sources.add(_createAudioSource(s, artUri: sArtUri));
      }

      final playlistSource = ConcatenatingAudioSource(children: sources);
      _playlistSource = playlistSource;
      _loadedPlaylistSongIds = _currentPlaylist.map((s) => s.id).toList();
      await _player.setAudioSource(
        playlistSource,
        initialIndex: initialIndex,
        initialPosition: initialPosition,
      );

      if (_playbackSpeed != 1.0) {
        await _player.setSpeed(_playbackSpeed);
      }
      await _applyPitch();
      if (autoPlay) {
        await _player.play();
      }
      _emitSessionEffectsResync();
    } catch (e) {
      debugPrint('Error reloading active playlist: $e');
    }
  }

  void toggleLoop() {
    if (_loopMode == LoopMode.off) {
      _loopMode = LoopMode.all;
    } else if (_loopMode == LoopMode.all) {
      _loopMode = LoopMode.one;
    } else {
      _loopMode = LoopMode.off;
    }

    // For single track loop, use player's native loop mode
    if (_loopMode == LoopMode.one) {
      _player.setLoopMode(LoopMode.one);
    } else {
      // Handled cleanly in queue logic to ensure non-repeating shuffle cycles
      _player.setLoopMode(LoopMode.off);
    }
    notifyListeners();
  }

  void toggleFavorite(int songId) {
    if (_favoriteIds.contains(songId)) {
      _favoriteIds.remove(songId);
    } else {
      _favoriteIds.add(songId);
    }
    notifyListeners();
  }

  bool isFavorite(int songId) {
    return _favoriteIds.contains(songId);
  }

  String formatDuration(int? milliseconds) {
    if (milliseconds == null || milliseconds <= 0) return '00:00';
    final totalSeconds = (milliseconds / 1000).round();
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    final minutesStr = minutes.toString().padLeft(2, '0');
    final secondsStr = seconds.toString().padLeft(2, '0');
    return '$minutesStr:$secondsStr';
  }

  Future<File> _getDeletedFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/deleted_songs.json');
  }

  Future<void> _loadDeletedSongs() async {
    try {
      final file = await _getDeletedFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        final List<dynamic> list = jsonDecode(content);
        for (var item in list) {
          if (item is int) {
            _deletedSongIds.add(item);
          } else if (item is num) {
            _deletedSongIds.add(item.toInt());
          }
        }
      }
    } catch (e) {
      debugPrint('Error loading deleted songs: $e');
    }
  }

  Future<void> _saveDeletedSongs() async {
    try {
      final file = await _getDeletedFile();
      await file.writeAsString(jsonEncode(_deletedSongIds.toList()));
    } catch (e) {
      debugPrint('Error saving deleted songs: $e');
    }
  }

  Future<bool> deleteSong(SongModel song) async {
    try {
      // 1. Try native platform deletion (MediaStore & physical phone file)
      try {
        await _artworkChannel.invokeMethod<bool>('deleteAudio', {
          'path': song.data,
          'id': song.id,
        });
      } catch (e) {
        debugPrint('Native delete audio error: $e');
      }

      // 2. Direct file deletion fallback
      try {
        final file = File(song.data);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (e) {
        debugPrint('File system delete skipped: $e');
      }

      final deletedIndexInCurrent = _currentPlaylist.indexWhere((s) => s.id == song.id);
      final isCurrentlyPlaying = _currentSong?.id == song.id;

      // 3. Mark as deleted permanently
      _deletedSongIds.add(song.id);
      await _saveDeletedSongs();

      // 4. Remove from all active lists
      _allSongs.removeWhere((s) => s.id == song.id);
      _currentPlaylist.removeWhere((s) => s.id == song.id);
      _originalPlaylist.removeWhere((s) => s.id == song.id);
      _recentlyPlayed.removeWhere((s) => s.id == song.id);
      _favoriteIds.remove(song.id);

      // Invalidate playlist source so subsequent playback builds a clean aligned queue
      _playlistSource = null;
      _loadedPlaylistSongIds = [];

      // 5. Handle player audio source synchronization
      if (_currentPlaylist.isEmpty) {
        _currentSong = null;
        _currentIndex = -1;
        await _player.stop();
      } else if (isCurrentlyPlaying) {
        await _player.stop();
        // Play the song that took over the deleted position, or first if at end
        final nextIndex = (deletedIndexInCurrent != -1 && deletedIndexInCurrent < _currentPlaylist.length)
            ? deletedIndexInCurrent
            : 0;
        final nextSong = _currentPlaylist[nextIndex];
        await playSong(nextSong, playlist: _currentPlaylist, preserveShuffleOrder: _isShuffle);
      } else {
        // If not playing, keep existing playback alive and update audio source
        if (_player.audioSource is ConcatenatingAudioSource && deletedIndexInCurrent != -1) {
          try {
            await (_player.audioSource as ConcatenatingAudioSource).removeAt(deletedIndexInCurrent);
          } catch (_) {}
        }
        if (_currentSong != null) {
          _currentIndex = _currentPlaylist.indexWhere((s) => s.id == _currentSong!.id);
        }
      }

      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Error deleting song: $e');
      return false;
    }
  }

  Future<int> deleteMultipleSongs(List<SongModel> songs) async {
    int deleted = 0;
    for (final song in songs) {
      final success = await deleteSong(song);
      if (success) {
        deleted++;
      }
    }
    return deleted;
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }
}

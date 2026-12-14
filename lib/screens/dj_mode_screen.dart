import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/analytics_service.dart';
import '../services/audio_service.dart';
import '../services/dj_service.dart';
import '../services/dj_sfx_service.dart';
import '../services/language_service.dart';
import '../services/song_edit_service.dart';
import '../theme/app_theme.dart';
import '../widgets/query_artwork_or_fallback.dart';

class DjModeScreen extends StatefulWidget {
  final bool wasLandscape;

  const DjModeScreen({super.key, this.wasLandscape = false});

  static Future<void> show(BuildContext context) {
    final wasLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    return Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (ctx, anim, secAnim) =>
            DjModeScreen(wasLandscape: wasLandscape),
        transitionsBuilder: (ctx, anim, secAnim, child) {
          return FadeTransition(opacity: anim, child: child);
        },
      ),
    );
  }

  @override
  State<DjModeScreen> createState() => _DjModeScreenState();
}

class _DjModeScreenState extends State<DjModeScreen>
    with SingleTickerProviderStateMixin {
  final DjService _dj = DjService();
  final AudioService _audio = AudioService();
  final DjSfxService _sfx = DjSfxService();

  late final AnimationController _spinController;
  double _jogAngleOffset = 0.0;
  bool _isScratching = false;
  int _scratchDeltaSec = 0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
    _syncSpinState();
    _audio.addListener(_syncSpinState);
    AnalyticsService().logDjModeOpened();
  }

  void _syncSpinState() {
    if (!mounted) return;
    final playing = _audio.player.playing && !_isScratching;
    if (playing && !_spinController.isAnimating) {
      _spinController.repeat();
    } else if (!playing && _spinController.isAnimating) {
      _spinController.stop();
    }
  }

  void _restoreOrientation() {
    if (widget.wasLandscape) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      AppTheme.updateSystemUIOverlay();
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  @override
  void dispose() {
    _audio.removeListener(_syncSpinState);
    _spinController.dispose();
    _restoreOrientation();
    super.dispose();
  }

  String _fmt(Duration d) {
    final total = d.inSeconds.clamp(0, 359999);
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppTheme.accentColor;
    final isDark = AppTheme.isDark;

    return Directionality(
      textDirection: LanguageService().textDirection,
      child: Scaffold(
        backgroundColor: isDark ? const Color(0xFF06090F) : const Color(0xFFF1F5F9),
        body: AnimatedBuilder(
          animation: Listenable.merge([_dj, _audio, _sfx]),
          builder: (context, _) {
            final song = _audio.currentSong;
            final isEnabled = _dj.enabled;

            return Stack(
              fit: StackFit.expand,
              children: [
                // Subtle ambient glow background
                Container(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.topCenter,
                      radius: 1.4,
                      colors: [
                        accent.withOpacity(isEnabled ? 0.16 : 0.06),
                        isDark
                            ? const Color(0xFF070B12)
                            : const Color(0xFFE2E8F0),
                      ],
                    ),
                  ),
                ),

                SafeArea(
                  child: Column(
                    children: [
                      _buildTopBar(accent, isDark, song, isEnabled),
                      Divider(color: AppTheme.dividerColor, height: 1),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Column 1: Deck & Full Song Control
                              Expanded(
                                flex: 11,
                                child: _buildScrollableColumn(
                                  child: _buildDeckColumn(accent, isDark, song),
                                ),
                              ),
                              const SizedBox(width: 8),

                              // Column 2: Bass, 3-Band Isolator & Tempo/Pitch/Volume
                              Expanded(
                                flex: 11,
                                child: _buildScrollableColumn(
                                  child: _buildMixerColumn(accent, isDark),
                                ),
                              ),
                              const SizedBox(width: 8),

                              // Column 3: Presets & Effects Intensity
                              Expanded(
                                flex: 11,
                                child: _buildScrollableColumn(
                                  child: _buildEffectsColumn(accent, isDark),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTopBar(
      Color accent, bool isDark, dynamic song, bool isEnabled) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.arrow_back_rounded,
                color: AppTheme.textPrimary, size: 22),
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: accent.withOpacity(isEnabled ? 0.22 : 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: accent.withOpacity(isEnabled ? 0.7 : 0.3)),
            ),
            child: Icon(Icons.disc_full_rounded, color: accent, size: 18),
          ),
          const SizedBox(width: 8),
          Text(
            LanguageService().t('dj_mode'),
            style: TextStyle(
              color: AppTheme.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: isEnabled
                  ? accent.withOpacity(0.2)
                  : AppTheme.surfaceLight.withOpacity(0.4),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              isEnabled
                  ? LanguageService().t('dj_status_on')
                  : LanguageService().t('dj_status_off'),
              style: TextStyle(
                color: isEnabled ? accent : AppTheme.textSecondary,
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (song != null)
            Expanded(
              child: Text(
                '${SongEditService().getDisplayTitle(song)} • ${SongEditService().getDisplayArtist(song)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                ),
              ),
            )
          else
            const Spacer(),
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              backgroundColor: AppTheme.surfaceLight.withOpacity(0.35),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            icon: Icon(Icons.refresh_rounded,
                size: 16, color: AppTheme.textSecondary),
            label: Text(
              LanguageService().t('dj_reset_all'),
              style: TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.bold),
            ),
            onPressed: () {
              HapticFeedback.mediumImpact();
              _dj.resetAll();
            },
          ),
          const SizedBox(width: 6),
          Switch.adaptive(
            value: isEnabled,
            activeColor: accent,
            onChanged: (val) {
              HapticFeedback.lightImpact();
              _dj.setEnabled(val);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildScrollableColumn({required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.cardColor.withOpacity(0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.cardBorder.withOpacity(0.45)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.all(10),
          child: child,
        ),
      ),
    );
  }

  Widget _buildSectionHeader(IconData icon, String title, Color accent) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, color: accent, size: 15),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Column 1: DJ Deck & Full Song Control
  // ---------------------------------------------------------------------------
  Widget _buildDeckColumn(Color accent, bool isDark, dynamic song) {
    final isPlaying = _audio.player.playing;
    final cues =
        song != null ? _dj.getHotCues(song.id) : [null, null, null, null];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader(
          Icons.disc_full_rounded,
          LanguageService().t('dj_song_control_title'),
          accent,
        ),

        // Jog Wheel + Scratch Feedback
        Center(child: _buildJogWheel(accent, song)),
        const SizedBox(height: 4),
        Center(
          child: Text(
            _isScratching
                ? '${_scratchDeltaSec >= 0 ? '+' : ''}${_scratchDeltaSec}s'
                : LanguageService().t('dj_jog_hint'),
            style: TextStyle(
              color: _isScratching ? accent : AppTheme.textMuted,
              fontSize: 10,
              fontWeight: _isScratching ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ),

        const SizedBox(height: 6),

        // Live Seek Bar
        StreamBuilder<Duration>(
          stream: _audio.player.positionStream,
          builder: (context, snapshot) {
            final pos = snapshot.data ?? _audio.player.position;
            final dur = _audio.player.duration ?? Duration.zero;
            final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds : 1;
            final valMs = pos.inMilliseconds.clamp(0, maxMs).toDouble();

            return Column(
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: accent,
                    inactiveTrackColor: accent.withOpacity(0.18),
                    thumbColor: accent,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 12),
                    trackHeight: 3.5,
                  ),
                  child: Slider(
                    value: valMs,
                    min: 0,
                    max: maxMs.toDouble(),
                    onChanged: (v) =>
                        _audio.seek(Duration(milliseconds: v.round())),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_fmt(pos),
                          style: TextStyle(
                              color: accent,
                              fontSize: 10,
                              fontWeight: FontWeight.bold)),
                      if (_audio.abLoopEnabled &&
                          _audio.abLoopStart != null &&
                          _audio.abLoopEnd != null)
                        Text(
                          'LOOP ${_fmt(_audio.abLoopStart!)}→${_fmt(_audio.abLoopEnd!)}',
                          style: const TextStyle(
                              color: Colors.amber,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold),
                        ),
                      Text(_fmt(dur),
                          style: TextStyle(
                              color: AppTheme.textSecondary, fontSize: 10)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),

        const SizedBox(height: 8),

        // Transport & Jump Row
        Directionality(
          textDirection: TextDirection.ltr,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildDeckIconBtn(
                  icon: Icons.replay_rounded,
                  onTap: () => _audio.seek(Duration.zero),
                ),
                _buildDeckIconBtn(
                  label: '-10s',
                  onTap: () => _audio.seekBy(const Duration(seconds: -10)),
                ),
                _buildDeckIconBtn(
                  label: '-5s',
                  onTap: () => _audio.seekBy(const Duration(seconds: -5)),
                ),
                _buildDeckIconBtn(
                  icon: Icons.skip_previous_rounded,
                  onTap: _audio.playPrevious,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      _audio.togglePlayPause();
                    },
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent,
                        boxShadow: [
                          BoxShadow(
                              color: accent.withOpacity(0.35), blurRadius: 10),
                        ],
                      ),
                      child: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: accent.computeLuminance() > 0.4
                            ? Colors.black
                            : Colors.white,
                        size: 22,
                      ),
                    ),
                  ),
                ),
                _buildDeckIconBtn(
                  icon: Icons.skip_next_rounded,
                  onTap: _audio.playNext,
                ),
                _buildDeckIconBtn(
                  label: '+5s',
                  onTap: () => _audio.seekBy(const Duration(seconds: 5)),
                ),
                _buildDeckIconBtn(
                  label: '+10s',
                  onTap: () => _audio.seekBy(const Duration(seconds: 10)),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 10),

        // 4 Hot Cues
        Row(
          children: List.generate(4, (i) {
            final cue = cues[i];
            final hasCue = cue != null;
            return Expanded(
              child: Padding(
                padding: EdgeInsetsDirectional.only(end: i < 3 ? 5 : 0),
                child: GestureDetector(
                  onTap: song == null
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          _dj.triggerHotCue(song.id, i);
                        },
                  onLongPress: song == null || !hasCue
                      ? null
                      : () {
                          HapticFeedback.heavyImpact();
                          _dj.clearHotCue(song.id, i);
                        },
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: hasCue
                          ? accent.withOpacity(0.18)
                          : AppTheme.surfaceLight.withOpacity(0.35),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: hasCue
                            ? accent
                            : AppTheme.cardBorder.withOpacity(0.45),
                      ),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'CUE ${i + 1}',
                          style: TextStyle(
                            color: hasCue ? accent : AppTheme.textSecondary,
                            fontSize: 9.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          hasCue ? _fmt(cue) : '--:--',
                          style: TextStyle(
                            color: hasCue
                                ? AppTheme.textPrimary
                                : AppTheme.textMuted,
                            fontSize: 9.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ),

        const SizedBox(height: 8),

        // A-B Loop Bar
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            _buildLoopBtn(
              label: _audio.abLoopStart != null
                  ? 'A:${_fmt(_audio.abLoopStart!)}'
                  : LanguageService().t('dj_set_a'),
              active: _audio.abLoopStart != null,
              accent: accent,
              onTap: () {
                final pos = _audio.player.position;
                final end =
                    (_audio.abLoopEnd != null && _audio.abLoopEnd! > pos)
                        ? _audio.abLoopEnd
                        : null;
                _audio.setAbLoop(pos, end, enabled: end != null);
              },
            ),
            _buildLoopBtn(
              label: _audio.abLoopEnd != null
                  ? 'B:${_fmt(_audio.abLoopEnd!)}'
                  : LanguageService().t('dj_set_b'),
              active: _audio.abLoopEnd != null,
              accent: accent,
              onTap: () {
                final pos = _audio.player.position;
                final start = _audio.abLoopStart ?? Duration.zero;
                if (pos > start) {
                  _audio.setAbLoop(start, pos, enabled: true);
                }
              },
            ),
            _buildLoopBtn(
              label: '4s',
              active: false,
              accent: accent,
              onTap: () => _setQuickLoop(4),
            ),
            _buildLoopBtn(
              label: '8s',
              active: false,
              accent: accent,
              onTap: () => _setQuickLoop(8),
            ),
            if (_audio.abLoopStart != null || _audio.abLoopEnd != null)
              _buildLoopBtn(
                label: 'X',
                active: true,
                accent: Colors.redAccent,
                onTap: _audio.clearAbLoop,
              ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Column 2: Bass, 3-Band EQ Isolator & Tempo / Pitch / Volume
  // ---------------------------------------------------------------------------
  Widget _buildMixerColumn(Color accent, bool isDark) {
    final bassPct = ((_dj.bassBoost / 1000.0) * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader(
          Icons.speaker_rounded,
          LanguageService().t('dj_bass_eq_title'),
          accent,
        ),

        // Bass Boost
        _buildCompactSlider(
          icon: Icons.speaker_rounded,
          label: LanguageService().t('dj_bass_boost'),
          valueLabel: '$bassPct%',
          value: _dj.bassBoost.toDouble(),
          min: 0,
          max: 1000,
          accent: accent,
          onBadgeTap: () => _dj.setBassBoost(0),
          onDecrement: () => _dj.setBassBoost(_dj.bassBoost - 50),
          onIncrement: () => _dj.setBassBoost(_dj.bassBoost + 50),
          onChanged: (v) => _dj.setBassBoost(v.round()),
        ),

        // 3-Band Isolator (LOW / MID / HIGH + KILL)
        _buildBandIsolatorRow(
          label: LanguageService().t('dj_low'),
          valueDb: _dj.lowDb,
          killed: _dj.killLow,
          accent: accent,
          onChanged: _dj.setLowDb,
          onReset: () => _dj.setLowDb(0.0),
          onToggleKill: _dj.toggleKillLow,
        ),
        _buildBandIsolatorRow(
          label: LanguageService().t('dj_mid'),
          valueDb: _dj.midDb,
          killed: _dj.killMid,
          accent: accent,
          onChanged: _dj.setMidDb,
          onReset: () => _dj.setMidDb(0.0),
          onToggleKill: _dj.toggleKillMid,
        ),
        _buildBandIsolatorRow(
          label: LanguageService().t('dj_high'),
          valueDb: _dj.highDb,
          killed: _dj.killHigh,
          accent: accent,
          onChanged: _dj.setHighDb,
          onReset: () => _dj.setHighDb(0.0),
          onToggleKill: _dj.toggleKillHigh,
        ),

        Divider(color: AppTheme.dividerColor, height: 12),

        // Speed (Tempo)
        _buildCompactSlider(
          icon: Icons.speed_rounded,
          label: LanguageService().t('dj_speed'),
          valueLabel: '${_dj.speed.toStringAsFixed(2)}x',
          value: _dj.speed,
          min: 0.5,
          max: 2.0,
          accent: accent,
          onBadgeTap: () => _dj.setSpeed(1.0),
          onDecrement: () => _dj.setSpeed(_dj.speed - 0.05),
          onIncrement: () => _dj.setSpeed(_dj.speed + 0.05),
          onChanged: _dj.setSpeed,
        ),

        // Pitch
        _buildCompactSlider(
          icon: Icons.music_note_rounded,
          label: LanguageService().t('dj_pitch'),
          valueLabel: '${_dj.pitch.toStringAsFixed(2)}x',
          value: _dj.pitch,
          min: 0.5,
          max: 1.5,
          accent: accent,
          onBadgeTap: () => _dj.setPitch(1.0),
          onDecrement: () => _dj.setPitch(_dj.pitch - 0.05),
          onIncrement: () => _dj.setPitch(_dj.pitch + 0.05),
          onChanged: _dj.setPitch,
        ),

        // Track Volume Fader
        _buildCompactSlider(
          icon: Icons.volume_up_rounded,
          label: LanguageService().t('dj_track_volume'),
          valueLabel: '${(_audio.trackVolume * 100).round()}%',
          value: _audio.trackVolume,
          min: 0.0,
          max: 1.0,
          accent: accent,
          onBadgeTap: () => _audio.setTrackVolume(1.0),
          onDecrement: () => _audio.setTrackVolume(_audio.trackVolume - 0.05),
          onIncrement: () => _audio.setTrackVolume(_audio.trackVolume + 0.05),
          onChanged: _audio.setTrackVolume,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Column 3: DJ Presets & Effects Intensity
  // ---------------------------------------------------------------------------
  Widget _buildEffectsColumn(Color accent, bool isDark) {
    final virtPct = ((_dj.virtualizer / 1000.0) * 100).round();
    final panText = _dj.pan.abs() < 0.04
        ? LanguageService().t('dj_center')
        : (_dj.pan < 0
            ? '${LanguageService().t('dj_left')} ${(_dj.pan.abs() * 100).round()}%'
            : '${LanguageService().t('dj_right')} ${(_dj.pan.abs() * 100).round()}%');
    final onAccentText =
        accent.computeLuminance() > 0.4 ? Colors.black : Colors.white;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // SFX Sound Pads (Instant triggers over playing music)
        Row(
          children: [
            Icon(Icons.celebration_rounded, color: accent, size: 15),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                LanguageService().t('dj_sfx_pads'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (_sfx.isPlaying)
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  _sfx.stop();
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(7),
                    border:
                        Border.all(color: Colors.redAccent.withOpacity(0.6)),
                  ),
                  child: Text(
                    LanguageService().t('dj_sfx_stop'),
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: DjSfxService.pads.map((pad) {
            final isPlayingPad = _sfx.activeId == pad.id && _sfx.isPlaying;
            return InkWell(
              borderRadius: BorderRadius.circular(11),
              onTap: () {
                HapticFeedback.mediumImpact();
                _sfx.trigger(pad.id);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: isPlayingPad
                      ? pad.color
                      : pad.color.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: isPlayingPad
                        ? pad.color
                        : pad.color.withOpacity(0.55),
                    width: isPlayingPad ? 1.5 : 1.0,
                  ),
                  boxShadow: isPlayingPad
                      ? [
                          BoxShadow(
                            color: pad.color.withOpacity(0.45),
                            blurRadius: 10,
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isPlayingPad ? Icons.stop_rounded : pad.icon,
                      color: isPlayingPad ? Colors.white : pad.color,
                      size: 16,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      pad.displayName,
                      style: TextStyle(
                        color:
                            isPlayingPad ? Colors.white : AppTheme.textPrimary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 4),
        _buildCompactSlider(
          icon: Icons.volume_down_rounded,
          label: LanguageService().t('dj_sfx_volume'),
          valueLabel: '${(_sfx.volume * 100).round()}%',
          value: _sfx.volume,
          min: 0.0,
          max: 1.0,
          accent: accent,
          onBadgeTap: () => _sfx.setVolume(1.0),
          onDecrement: () => _sfx.setVolume(_sfx.volume - 0.1),
          onIncrement: () => _sfx.setVolume(_sfx.volume + 0.1),
          onChanged: _sfx.setVolume,
        ),

        Divider(color: AppTheme.dividerColor, height: 10),

        _buildSectionHeader(
          Icons.auto_awesome_rounded,
          LanguageService().t('dj_presets'),
          accent,
        ),

        // Presets Wrap
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: DjService.presets.map((preset) {
            final selected = _dj.enabled && _dj.presetId == preset.id;
            return InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () {
                HapticFeedback.selectionClick();
                _dj.applyPreset(preset.id);
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: selected
                      ? accent
                      : AppTheme.surfaceLight.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: selected
                        ? accent
                        : AppTheme.cardBorder.withOpacity(0.4),
                  ),
                ),
                child: Text(
                  preset.displayName,
                  style: TextStyle(
                    color: selected ? onAccentText : AppTheme.textPrimary,
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.bold : FontWeight.w600,
                  ),
                ),
              ),
            );
          }).toList(),
        ),

        const SizedBox(height: 10),
        _buildSectionHeader(
          Icons.graphic_eq_rounded,
          LanguageService().t('dj_effects_title'),
          accent,
        ),

        // Reverb
        _buildCompactSlider(
          icon: Icons.waves_rounded,
          label: LanguageService().t('dj_reverb'),
          valueLabel: _dj.reverbLabel(_dj.reverbLevel),
          value: _dj.reverbLevel.toDouble(),
          min: 0,
          max: 6,
          divisions: 6,
          accent: accent,
          onBadgeTap: () => _dj.setReverbLevel(0),
          onDecrement: () => _dj.setReverbLevel(_dj.reverbLevel - 1),
          onIncrement: () => _dj.setReverbLevel(_dj.reverbLevel + 1),
          onChanged: (v) => _dj.setReverbLevel(v.round()),
        ),

        // 3D Surround
        _buildCompactSlider(
          icon: Icons.surround_sound_rounded,
          label: LanguageService().t('dj_surround_3d'),
          valueLabel: '$virtPct%',
          value: _dj.virtualizer.toDouble(),
          min: 0,
          max: 1000,
          accent: accent,
          onBadgeTap: () => _dj.setVirtualizer(0),
          onDecrement: () => _dj.setVirtualizer(_dj.virtualizer - 50),
          onIncrement: () => _dj.setVirtualizer(_dj.virtualizer + 50),
          onChanged: (v) => _dj.setVirtualizer(v.round()),
        ),

        // Loudness Gain
        _buildCompactSlider(
          icon: Icons.bolt_rounded,
          label: LanguageService().t('dj_loudness_gain'),
          valueLabel: '+${_dj.loudnessDb.toStringAsFixed(1)} dB',
          value: _dj.loudnessDb,
          min: 0.0,
          max: 12.0,
          accent: accent,
          onBadgeTap: () => _dj.setLoudnessDb(0.0),
          onDecrement: () => _dj.setLoudnessDb(_dj.loudnessDb - 0.5),
          onIncrement: () => _dj.setLoudnessDb(_dj.loudnessDb + 0.5),
          onChanged: _dj.setLoudnessDb,
        ),

        // Stereo Pan
        _buildCompactSlider(
          icon: Icons.headphones_rounded,
          label: LanguageService().t('dj_stereo_pan'),
          valueLabel: panText,
          value: _dj.pan,
          min: -1.0,
          max: 1.0,
          accent: accent,
          onBadgeTap: () => _dj.setPan(0.0),
          onDecrement: () => _dj.setPan(_dj.pan - 0.1),
          onIncrement: () => _dj.setPan(_dj.pan + 0.1),
          onChanged: _dj.setPan,
        ),

        // 8D Auto-Pan
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: _dj.autoPan8d
                ? accent.withOpacity(0.14)
                : AppTheme.surfaceLight.withOpacity(0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _dj.autoPan8d
                  ? accent.withOpacity(0.5)
                  : AppTheme.cardBorder.withOpacity(0.4),
            ),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Icon(Icons.spatial_audio_rounded,
                      color: _dj.autoPan8d ? accent : AppTheme.textSecondary,
                      size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      LanguageService().t('dj_auto_8d'),
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: 0.85,
                    child: Switch.adaptive(
                      value: _dj.autoPan8d,
                      activeColor: accent,
                      onChanged: (val) {
                        HapticFeedback.lightImpact();
                        _dj.setAutoPan8d(val);
                      },
                    ),
                  ),
                ],
              ),
              if (_dj.autoPan8d)
                Row(
                  children: [
                    Text(
                      '${_dj.autoPanSpeed.toStringAsFixed(1)}x',
                      style: TextStyle(
                          color: accent,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6),
                          overlayShape:
                              const RoundSliderOverlayShape(overlayRadius: 11),
                          trackHeight: 3,
                        ),
                        child: Slider(
                          value: _dj.autoPanSpeed,
                          min: 0.4,
                          max: 2.5,
                          activeColor: accent,
                          onChanged: _dj.setAutoPanSpeed,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Shared Helper Widgets
  // ---------------------------------------------------------------------------
  void _setQuickLoop(int seconds) {
    final dur = _audio.player.duration ?? Duration.zero;
    final start = _audio.player.position;
    var end = start + Duration(seconds: seconds);
    if (dur > Duration.zero && end > dur) end = dur;
    if (end > start) {
      _audio.setAbLoop(start, end, enabled: true);
    }
  }

  Widget _buildJogWheel(Color accent, dynamic song) {
    return GestureDetector(
      onPanStart: (_) {
        HapticFeedback.selectionClick();
        setState(() {
          _isScratching = true;
          _scratchDeltaSec = 0;
        });
        _syncSpinState();
      },
      onPanUpdate: (details) {
        final dx = details.delta.dx;
        setState(() {
          _jogAngleOffset += dx * 0.03;
          final deltaMs = (dx * 65).round();
          _scratchDeltaSec = (_scratchDeltaSec + (deltaMs / 1000)).round();
        });
        _audio.seekBy(Duration(milliseconds: (dx * 65).round()));
      },
      onPanEnd: (_) {
        setState(() {
          _isScratching = false;
          _scratchDeltaSec = 0;
        });
        _syncSpinState();
      },
      child: AnimatedBuilder(
        animation: _spinController,
        builder: (context, child) {
          final angle = (_spinController.value * 2 * math.pi) + _jogAngleOffset;
          return Transform.rotate(angle: angle, child: child);
        },
        child: Container(
          width: 102,
          height: 102,
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const SweepGradient(
              colors: [
                Color(0xFF1A202C),
                Color(0xFF2D3748),
                Color(0xFF11161F),
                Color(0xFF2D3748),
                Color(0xFF1A202C),
              ],
            ),
            border: Border.all(
              color: _isScratching ? accent : accent.withOpacity(0.55),
              width: _isScratching ? 2.4 : 1.6,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withOpacity(_isScratching ? 0.45 : 0.22),
                blurRadius: 14,
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ClipOval(
                child: song != null
                    ? QueryArtworkOrFallback(
                        id: song.id,
                        size: 82,
                        borderRadius: 41,
                      )
                    : Container(
                        width: 82,
                        height: 82,
                        color: Colors.black54,
                        child: Icon(Icons.music_note_rounded, color: accent),
                      ),
              ),
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black,
                  border: Border.all(color: accent, width: 2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeckIconBtn({
    IconData? icon,
    String? label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: EdgeInsets.symmetric(
          horizontal: label != null ? 6 : 5.5,
          vertical: 5.5,
        ),
        decoration: BoxDecoration(
          color: AppTheme.surfaceLight.withOpacity(0.45),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.cardBorder.withOpacity(0.4)),
        ),
        child: icon != null
            ? Icon(icon, color: AppTheme.textPrimary, size: 16)
            : Text(
                label ?? '',
                style: TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
      ),
    );
  }

  Widget _buildLoopBtn({
    required String label,
    required bool active,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
        decoration: BoxDecoration(
          color: active
              ? accent.withOpacity(0.2)
              : AppTheme.surfaceLight.withOpacity(0.4),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? accent : AppTheme.cardBorder.withOpacity(0.45),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? accent : AppTheme.textPrimary,
            fontSize: 10,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _buildBandIsolatorRow({
    required String label,
    required double valueDb,
    required bool killed,
    required Color accent,
    required ValueChanged<double> onChanged,
    required VoidCallback onReset,
    required VoidCallback onToggleKill,
  }) {
    final sign = valueDb > 0 ? '+' : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: GestureDetector(
              onTap: onReset,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: killed ? Colors.redAccent : AppTheme.textPrimary,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    killed ? 'KILL' : '$sign${valueDb.toStringAsFixed(1)}dB',
                    style: TextStyle(
                      color: killed ? Colors.redAccent : accent,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: killed ? Colors.redAccent : accent,
                inactiveTrackColor:
                    (killed ? Colors.redAccent : accent).withOpacity(0.18),
                thumbColor: killed ? Colors.redAccent : accent,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
                trackHeight: 3.5,
              ),
              child: Slider(
                value: valueDb.clamp(-12.0, 12.0),
                min: -12.0,
                max: 12.0,
                onChanged: killed ? null : onChanged,
              ),
            ),
          ),
          GestureDetector(
            onTap: () {
              HapticFeedback.heavyImpact();
              onToggleKill();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: killed
                    ? Colors.redAccent
                    : AppTheme.surfaceLight.withOpacity(0.45),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: killed
                      ? Colors.redAccent
                      : AppTheme.cardBorder.withOpacity(0.45),
                ),
              ),
              child: Text(
                LanguageService().t('dj_kill'),
                style: TextStyle(
                  color: killed ? Colors.white : AppTheme.textSecondary,
                  fontSize: 9.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactSlider({
    required IconData icon,
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    int? divisions,
    required Color accent,
    required VoidCallback onBadgeTap,
    required VoidCallback onDecrement,
    required VoidCallback onIncrement,
    required ValueChanged<double> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 13.5),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onBadgeTap();
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: accent.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    valueLabel,
                    style: TextStyle(
                      color: accent,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: [
              _buildMiniStepBtn(Icons.remove_rounded, onDecrement),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: accent,
                    inactiveTrackColor: accent.withOpacity(0.18),
                    thumbColor: accent,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 11),
                    trackHeight: 3.5,
                  ),
                  child: Slider(
                    value: value.clamp(min, max),
                    min: min,
                    max: max,
                    divisions: divisions,
                    onChanged: onChanged,
                  ),
                ),
              ),
              _buildMiniStepBtn(Icons.add_rounded, onIncrement),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniStepBtn(IconData icon, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: AppTheme.surfaceLight.withOpacity(0.45),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTheme.cardBorder.withOpacity(0.35)),
        ),
        child: Icon(icon, color: AppTheme.textPrimary, size: 15),
      ),
    );
  }
}

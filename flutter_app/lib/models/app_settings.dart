// Mirror of ios/EpubToMp3/EpubToMp3/Models/AppSettings.swift @ b7c962a
//
// Persisted user preferences for the reader / player. The Swift side
// uses `@AppStorage`; here we wrap `SharedPreferences` behind a tiny
// API that exposes the same keys + clamping rules. Pure-Dart so it can
// be unit-tested without a Flutter binding.
//
// NOTE: a separate `AppSettings` already lives in `state/providers.dart`
// for the existing JobsList UI. Keeping this file as the iOS-parity
// mirror — once we wire the new reader/player views, switch the
// providers over to consume `MirrorAppSettings`.

import 'dart:async';
import 'dart:convert';

import 'tts_preferences.dart';
import '../features/reader/keep_screen_on.dart' show KeepScreenOnRule;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_app/features/library/storage/offline_cache_eviction.dart';
import 'package:flutter_app/features/playback/auto_start_on_open.dart';

part 'playback_settings.dart';
part 'reading_position_settings.dart';

enum ReaderFontFamily { original, serif, sans, mono }

extension ReaderFontFamilyX on ReaderFontFamily {
  String get rawValue => name;
  String get displayName => switch (this) {
    ReaderFontFamily.original => 'Use book font',
    ReaderFontFamily.serif => 'Serif',
    ReaderFontFamily.sans => 'Sans',
    ReaderFontFamily.mono => 'Mono',
  };
  String? get flutterFontFamily => switch (this) {
    ReaderFontFamily.original || ReaderFontFamily.serif => 'serif',
    ReaderFontFamily.sans => null,
    ReaderFontFamily.mono => 'monospace',
  };
  static ReaderFontFamily fromRaw(String? s) => ReaderFontFamily.values
      .firstWhere((e) => e.rawValue == s, orElse: () => ReaderFontFamily.serif);
}

enum ReaderTheme { auto, light, sepia, parchment, paper, dark, black, custom }

extension ReaderThemeX on ReaderTheme {
  String get rawValue => name;
  String get displayName => switch (this) {
    ReaderTheme.auto => 'Auto',
    ReaderTheme.light => 'Light',
    ReaderTheme.sepia => 'Sepia',
    ReaderTheme.parchment => 'Parchment',
    ReaderTheme.paper => 'Paper',
    ReaderTheme.dark => 'Dark',
    ReaderTheme.black => 'Black',
    ReaderTheme.custom => 'Custom',
  };
  static ReaderTheme fromRaw(String? s) => ReaderTheme.values.firstWhere(
    (e) => e.rawValue == s,
    orElse: () => ReaderTheme.auto,
  );
}

/// `scrolling` is the whole book as one continuous scroll; `chapterScrolling`
/// keeps one scroll per chapter (the iOS raw values are the same names).
enum ReaderLayout { scrolling, chapterScrolling, paginated }

extension ReaderLayoutX on ReaderLayout {
  String get rawValue => name;
  String get displayName => switch (this) {
    ReaderLayout.scrolling => 'Scrolling',
    ReaderLayout.chapterScrolling => 'Scroll by chapter',
    ReaderLayout.paginated => 'Paginated',
  };
  bool get isScrolling => this != ReaderLayout.paginated;

  /// A tap on a screen edge or a sideways swipe meant to turn the screen/chapter.
  bool get turnsScreensOnEdgeTap => this == ReaderLayout.chapterScrolling;
  static ReaderLayout fromRaw(String? s) => ReaderLayout.values.firstWhere(
    (e) => e.rawValue == s,
    orElse: () => ReaderLayout.scrolling,
  );
}

/// Horizontal alignment for reader body text. The default `.justified`
/// matches Apple Books and the typographic norm for printed prose;
/// `.left` (ragged-right) suits screens / users who dislike the
/// wide-word-spacing artefacts justification can produce on narrow
/// columns. Mirror of iOS `ReaderTextAlignment`.
enum ReaderTextAlignment { justified, left }

extension ReaderTextAlignmentX on ReaderTextAlignment {
  String get rawValue => name;
  String get displayName => switch (this) {
    ReaderTextAlignment.justified => 'Justified',
    ReaderTextAlignment.left => 'Left',
  };
  static ReaderTextAlignment fromRaw(String? s) =>
      ReaderTextAlignment.values.firstWhere(
        (e) => e.rawValue == s,
        orElse: () => ReaderTextAlignment.justified,
      );
}

/// RGB triple in 0..1 range.
class RgbColor {
  final double r;
  final double g;
  final double b;
  const RgbColor(this.r, this.g, this.b);

  @override
  bool operator ==(Object other) =>
      other is RgbColor && other.r == r && other.g == g && other.b == b;
  @override
  int get hashCode => Object.hash(r, g, b);
}

class CustomReaderColors {
  final RgbColor background;
  final RgbColor foreground;
  const CustomReaderColors(this.background, this.foreground);

  static const fallback = CustomReaderColors(
    RgbColor(1, 1, 1),
    RgbColor(0, 0, 0),
  );
}

/// Reader and playback settings. Same key names as the Swift @AppStorage
/// wrappers so the iOS and Flutter clients could share a settings file
/// if a Codable bridge is ever needed (today they do not).
///
/// Legacy keys from the old `state/providers.dart` AppSettings
/// (`wpm`, `audioRate`, `fontSize`, `darkMode`) are migrated to the new
/// key space on first construction via [migrateLegacyKeysIfNeeded].
/// Idempotent — sets a sentinel `_settingsMigratedV1` flag so the
/// migration runs at most once.
class MirrorAppSettings with PlaybackSettings {
  MirrorAppSettings(this._prefs) {
    migrateLegacyKeysIfNeeded();
    migrateReaderLayoutDefaultIfNeeded();
    removeRemoteBackendKeysIfNeeded();
    migrateEdgePrimaryWithoutConsent();
  }

  @override
  final SharedPreferences _prefs;

  /// Edge as the PRIMARY voice needs the same online consent as the online
  /// fallback. A saved Edge primary without that consent moves to the default
  /// Piper (the rest of the choice is kept); with consent it is untouched.
  void migrateEdgePrimaryWithoutConsent() {
    final raw = _prefs.getString('ttsPreferences');
    if (raw == null) return;
    try {
      final saved = TtsPreferences.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (saved.primary.engine != 'edge' || saved.allowOnlineFallback) return;
      _prefs.setString(
        'ttsPreferences',
        jsonEncode(saved.withPrimary(TtsSelection.automaticPiper).toJson()),
      );
    } catch (_) {
      /* Invalid persisted data is ignored, as everywhere else. */
    }
  }

  TtsPreferences get ttsPreferences =>
      configuredTtsPreferences ?? const TtsPreferences.appDefaults();

  /// An explicit setting, including a migrated legacy provider.
  TtsPreferences? get configuredTtsPreferences {
    final raw = _prefs.getString('ttsPreferences');
    if (raw != null) {
      try {
        return TtsPreferences.fromJson(jsonDecode(raw) as Map<String, dynamic>)
            .withSupportedPiperQuality();
      } catch (_) {
        /* Ignore invalid persisted data and preserve old explicit selection. */
      }
    }
    final engine =
        _prefs.getString('audioEngine') ?? _prefs.getString('engine');
    if (engine == 'edge') {
      return TtsPreferences(
        primary: TtsSelection(engine: 'edge', voice: _prefs.getString('voice')),
      );
    }
    // A recorded legacy provider is an explicit preference, even without a
    // secondary key. New defaults never mutate that earlier choice.
    return engine == null ? null : const TtsPreferences();
  }

  Future<void> setTtsPreferences(TtsPreferences value) async {
    await _prefs.setString('ttsPreferences', jsonEncode(value.toJson()));
  }

  /// One-shot migration from the legacy `state/providers.dart` AppSettings
  /// key space. Runs only if `_settingsMigratedV1` isn't set yet.
  ///
  /// Mapping:
  ///   wpm        → wpm          (kept; new key for player WPM)
  ///   audioRate  → audioRate    (kept; new key for playback speed)
  ///   fontSize   → readerFontSize (was raw point size; bucket into 0..4 step)
  ///   darkMode   → readerTheme   (bool → enum: true ⇒ dark, false ⇒ light)
  ///
  /// Old keys are NOT deleted — keeps a one-shot rollback path. Future
  /// versions can drop the legacy reads + delete the keys.
  void migrateLegacyKeysIfNeeded() {
    if (_prefs.getBool('_settingsMigratedV1') == true) return;

    final legacyFontSize = _prefs.getDouble('fontSize');
    if (legacyFontSize != null && _prefs.getInt('readerFontSize') == null) {
      // Bucket raw point size into the 0..4 step. The Swift side keys
      // off step, not point size, so we coerce.
      final pt = legacyFontSize;
      final step = pt <= 14
          ? 0
          : pt <= 17
          ? 1
          : pt <= 20
          ? 2
          : pt <= 24
          ? 3
          : 4;
      _prefs.setInt('readerFontSize', step);
    }

    final legacyDarkMode = _prefs.getBool('darkMode');
    if (legacyDarkMode != null && _prefs.getString('readerTheme') == null) {
      _prefs.setString(
        'readerTheme',
        legacyDarkMode ? ReaderTheme.dark.rawValue : ReaderTheme.light.rawValue,
      );
    }
    // `wpm` and `audioRate` keep the same key; no rename needed.

    _prefs.setBool('_settingsMigratedV1', true);
  }

  /// Makes paginated reading the default without overwriting an explicit
  /// choice made by an existing user. The sentinel keeps this migration
  /// idempotent across provider rebuilds and app launches.
  void migrateReaderLayoutDefaultIfNeeded() {
    const migrationKey = '_readerLayoutPaginatedDefaultV1';
    if (_prefs.getBool(migrationKey) == true) return;

    if (_prefs.getString('readerLayout') == null) {
      _prefs.setString('readerLayout', ReaderLayout.paginated.rawValue);
    }
    _prefs.setBool(migrationKey, true);
  }

  /// Remote backend keys whose only consumer, the HTTP conversion mode, was
  /// removed. No current setting replaces them, so the cleanup deletes them
  /// once. The sentinel keeps the step idempotent across launches.
  static const remoteBackendKeys = [
    'backendURL',
    'backendUrl',
    'useEmbeddedRuntime',
    'useEmbeddedSidecar',
  ];

  void removeRemoteBackendKeysIfNeeded() {
    const migrationKey = '_remoteBackendKeysRemovedV1';
    if (_prefs.getBool(migrationKey) == true) return;
    for (final key in remoteBackendKeys) {
      _prefs.remove(key);
    }
    _prefs.setBool(migrationKey, true);
  }

  // Legacy compatibility — `wpm` and `audioRate` were on the old
  // AppSettings; Swift exposes them on the AudioPlayer/SyncEngine
  // layer instead, but we surface them here so the existing JobsList
  // UI keeps working after the provider swap.
  int get wpm => _prefs.getInt('wpm') ?? 200;
  Future<void> setWpm(int v) => _prefs.setInt('wpm', v);

  double get audioRate => _prefs.getDouble('audioRate') ?? 1.0;
  Future<void> setAudioRate(double v) => _prefs.setDouble('audioRate', v);

  // Legacy double-valued font size in points, used by the existing
  // settings UI's slider. Backed by the same `readerFontSize` step,
  // bidirectionally converted to/from the integer step bucket.
  double get fontSize => readerPointSize;
  Future<void> setFontSize(double pt) async {
    final step = pt <= 14
        ? 0
        : pt <= 17
        ? 1
        : pt <= 20
        ? 2
        : pt <= 24
        ? 3
        : 4;
    await setReaderFontSize(step);
  }

  // Legacy boolean dark-mode toggle. Maps to ReaderTheme.dark / .light.
  bool get darkMode => readerTheme == ReaderTheme.dark;
  Future<void> setDarkMode(bool v) =>
      setReaderTheme(v ? ReaderTheme.dark : ReaderTheme.light);

  /// Last font step: 0..4 are the original sizes, 5 to 8 the larger ones (same table as Apple).
  static const maxReaderFontStep = 8;

  // Reader appearance ---------------------------------------------------
  int get readerFontSize {
    final v = _prefs.getInt('readerFontSize') ?? 3;
    return v.clamp(0, maxReaderFontStep);
  }

  Future<void> setReaderFontSize(int v) async {
    await _prefs.setBool('readerOverrideFontSize', true);
    await _prefs.setInt('readerFontSize', v.clamp(0, maxReaderFontStep));
  }

  bool get readerOverrideFontFamily =>
      readerFontFamily != ReaderFontFamily.original &&
      (_prefs.getBool('readerOverrideFontFamily') ??
          _prefs.containsKey('readerFontFamily'));
  bool get readerOverrideFontSize =>
      _prefs.getBool('readerOverrideFontSize') ??
      _prefs.containsKey('readerFontSize');
  bool get readerOverrideLineSpacing =>
      _prefs.getBool('readerOverrideLineSpacing') ??
      _prefs.containsKey('readerLineSpacing');
  bool get readerOverrideAlignment =>
      _prefs.getBool('readerOverrideAlignment') ??
      _prefs.containsKey('readerTextAlignment');
  Future<void> resetReaderTypography() async {
    for (final key in [
      'readerOverrideFontFamily',
      'readerOverrideFontSize',
      'readerOverrideLineSpacing',
      'readerOverrideAlignment',
    ]) {
      await _prefs.setBool(key, false);
    }
  }

  ReaderFontFamily get readerFontFamily =>
      ReaderFontFamilyX.fromRaw(_prefs.getString('readerFontFamily'));
  Future<void> setReaderFontFamily(ReaderFontFamily v) async {
    await _prefs.setString('readerFontFamily', v.rawValue);
    await _prefs.setBool(
      'readerOverrideFontFamily',
      v != ReaderFontFamily.original,
    );
  }

  ReaderTheme get readerTheme =>
      ReaderThemeX.fromRaw(_prefs.getString('readerTheme'));
  Future<void> setReaderTheme(ReaderTheme v) =>
      _prefs.setString('readerTheme', v.rawValue);

  bool get readerAutoScroll => _prefs.getBool('readerAutoScroll') ?? true;
  Future<void> setReaderAutoScroll(bool v) =>
      _prefs.setBool('readerAutoScroll', v);

  /// Highlights the spoken sentence while audio plays, separate from
  /// [readerAutoScroll] like the 16e `readerAudioTrackingEnabled`.
  /// "Keep screen on" in the reader (KEEP-SCREEN-ON-SETTING-20261214); converter-core owns the
  /// default (off).
  bool get keepScreenOn =>
      _prefs.getBool('keepScreenOn') ?? KeepScreenOnRule.defaultEnabled();
  Future<void> setKeepScreenOn(bool v) => _prefs.setBool('keepScreenOn', v);

  bool get readerAudioTracking => _prefs.getBool('readerAudioTracking') ?? true;
  Future<void> setReaderAudioTracking(bool v) =>
      _prefs.setBool('readerAudioTracking', v);

  ReaderLayout get readerLayout => ReaderLayoutX.fromRaw(
    _prefs.getString('readerLayout') ?? ReaderLayout.paginated.rawValue,
  );
  Future<void> setReaderLayout(ReaderLayout v) =>
      _prefs.setString('readerLayout', v.rawValue);

  /// Whether the "n / total" page indicator renders at the bottom of
  /// each paginated page. Default `true`. When off the indicator is
  /// hidden AND the paginator's body budget reclaims the footer
  /// reserved strip so the chapter uses the freed space.
  bool get readerShowPageNumbers =>
      _prefs.getBool('readerShowPageNumbers') ?? true;
  Future<void> setReaderShowPageNumbers(bool v) =>
      _prefs.setBool('readerShowPageNumbers', v);

  /// Paginated page turn animation, as on the 16e: `flip` (default), `slide`
  /// or `none`.
  String get readerPageTurnStyle {
    final raw = _prefs.getString('pageTurnStyle');
    return const {'flip', 'slide', 'none'}.contains(raw) ? raw! : 'flip';
  }

  Future<void> setReaderPageTurnStyle(String v) =>
      _prefs.setString('pageTurnStyle', v);

  /// Horizontal alignment for reader body text. Default `.justified`
  /// matches Apple Books and printed-book typography. Forced on every
  /// paragraph, overriding the EPUB's own CSS alignment declaration.
  ReaderTextAlignment get readerTextAlignment =>
      ReaderTextAlignmentX.fromRaw(_prefs.getString('readerTextAlignment'));
  Future<void> setReaderTextAlignment(ReaderTextAlignment v) async {
    await _prefs.setBool('readerOverrideAlignment', true);
    await _prefs.setString('readerTextAlignment', v.rawValue);
  }

  double get readerLineSpacing {
    final v = _prefs.getDouble('readerLineSpacing') ?? 6;
    return v.clamp(0, 16);
  }

  Future<void> setReaderLineSpacing(double v) async {
    await _prefs.setBool('readerOverrideLineSpacing', true);
    await _prefs.setDouble('readerLineSpacing', v.clamp(0, 16));
  }

  double get readerMargin {
    // Default 12 pt mirrors the iOS portrait-minimum chosen for the
    // maximum-text-silhouette layout (`AppSettings.readerMargin`).
    // Coerce stale persisted 24 pt values from older builds to the
    // same clamp range as iOS.
    final v = _prefs.getDouble('readerMargin') ?? 12;
    return v.clamp(8, 80);
  }

  Future<void> setReaderMargin(double v) =>
      _prefs.setDouble('readerMargin', v.clamp(8, 80));

  double get readerColumnWidth {
    final v = _prefs.getDouble('readerColumnWidth') ?? 720;
    return v.clamp(420, 960);
  }

  Future<void> setReaderColumnWidth(double v) =>
      _prefs.setDouble('readerColumnWidth', v.clamp(420, 960));

  CustomReaderColors get readerCustomColors {
    final raw = _prefs.getString('readerCustomColors') ?? '1,1,1,0,0,0';
    final parts = raw.split(',').map((s) => double.tryParse(s.trim())).toList();
    if (parts.length != 6 || parts.any((e) => e == null)) {
      return CustomReaderColors.fallback;
    }
    final p = parts.cast<double>();
    return CustomReaderColors(
      RgbColor(p[0], p[1], p[2]),
      RgbColor(p[3], p[4], p[5]),
    );
  }

  Future<void> setReaderCustomColors(CustomReaderColors c) {
    String f(double d) => d.toStringAsFixed(4);
    final s = [
      c.background.r,
      c.background.g,
      c.background.b,
      c.foreground.r,
      c.foreground.g,
      c.foreground.b,
    ].map(f).join(',');
    return _prefs.setString('readerCustomColors', s);
  }

  // Offline cache budget ------------------------------------------------

  /// Maximum on-device audiobook cache budget (bytes). Default 2 GB.
  int get offlineCacheBudgetBytes =>
      _prefs.getInt('offlineCacheBudgetBytes') ??
      kDefaultOfflineCacheBudgetBytes;
  Future<void> setOfflineCacheBudgetBytes(int v) =>
      _prefs.setInt('offlineCacheBudgetBytes', v);

  /// Maximum age (seconds) before a cached audiobook is evicted. Default 24 h.
  int get offlineCacheTTLSeconds =>
      _prefs.getInt('offlineCacheTTLSeconds') ?? kDefaultOfflineCacheTTLSeconds;
  Future<void> setOfflineCacheTTLSeconds(int v) =>
      _prefs.setInt('offlineCacheTTLSeconds', v);

  /// Resolved point size for the current 0..4 step.
  double get readerPointSize {
    switch (readerFontSize) {
      case 0:
        return 14;
      case 1:
        return 17;
      case 3:
        return 24;
      case 4:
        return 28;
      case 5:
        return 32;
      case 6:
        return 36;
      case 7:
        return 42;
      case 8:
        return 48;
      case 2:
      default:
        return 20;
    }
  }
}

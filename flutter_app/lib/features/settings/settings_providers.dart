part of '../../state/providers.dart';

// Persisted preferences and their reactive notifier.

/// `SharedPreferences` is asynchronously initialised once at app start.
final sharedPrefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('Override at runApp scope'),
);

/// The user's per-book language corrections (Apple `BookLanguageCorrections`).
final bookLanguageCorrectionsProvider = Provider<BookLanguageCorrections>(
  (ref) => BookLanguageCorrections(ref.watch(sharedPrefsProvider)),
);

/// Re-export of the iOS-mirror settings under the legacy `AppSettings`
/// name so existing call sites compile unchanged after the migration.
/// Behaviour is identical to `MirrorAppSettings` — the rename keeps
/// the file diff tight while collapsing the two parallel classes into
/// one.
typedef AppSettings = MirrorAppSettings;

/// Reactive settings notifier. `MirrorAppSettings` mutates
/// `SharedPreferences` directly (Swift @AppStorage shape), so every
/// setter call refreshes state via `_emit`.
class SettingsNotifier extends StateNotifier<AppSettings> {
  SettingsNotifier(SharedPreferences prefs)
    : _prefs = prefs,
      super(MirrorAppSettings(prefs));

  final SharedPreferences _prefs;

  /// Re-publishes a fresh `MirrorAppSettings` after a mutation so
  /// Riverpod listeners rebuild. The underlying prefs are the source
  /// of truth — this just nudges the state stream.
  void _emit() {
    state = MirrorAppSettings(_prefs);
  }

  Future<void> setTtsPreferences(TtsPreferences value) async {
    await state.setTtsPreferences(value);
    _emit();
  }

  Future<void> setWpm(int v) async {
    await state.setWpm(v);
    _emit();
  }

  Future<void> resetReaderTypography() async {
    await state.resetReaderTypography();
    _emit();
  }

  Future<void> setSeekIntervals({int? forward, int? backward}) async {
    await state.setSeekIntervals(forward: forward, backward: backward);
    _emit();
  }

  Future<void> setResumeRewind({int? micro, int? short, int? long}) async {
    await state.setResumeRewind(micro: micro, short: short, long: long);
    _emit();
  }

  Future<void> setRemoteButtonMode(RemoteButtonMode mode) async {
    await state.setRemoteButtonMode(mode);
    _emit();
  }

  Future<void> setResumePlaybackOnOpen(bool value) async {
    await state.setResumePlaybackOnOpen(value);
    _emit();
  }

  Future<void> setAudioRate(double v) async {
    await state.setAudioRate(v);
    _emit();
  }

  Future<void> setReaderFontSize(int step) async {
    await state.setReaderFontSize(step);
    _emit();
  }

  Future<void> setReaderTheme(ReaderTheme t) async {
    await state.setReaderTheme(t);
    _emit();
  }

  Future<void> setReaderFontFamily(ReaderFontFamily v) async {
    await state.setReaderFontFamily(v);
    _emit();
  }

  Future<void> setReaderLayout(ReaderLayout v) async {
    await state.setReaderLayout(v);
    _emit();
  }

  Future<void> setReaderLineSpacing(double v) async {
    await state.setReaderLineSpacing(v);
    _emit();
  }

  Future<void> setReaderMargin(double v) async {
    await state.setReaderMargin(v);
    _emit();
  }

  Future<void> setReaderAutoScroll(bool v) async {
    await state.setReaderAutoScroll(v);
    _emit();
  }

  Future<void> setKeepScreenOn(bool v) async {
    await state.setKeepScreenOn(v);
    _emit();
  }

  Future<void> setReaderAudioTracking(bool v) async {
    await state.setReaderAudioTracking(v);
    _emit();
  }

  Future<void> setReaderPageTurnStyle(String v) async {
    await state.setReaderPageTurnStyle(v);
    _emit();
  }

  Future<void> setReaderShowPageNumbers(bool v) async {
    await state.setReaderShowPageNumbers(v);
    _emit();
  }

  Future<void> setReaderTextAlignment(ReaderTextAlignment v) async {
    await state.setReaderTextAlignment(v);
    _emit();
  }

  /// Legacy slider hooks for the existing settings_screen UI. They
  /// route to the iOS-mirror step/enum settings underneath.
  Future<void> setFontSize(double v) async {
    await state.setFontSize(v);
    _emit();
  }

  Future<void> setDarkMode(bool v) async {
    await state.setDarkMode(v);
    _emit();
  }

  Future<void> setReaderColumnWidth(double v) async {
    await state.setReaderColumnWidth(v);
    _emit();
  }
}

final settingsProvider = StateNotifierProvider<SettingsNotifier, AppSettings>((
  ref,
) {
  final prefs = ref.watch(sharedPrefsProvider);
  return SettingsNotifier(prefs);
});

/// One book's own reading preferences (appearance and speed), persisted per book.
class BookReadingOverridesNotifier extends StateNotifier<ReadingOverrides> {
  BookReadingOverridesNotifier(SharedPreferences prefs, this.bookId)
    : _store = BookReadingStore(prefs),
      super(BookReadingStore(prefs).read(bookId));

  final String bookId;
  final BookReadingStore _store;

  Future<void> update(
    ReadingOverrides Function(ReadingOverrides) change,
  ) async {
    state = change(state);
    await _store.write(bookId, state);
  }

  /// The speed this book plays at from now on.
  Future<void> setPlaybackSpeed(double speed) =>
      update((overrides) => overrides.withPlaybackSpeed(speed));

  /// "Use the default": the book follows the default for all books again.
  Future<void> clear() async {
    state = ReadingOverrides.none;
    await _store.write(bookId, state);
  }
}

/// The voice chosen for one book (null = the voice of its language).
final bookVoiceProvider =
    StateNotifierProvider.family<BookVoiceNotifier, TtsSelection?, String>(
      (ref, bookId) =>
          BookVoiceNotifier(BookVoices(ref.watch(sharedPrefsProvider)), bookId),
    );

class BookVoiceNotifier extends StateNotifier<TtsSelection?> {
  BookVoiceNotifier(this._store, this._bookId)
    : super(_store.voiceFor(_bookId));
  final BookVoices _store;
  final String _bookId;

  Future<void> choose(TtsSelection selection) async {
    state = selection;
    await _store.set(_bookId, selection);
  }

  Future<void> clear() async {
    state = null;
    await _store.clear(_bookId);
  }
}

/// The punctuation narration chosen for one book (null = the defaults).
final bookPunctuationProvider =
    StateNotifierProvider.family<
      BookPunctuationNotifier,
      PunctuationNarration?,
      String
    >(
      (ref, bookId) => BookPunctuationNotifier(
        BookPunctuation(ref.watch(sharedPrefsProvider)),
        bookId,
      ),
    );

class BookPunctuationNotifier extends StateNotifier<PunctuationNarration?> {
  BookPunctuationNotifier(this._store, this._bookId)
    : super(_store.forBook(_bookId));
  final BookPunctuation _store;
  final String _bookId;

  /// [base] is what the book reads with while it has no choice of its own (the global setting).
  Future<void> change(
    PunctuationNarration Function(PunctuationNarration) edit, {
    PunctuationNarration base = const PunctuationNarration(),
  }) async {
    state = edit(state ?? base);
    await _store.set(_bookId, state!);
  }
}

final bookReadingOverridesProvider =
    StateNotifierProvider.family<
      BookReadingOverridesNotifier,
      ReadingOverrides,
      String
    >(
      (ref, bookId) =>
          BookReadingOverridesNotifier(ref.watch(sharedPrefsProvider), bookId),
    );

/// The settings the reader of [bookId] uses: the default for all books with the
/// book's own overrides on top (null = the default itself).
final readerSettingsProvider = Provider.family<AppSettings, String?>((
  ref,
  bookId,
) {
  final base = ref.watch(settingsProvider);
  if (bookId == null) return base;
  final overrides = ref.watch(bookReadingOverridesProvider(bookId));
  return overrides.isEmpty
      ? base
      : BookScopedAppSettings(ref.watch(sharedPrefsProvider), overrides);
});

/// The settings the open page was laid out with while the Aa menu is up; null when it is closed.
/// Changes made in the menu reach the page only when it closes (OK), as on the iPhone.
final readerAppearanceFrozenProvider = StateProvider<AppSettings?>(
  (ref) => null,
);

/// What the page of [bookId] draws with: the frozen settings while the Aa menu is open, else the
/// live reader settings.
final appliedReaderSettingsProvider = Provider.family<AppSettings, String?>(
  (ref, bookId) =>
      ref.watch(readerAppearanceFrozenProvider) ??
      ref.watch(readerSettingsProvider(bookId)),
);

/// Reads of [_real] as they were when the snapshot was taken; writes go to the real store.
class _SnapshotPrefs implements SharedPreferences {
  _SnapshotPrefs(this._real)
    : _values = {for (final k in _real.getKeys()) k: _real.get(k)};

  final SharedPreferences _real;
  final Map<String, Object?> _values;

  @override
  Object? get(String key) => _values[key];
  @override
  String? getString(String key) => _values[key] as String?;
  @override
  bool? getBool(String key) => _values[key] as bool?;
  @override
  int? getInt(String key) => _values[key] as int?;
  @override
  double? getDouble(String key) => (_values[key] as num?)?.toDouble();
  @override
  List<String>? getStringList(String key) =>
      (_values[key] as List?)?.cast<String>();
  @override
  bool containsKey(String key) => _values.containsKey(key);
  @override
  Set<String> getKeys() => _values.keys.toSet();
  @override
  Future<bool> setString(String key, String value) =>
      _real.setString(key, value);
  @override
  Future<bool> setBool(String key, bool value) => _real.setBool(key, value);
  @override
  Future<bool> setInt(String key, int value) => _real.setInt(key, value);
  @override
  Future<bool> setDouble(String key, double value) =>
      _real.setDouble(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _real.setStringList(key, value);
  @override
  Future<bool> remove(String key) => _real.remove(key);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('$invocation');
}

/// The reader settings of [bookId] as they are now, held still while the Aa menu changes the
/// live ones.
AppSettings snapshotReaderSettings(
  SharedPreferences prefs,
  String? bookId,
  ReadingOverrides overrides,
) {
  final held = _SnapshotPrefs(prefs);
  return bookId == null || overrides.isEmpty
      ? MirrorAppSettings(held)
      : BookScopedAppSettings(held, overrides);
}

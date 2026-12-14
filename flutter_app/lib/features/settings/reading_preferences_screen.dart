import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_settings.dart';
import '../../models/reading_overrides.dart';
import '../playback/resume_rewind.dart';
import '../playback/resume_rewind_labels.dart';
import '../../state/providers.dart';
import '../reader/reader_theme_colors.dart';
import 'reader_font_catalog_screen.dart';

/// The reading appearance screen. Settings opens
/// it as "Default for all books"; a book's Aa opens it for that book, where the
/// mode is explicit at the top with a switch to use book-specific settings.
class ReadingPreferencesScreen extends ConsumerStatefulWidget {
  const ReadingPreferencesScreen({super.key, this.bookId});

  /// The open book, or null when opened from Settings.
  final String? bookId;

  @override
  ConsumerState<ReadingPreferencesScreen> createState() =>
      _ReadingPreferencesScreenState();
}

class _ReadingPreferencesScreenState
    extends ConsumerState<ReadingPreferencesScreen> {
  /// True while editing this book's own preferences.
  late bool _forBook = _initialScope();

  static const _legacyScopeKey = 'readingPrefsForBook';
  static String _scopeKey(String bookId) => '$_legacyScopeKey.$bookId';

  bool _initialScope() {
    final bookId = widget.bookId;
    if (bookId == null) return false;
    final prefs = ref.read(sharedPrefsProvider);
    return prefs.getBool(_scopeKey(bookId)) ??
        prefs.getBool(_legacyScopeKey) ??
        true;
  }

  Future<void> _setForBook(bool value, String bookId) async {
    setState(() => _forBook = value);
    final persistScope = ref
        .read(sharedPrefsProvider)
        .setBool(_scopeKey(bookId), value);
    if (!value) {
      await ref
          .read(bookReadingOverridesProvider(bookId).notifier)
          .update(
            (overrides) => ReadingOverrides(audioRate: overrides.audioRate),
          );
    }
    await persistScope;
  }

  String? get _bookId => _forBook ? widget.bookId : null;

  AppSettings get _shown => ref.watch(readerSettingsProvider(_bookId));

  Future<void> _edit({
    required ReadingOverrides Function(ReadingOverrides) forBook,
    required Future<void> Function(SettingsNotifier) forDefault,
  }) async {
    final bookId = _bookId;
    if (bookId != null) {
      await ref
          .read(bookReadingOverridesProvider(bookId).notifier)
          .update(forBook);
    } else {
      await forDefault(ref.read(settingsProvider.notifier));
    }
  }

  /// Sentinel for "Use default" in the book rewind pickers.
  static const _useDefaultRewind = -1;

  /// The book's own brief, short and long pause rewinds (RESUME-REWIND-PER-BOOK),
  /// "Use default" first; they apply to this book whatever the reading scope.
  List<Widget> _bookRewindRows(AppLocalizations t, String bookId) {
    final options = ref.watch(resumeRewindOptionsProvider);
    if (options == null) return const [];
    final settings = ref.watch(settingsProvider);
    final books = BookResumeRewinds(ref.watch(sharedPrefsProvider));
    return [
      for (final length in RewindLength.values)
        ListTile(
          key: ValueKey('reader-resume-rewind-${length.name}'),
          contentPadding: EdgeInsets.zero,
          title: Text(resumeRewindTitle(t, length)),
          // Below the title: "Use default (…)" is too wide beside it on a phone.
          subtitle: DropdownButton<int>(
            isExpanded: true,
            value:
                options.valid(books.seconds(bookId, length), length) ??
                _useDefaultRewind,
            items: [
              DropdownMenuItem(
                value: _useDefaultRewind,
                child: Text(
                  t.readerResumeRewindDefault(
                    resumeRewindLabel(
                      t,
                      options.selected(
                        resumeRewindSetting(settings, length),
                        length,
                      ),
                    ),
                  ),
                ),
              ),
              for (final value in options.choices(length))
                DropdownMenuItem(
                  value: value,
                  child: Text(resumeRewindLabel(t, value)),
                ),
            ],
            onChanged: (value) async {
              await books.set(
                bookId,
                length,
                value == null || value == _useDefaultRewind ? null : value,
              );
              if (mounted) setState(() {});
            },
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final settings = _shown;
    final bookId = widget.bookId;
    final theme = Theme.of(context);
    final font = settings.readerOverrideFontFamily
        ? settings.readerFontFamily
        : ReaderFontFamily.original;
    return Scaffold(
      appBar: AppBar(
        title: Text(t.readerSettingsTitle),
        actions: [
          if (widget.bookId != null)
            TextButton(
              key: const ValueKey('reader-appearance-ok'),
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(MaterialLocalizations.of(context).okButtonLabel),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            _forBook ? t.readingModeBook : t.readingModeDefault,
            style: theme.textTheme.titleMedium,
          ),
          if (bookId != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _forBook ? t.readingBookHint : t.readingDefaultHint,
                style: theme.textTheme.bodySmall,
              ),
            ),
            SwitchListTile(
              key: const ValueKey('reading-book-scope'),
              contentPadding: EdgeInsets.zero,
              title: Text(t.readingBookScopeToggle),
              value: _forBook,
              onChanged: (value) => _setForBook(value, bookId),
            ),
          ],
          const SizedBox(height: 16),
          Text(t.themeLabel, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceEvenly,
            spacing: 12,
            runSpacing: 8,
            children: [
              for (final option in ReaderTheme.values.where(
                (o) => o != ReaderTheme.custom,
              ))
                _ThemeSwatch(
                  theme: option,
                  selected: settings.readerTheme == option,
                  onTap: () => _edit(
                    forBook: (o) => o.copyWith(theme: option),
                    forDefault: (n) => n.setReaderTheme(option),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(t.fontLabel, style: theme.textTheme.titleSmall),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t.readerFontFamilyLabel),
            subtitle: Text(readerFontName(t, font)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final chosen = await Navigator.of(context).push<ReaderFontFamily>(
                MaterialPageRoute(
                  builder: (_) => ReaderFontCatalogScreen(selected: font),
                ),
              );
              if (!mounted || chosen == null) return;
              await _edit(
                forBook: (o) => o.copyWith(fontFamily: chosen),
                forDefault: (n) => n.setReaderFontFamily(chosen),
              );
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(t.sizeLabel),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.text_decrease),
                onPressed: settings.readerFontSize > 0
                    ? () => _edit(
                        forBook: (o) =>
                            o.copyWith(fontSize: settings.readerFontSize - 1),
                        forDefault: (n) =>
                            n.setReaderFontSize(settings.readerFontSize - 1),
                      )
                    : null,
              ),
              SizedBox(
                width: 56,
                child: Text(
                  '${settings.readerPointSize.toInt()} pt',
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.text_increase),
                onPressed:
                    settings.readerFontSize < AppSettings.maxReaderFontStep
                    ? () => _edit(
                        forBook: (o) =>
                            o.copyWith(fontSize: settings.readerFontSize + 1),
                        forDefault: (n) =>
                            n.setReaderFontSize(settings.readerFontSize + 1),
                      )
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(t.layoutLabel, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<ReaderLayout>(
            segments: [
              ButtonSegment(
                value: ReaderLayout.scrolling,
                label: Text(t.readerLayoutScrolling),
              ),
              ButtonSegment(
                value: ReaderLayout.chapterScrolling,
                label: Text(t.readerLayoutChapterScrolling),
              ),
              ButtonSegment(
                value: ReaderLayout.paginated,
                label: Text(t.readerLayoutPaginated),
              ),
            ],
            selected: {settings.readerLayout},
            onSelectionChanged: (s) => _edit(
              forBook: (o) => o.copyWith(layout: s.first),
              forDefault: (n) => n.setReaderLayout(s.first),
            ),
            showSelectedIcon: false,
          ),
          if (settings.readerLayout == ReaderLayout.paginated) ...[
            const SizedBox(height: 8),
            Text(
              t.readerPageTurnStyle,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              key: const ValueKey('reader-page-turn-style'),
              segments: [
                ButtonSegment(value: 'flip', label: Text(t.pageTurnFlip)),
                ButtonSegment(value: 'slide', label: Text(t.pageTurnSlide)),
                ButtonSegment(value: 'none', label: Text(t.pageTurnNone)),
              ],
              selected: {settings.readerPageTurnStyle},
              onSelectionChanged: (s) => ref
                  .read(settingsProvider.notifier)
                  .setReaderPageTurnStyle(s.first),
              showSelectedIcon: false,
            ),
            SwitchListTile(
              key: const ValueKey('reader-show-page-numbers'),
              contentPadding: EdgeInsets.zero,
              title: Text(t.readerShowPageNumbers),
              value: settings.readerShowPageNumbers,
              onChanged: (v) => ref
                  .read(settingsProvider.notifier)
                  .setReaderShowPageNumbers(v),
            ),
          ],
          const SizedBox(height: 4),
          Text(t.readerAlignmentLabel, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<ReaderTextAlignment>(
            segments: [
              ButtonSegment(
                value: ReaderTextAlignment.justified,
                label: Text(t.readerAlignmentJustified),
              ),
              ButtonSegment(
                value: ReaderTextAlignment.left,
                label: Text(t.readerAlignmentLeft),
              ),
            ],
            selected: {settings.readerTextAlignment},
            onSelectionChanged: (s) => _edit(
              forBook: (o) => o.copyWith(alignment: s.first),
              forDefault: (n) => n.setReaderTextAlignment(s.first),
            ),
            showSelectedIcon: false,
          ),
          _SliderRow(
            label: t.lineSpacingLabel,
            value: settings.readerLineSpacing,
            min: 0,
            max: 16,
            divisions: 8,
            display: '${settings.readerLineSpacing.toInt()} pt',
            onChanged: (v) => _edit(
              forBook: (o) => o.copyWith(lineSpacing: v),
              forDefault: (n) => n.setReaderLineSpacing(v),
            ),
          ),
          _SliderRow(
            label: t.marginLabel,
            value: settings.readerMargin,
            min: 8,
            max: 80,
            divisions: 18,
            display: '${settings.readerMargin.toInt()} pt',
            onChanged: (v) => _edit(
              forBook: (o) => o.copyWith(margin: v),
              forDefault: (n) => n.setReaderMargin(v),
            ),
          ),
          const SizedBox(height: 12),
          Text(t.playbackSection, style: theme.textTheme.titleSmall),
          SwitchListTile(
            key: const ValueKey('reader-audio-tracking'),
            contentPadding: EdgeInsets.zero,
            title: Text(t.readerAudioTracking),
            subtitle: Text(t.readerAudioTrackingDescription),
            value: settings.readerAudioTracking,
            onChanged: (v) =>
                ref.read(settingsProvider.notifier).setReaderAudioTracking(v),
          ),
          if (bookId != null) ..._bookRewindRows(t, bookId),
        ],
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final ReaderTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('reading-theme-${theme.rawValue}'),
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: ReaderThemeColors.previewColor(theme),
              border: Border.all(
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : Colors.grey.shade400,
                width: selected ? 3 : 1,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _themeName(AppLocalizations.of(context)!, theme),
            style: const TextStyle(fontSize: 11),
          ),
        ],
      ),
    ),
  );
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.display,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        SizedBox(width: 120, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(width: 56, child: Text(display, textAlign: TextAlign.end)),
      ],
    ),
  );
}

String _themeName(AppLocalizations t, ReaderTheme theme) => switch (theme) {
  ReaderTheme.auto => t.readerThemeAuto,
  ReaderTheme.light => t.readerThemeLight,
  ReaderTheme.sepia => t.readerThemeSepia,
  ReaderTheme.parchment => t.readerThemeParchment,
  ReaderTheme.paper => t.readerThemePaper,
  ReaderTheme.dark => t.readerThemeDark,
  ReaderTheme.black => t.readerThemeBlack,
  ReaderTheme.custom => t.readerThemeCustom,
};

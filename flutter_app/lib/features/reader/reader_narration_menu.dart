import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design_system/menu_animation.dart';
import '../../l10n/app_localizations.dart';
import '../../models/language_model_choices.dart';
import '../../models/language_model_resolution.dart' show primaryBookLanguage;
import '../../models/language_names.dart';
import '../library/library_screen.dart' show libraryStoreProvider;
import '../../screens/models_screen.dart';
import '../../models/tts_catalog.dart';
import '../../models/reader_listening_position.dart';
import '../../models/tts_preferences.dart';
import '../../state/providers.dart';

/// Catalog models already on disk. The reader never downloads anything: model
/// installation stays an explicit action in Settings.
final installedNarrationModelIdsProvider =
    FutureProvider.autoDispose<Set<String>>((ref) async {
      final converter = ref.watch(embeddedConverterProvider);
      final catalog = await ref.watch(ttsCatalogProvider.future);
      final root = await ref.watch(ttsModelRootProvider.future);
      final installed = <String>{};
      for (final model in catalog.models) {
        final id = model['id'];
        if (id is! String || id.isEmpty) continue;
        if (await converter.ttsModelMetadata(modelId: id, root: root) != null) {
          installed.add(id);
        }
      }
      return installed;
    });

/// Base language of the open book, analyzed once per book by Rust and cached
/// (the user's correction, else the profile primary, else `confirmed`). Null when
/// it cannot be determined: the menu then keeps the plain catalog list.
final readerBookLanguageProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, bookId) async {
      try {
        final library = ref.read(libraryStoreProvider);
        final index = library.books.indexWhere((book) => book.id == bookId);
        if (index < 0) return null;
        final path = await library.ensureSupportedBookPath(
          library.books[index],
        );
        final analysis = await ref
            .read(bookLanguageCacheProvider)
            .analysis(
              converter: ref.read(embeddedConverterProvider),
              bookId: bookId,
              path: path,
            );
        final tag = primaryBookLanguage(
          analysis,
          corrected: ref
              .read(bookLanguageCorrectionsProvider)
              .decision(bookId)
              .bookLanguage,
        );
        if (tag == null || tag.trim().isEmpty) return null;
        return LanguageModelChoices.baseLanguage(tag);
      } catch (error) {
        debugPrint('Reader book language unavailable: $error');
        return null;
      }
    });

/// Localized name of a narration choice, shared by Settings and the reader.
String ttsSelectionLabel(AppLocalizations t, TtsSelection selection) {
  if (selection.representsSameRequest(TtsSelection.automaticPiper)) {
    return t.ttsAutomaticPiper;
  }
  if (selection.representsSameRequest(TtsSelection.faber)) {
    return t.ttsFaberOffline;
  }
  if (selection.representsSameRequest(TtsSelection.edge)) {
    return t.ttsEdgeOnline;
  }
  if (selection.engine == 'system') return t.ttsSystemOffline;
  return selection.displayName;
}

/// Narration models the reader can switch to without installing anything.
///
/// The active primary comes first so it is always listed and marked. Piper
/// models appear only when installed, manual low-quality models stay in
/// Settings, and online Edge speech is offered only after the user has
/// consented to online fallback.
List<TtsSelection> readerNarrationChoices({
  required TtsPreferences preferences,
  required TtsPreferences recommended,
  required TtsCatalog? catalog,
  required Set<String> installedModelIds,
}) {
  final result = <TtsSelection>[];
  void add(TtsSelection candidate) {
    final isPrimary = candidate.representsSameRequest(preferences.primary);
    final modelId = candidate.modelId;
    if (!isPrimary &&
        candidate.engine == 'piper' &&
        modelId != null &&
        modelId != TtsSelection.automaticPiper.modelId &&
        !installedModelIds.contains(modelId)) {
      return;
    }
    if (candidate.manualModel &&
        !candidate.representsSameRequest(preferences.primary)) {
      return;
    }
    if (candidate.engine == 'edge' &&
        !preferences.allowOnlineFallback &&
        !candidate.representsSameRequest(preferences.primary)) {
      return;
    }
    if (!result.any((existing) => existing.representsSameRequest(candidate))) {
      result.add(candidate);
    }
  }

  add(preferences.primary);
  for (final selection in catalog?.selections() ?? const <TtsSelection>[]) {
    add(selection);
  }
  add(recommended.primary);
  add(TtsSelection.faber);
  add(TtsSelection.edge);
  add(TtsSelection.system);
  return result;
}

/// The reader's live switch for a book in [language]: only what is ready for
/// it (installed models serving the language, the system voice when the
/// platform has one, and online speech once consented). The active primary is
/// always listed and marked, even when it is not one of them.
({List<TtsSelection> choices, bool hasNoModel})
readerNarrationChoicesForLanguage({
  required String language,
  required TtsPreferences preferences,
  required TtsCatalog? catalog,
  required Set<String> installedModelIds,
  required List<String> systemVoiceLanguages,
}) {
  final base = LanguageModelChoices.baseLanguage(language);
  bool serves(Map<String, dynamic> model) {
    final tags = model['languages'];
    return tags is List &&
        tags.any((tag) => LanguageModelChoices.baseLanguage('$tag') == base);
  }

  final servedPiper = <String>{};
  var servesOnline = false;
  for (final model in catalog?.models ?? const <Map<String, dynamic>>[]) {
    if (!serves(model)) continue;
    if (model['engine'] == 'edge') {
      servesOnline = true;
    } else if (model['id'] is String) {
      servedPiper.add(model['id'] as String);
    }
  }
  final result = <TtsSelection>[];
  void add(TtsSelection candidate) {
    if (!result.any((existing) => existing.representsSameRequest(candidate))) {
      result.add(candidate);
    }
  }

  // Same selections the Models screen stores per language.
  for (final id in servedPiper) {
    if (installedModelIds.contains(id)) {
      add(TtsSelection(engine: 'piper', modelId: id));
    }
  }
  if (systemVoiceLanguages.any(
    (tag) => LanguageModelChoices.baseLanguage(tag) == base,
  )) {
    add(TtsSelection.system);
  }
  if (servesOnline && preferences.allowOnlineFallback) add(TtsSelection.edge);
  final hasNoModel = result.isEmpty;
  if (!result.any((s) => s.representsSameRequest(preferences.primary))) {
    result.insert(0, preferences.primary);
  }
  return (choices: result, hasNoModel: hasNoModel);
}

/// One command of the reader overflow menu, which becomes the recent tool when chosen.
class ReaderMenuEntry {
  const ReaderMenuEntry({
    required this.icon,
    required this.label,
    required this.onSelected,
    required this.tool,
  });

  final IconData icon;
  final String label;
  final VoidCallback onSelected;
  final ReaderTool tool;
}

const Object _openModels = 'open-models';
const Object _useDefault = 'use-default-voice';

class ReaderToolsMenu extends ConsumerWidget {
  const ReaderToolsMenu({
    super.key,
    required this.entries,
    required this.color,
  });

  final List<ReaderMenuEntry> entries;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<ReaderMenuEntry>(
      popUpAnimationStyle: kMenuAnimationStyle,
      key: const ValueKey('reader-overflow-menu'),
      icon: Icon(Icons.more_vert, color: color),
      tooltip:
          AppLocalizations.of(context)?.readerMoreOptions ??
          MaterialLocalizations.of(context).showMenuTooltip,
      onSelected: (entry) {
        ref.read(readerRecentToolProvider.notifier).set(entry.tool);
        entry.onSelected();
      },
      itemBuilder: (_) => [
        for (final entry in entries)
          PopupMenuItem(
            key: ValueKey('reader-menu-${entry.tool.name}'),
            value: entry,
            child: Row(
              children: [
                Icon(entry.icon, size: 20),
                const SizedBox(width: 12),
                Flexible(child: Text(entry.label)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Opens the book's voice chooser from a button or a reader toolbar action.
class ReaderNarrationMenu extends ConsumerWidget {
  const ReaderNarrationMenu({
    super.key,
    this.color,
    this.onChanged,
    this.currentSentence,
    this.toolbarBuilder,
    this.bookId,
  });

  /// The open book; its language narrows the narration list to what is ready
  /// for it. Without it (or when the language is unknown) the whole catalog
  /// list is shown.
  final String? bookId;

  final Color? color;

  final Widget Function(VoidCallback openVoicePicker)? toolbarBuilder;

  /// Called after a different model is saved, with the sentence that was
  /// being read when it was chosen (null when none is playing).
  final Future<void> Function(
    TtsSelection selection,
    ReaderListeningPosition? sentence,
  )?
  onChanged;

  /// Sampled at the moment of the tap, before anything is saved.
  final Future<ReaderListeningPosition?> Function()? currentSentence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context)!;
    final settings = ref.watch(settingsProvider);
    final catalog = ref.watch(ttsCatalogProvider).asData?.value;
    final installed =
        ref.watch(installedNarrationModelIdsProvider).asData?.value ??
        const <String>{};
    final recommended =
        catalog?.recommendedPreferences ?? const TtsPreferences.appDefaults();
    final globalPreferences = settings.configuredTtsPreferences ?? recommended;
    // With a book open, the picker is the voice of THIS book: the one it has, else the voice of
    // its language, else the saved default. Nothing global is changed from here.
    final bookVoice = bookId == null
        ? null
        : ref.watch(bookVoiceProvider(bookId!));
    final language = bookId == null
        ? null
        : ref.watch(readerBookLanguageProvider(bookId!)).asData?.value;
    final languageVoice = language == null
        ? null
        : ref.watch(languageModelChoicesProvider).choiceFor(language);
    final defaultVoice = languageVoice ?? globalPreferences.primary;
    final preferences = globalPreferences.withPrimary(
      bookVoice ?? defaultVoice,
    );
    // Only a known book language needs the platform's voices.
    final systemVoices = language == null
        ? const <String>[]
        : ref.watch(systemVoiceLanguagesProvider).asData?.value ??
              const <String>[];
    final forLanguage = language == null
        ? null
        : readerNarrationChoicesForLanguage(
            language: language,
            preferences: preferences,
            catalog: catalog,
            installedModelIds: installed,
            systemVoiceLanguages: systemVoices,
          );
    final choices =
        forLanguage?.choices ??
        readerNarrationChoices(
          preferences: preferences,
          recommended: recommended,
          catalog: catalog,
          installedModelIds: installed,
        );
    // Nothing is ready for the book's language: lead to the Models screen on it.
    final onlyActive = forLanguage?.hasNoModel ?? false;

    Future<void> selectVoice(Object value) async {
      if (value is _PunctuationOption) {
        // Per book, and used from the next audio generated: nothing playing is changed.
        await ref
            .read(bookPunctuationProvider(bookId!).notifier)
            .change(
              (current) => value.toggled(current),
              base: globalPreferences.punctuationNarration,
            );
        return;
      }
      if (value == _openModels) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ModelsScreen(initialLanguage: language),
          ),
        );
        return;
      }
      if (value == _useDefault) {
        final sentence = await currentSentence?.call();
        if (!context.mounted) return;
        await ref.read(bookVoiceProvider(bookId!).notifier).clear();
        await onChanged?.call(defaultVoice, sentence);
        return;
      }
      final selected = choices[value as int];
      if (selected.representsSameRequest(preferences.primary)) return;
      final sentence = await currentSentence?.call();
      if (!context.mounted) return;
      if (bookId != null) {
        await ref.read(bookVoiceProvider(bookId!).notifier).choose(selected);
      } else {
        await ref
            .read(settingsProvider.notifier)
            .setTtsPreferences(preferences.withPrimary(selected));
      }
      await onChanged?.call(selected, sentence);
    }

    final punctuation = bookId == null
        ? const PunctuationNarration()
        : ref.watch(bookPunctuationProvider(bookId!)) ??
              globalPreferences.punctuationNarration;

    List<PopupMenuEntry<Object>> voiceItems() => [
      PopupMenuItem<Object>(
        enabled: false,
        child: _MenuNote(
          bookId == null ? t.readerNarrationModel : t.readerBookVoiceTitle,
        ),
      ),
      for (var index = 0; index < choices.length; index++)
        CheckedPopupMenuItem<Object>(
          key: ValueKey('narration-${jsonEncode(choices[index].toJson())}'),
          value: index,
          checked: choices[index].representsSameRequest(preferences.primary),
          child: Text(ttsSelectionLabel(t, choices[index])),
        ),
      if (bookVoice != null) ...[
        const PopupMenuDivider(),
        PopupMenuItem<Object>(
          key: const ValueKey('reader-menu-use-default-voice'),
          value: _useDefault,
          child: Text(t.readingUseDefault),
        ),
      ],
      if (bookId != null) ...[
        const PopupMenuDivider(),
        PopupMenuItem<Object>(
          enabled: false,
          child: _MenuNote(t.readerPunctuationNarrationTitle),
        ),
        for (final option in _PunctuationOption.values)
          CheckedPopupMenuItem<Object>(
            key: ValueKey('reader-punctuation-${option.name}'),
            value: option,
            checked: option.isOn(punctuation),
            child: Text(option.label(t)),
          ),
      ],
      const PopupMenuDivider(),
      if (onlyActive)
        PopupMenuItem<Object>(
          enabled: false,
          key: const ValueKey('narration-missing'),
          child: _MenuNote(t.modelsMissingTitle(languageEndonym(language!))),
        ),
      PopupMenuItem<Object>(
        key: const ValueKey('reader-menu-open-models'),
        value: _openModels,
        child: Text(t.modelsMissingAction),
      ),
    ];

    final toolbar = toolbarBuilder;
    if (toolbar == null) {
      return PopupMenuButton<Object>(
        popUpAnimationStyle: kMenuAnimationStyle,
        key: const ValueKey('reader-overflow-menu'),
        icon: Icon(Icons.more_vert, color: color),
        tooltip: t.readerVoiceModels,
        onSelected: selectVoice,
        itemBuilder: (_) => voiceItems(),
      );
    }
    return toolbar(() async {
      final anchor = context.findRenderObject();
      final overlay = Navigator.of(context).overlay?.context.findRenderObject();
      if (anchor is! RenderBox || overlay is! RenderBox) return;
      final origin = anchor.localToGlobal(Offset.zero, ancestor: overlay);
      final selection = await showMenu<Object>(
        popUpAnimationStyle: kMenuAnimationStyle,
        context: context,
        position: RelativeRect.fromSize(origin & anchor.size, overlay.size),
        items: voiceItems(),
      );
      if (context.mounted && selection != null) await selectVoice(selection);
    });
  }
}

/// One punctuation option of the reading-book menu (the same four as the 16e).
enum _PunctuationOption {
  quotes,
  parentheses,
  dashes,
  colons;

  bool isOn(PunctuationNarration value) => switch (this) {
    quotes => value.quotes,
    parentheses => value.parentheses,
    dashes => value.dashes,
    colons => value.colons,
  };

  PunctuationNarration toggled(PunctuationNarration value) => switch (this) {
    quotes => value.copyWith(quotes: !value.quotes),
    parentheses => value.copyWith(parentheses: !value.parentheses),
    dashes => value.copyWith(dashes: !value.dashes),
    colons => value.copyWith(colons: !value.colons),
  };

  String label(AppLocalizations t) => switch (this) {
    quotes => t.narrateQuotationMarks,
    parentheses => t.narrateParentheses,
    dashes => t.narrateDashes,
    colons => t.narrateColons,
  };
}

/// A section label or note inside a popup menu. It is not actionable, so the item is disabled, but
/// it is information: its text keeps the secondary text colour (the disabled colour measured 2.3:1).
class _MenuNote extends StatelessWidget {
  const _MenuNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
  );
}

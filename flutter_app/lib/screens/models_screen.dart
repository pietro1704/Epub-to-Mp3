import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/language_model_choices.dart';
import '../models/language_model_resolution.dart';
import '../models/language_names.dart';
import '../models/language_order.dart' show systemLocalesProvider;
import '../models/tts_preferences.dart';
import '../state/providers.dart';
import '../features/conversion/embedded_conversion_contract.dart'
    show EmbeddedConverterUnavailable;
import '../features/playback/global_voice_migration.dart';
import 'models_language_screen.dart';
import 'models_languages_screen.dart';
import '../features/settings/settings_screen.dart' show VoiceSelectionSettings;

/// Narration settings in the iPhone order: the fallback switches, footnotes, silence trim and the
/// row that opens all languages, then the voice of each language. Installing a model is always an
/// explicit tap on its row of the language page.
class ModelsScreen extends ConsumerStatefulWidget {
  const ModelsScreen({super.key, this.initialLanguage, this.embedded = false});

  /// Base language to open on (from the missing-model alert): the languages route opens with
  /// its section expanded.
  final String? initialLanguage;

  /// True when hosted inside wide Settings' left column: omits the outer app bar and aligns
  /// padding/headers with the adjacent preferences column.
  final bool embedded;

  @override
  ConsumerState<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends ConsumerState<ModelsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _migrateGlobalVoice());
    if (widget.initialLanguage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openLanguage(widget.initialLanguage!);
      });
    }
  }

  /// The old global primary voice becomes a per-language choice, once.
  Future<void> _migrateGlobalVoice() async {
    try {
      final data = await loadModelsData(ref);
      if (!mounted) return;
      await migrateGlobalVoiceToLanguageChoices(
        prefs: ref.read(sharedPrefsProvider),
        configured: ref.read(settingsProvider).configuredTtsPreferences,
        models: data.models,
        choiceFor: (language) => ref.read(languageModelChoicesProvider).choiceFor(language),
        choose: (language, selection) =>
            ref.read(languageModelChoicesProvider.notifier).choose(language, selection),
        savePreferences: (preferences) =>
            ref.read(settingsProvider.notifier).setTtsPreferences(preferences),
        deviceLanguages: [
          for (final l in ref.read(systemLocalesProvider)) l.languageCode.toLowerCase(),
        ],
        libraryLanguages: ref
            .read(bookLanguageCacheProvider)
            .knownPrimaryLanguages(
              corrected: (id) => ref.read(bookLanguageCorrectionsProvider).decision(id).bookLanguage,
            )
            .values
            .toList(),
      );
      // A moved choice changes what Rust resolves for its language.
      if (!mounted) return;
      final next = _loadRows();
      setState(() {
        _rows = next;
      });
    } catch (_) {
      // The catalog is unavailable: the migration runs at a later visit.
    }
  }

  void _openLanguages([String? initialLanguage]) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => ModelsLanguagesScreen(initialLanguage: initialLanguage),
          ),
        )
        .then((_) {
          if (!mounted) return;
          final next = _loadRows();
          setState(() {
            _rows = next;
          });
        });
  }

  void _openLanguage(String language) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => ModelsLanguageScreen(language: language),
          ),
        )
        .then((_) {
          if (!mounted) return;
          final next = _loadRows();
          setState(() {
            _rows = next;
          });
        });
  }

  late Future<_LanguageRows> _rows = _loadRows();

  /// The languages worth a row here, each with the voice that plays it: the system's languages,
  /// the languages of the books in the library, and any language with a choice or an installed
  /// model. A row warns when a book of the library needs a language that has no voice.
  Future<_LanguageRows> _loadRows() async {
    final ModelsData data;
    try {
      data = await loadModelsData(ref);
    } on EmbeddedConverterUnavailable {
      // No converter (a host without the runtime, or a test): no rows, instead of an error the
      // FutureBuilder would report.
      return const _LanguageRows([]);
    }
    final choices = ref.read(languageModelChoicesProvider);
    final corrections = ref.read(bookLanguageCorrectionsProvider);
    final books = ref
        .read(bookLanguageCacheProvider)
        .knownPrimaryLanguages(
          corrected: (id) => corrections.decision(id).bookLanguage,
        )
        .values
        .map(LanguageModelChoices.baseLanguage)
        .toSet();
    final systemVoices = (await ref.read(systemVoiceLanguagesProvider.future))
        .map(LanguageModelChoices.baseLanguage)
        .toSet();
    final catalogTags = data.languages.map((l) => l.tag).toSet();
    final installedByLanguage = <String, String>{};
    for (final model in data.models) {
      final id = model['id'];
      if (model['engine'] == 'edge' || !data.installed.contains(id)) continue;
      for (final tag in (model['languages'] as List? ?? const [])) {
        installedByLanguage.putIfAbsent(LanguageModelChoices.baseLanguage('$tag'), () => '$id');
      }
    }
    final wanted = modelsRootLanguageOrder(
      system: ref.read(systemLocalesProvider).map((l) => l.languageCode),
      books: books,
      choices: choices.byLanguage.keys,
      installed: installedByLanguage.keys,
      catalog: catalogTags,
    );
    // Each row shows the voice Rust resolves for its language with today's settings, as the
    // iPhone does (ModelsByLanguageModel.rootRows): the same request a job would send.
    final converter = ref.read(embeddedConverterProvider);
    final configured =
        ref.read(settingsProvider).configuredTtsPreferences ?? const TtsPreferences.appDefaults();
    final primary = configured.primary;
    final automaticPrimary = primary.representsSameRequest(TtsSelection.automaticPiper);
    int? androidApi;
    try {
      androidApi = (await ref.read(ttsCatalogProvider.future)).androidApi;
    } catch (_) {}
    final installedPiper = [
      for (final model in data.models)
        if (model['engine'] != 'edge' && data.installed.contains(model['id'])) '${model['id']}',
    ];
    final voices = await ref.read(systemVoiceLanguagesProvider.future);
    Future<LanguageModelResolution?> resolve(String base) async {
      try {
        return await converter.resolveLanguageModel(
          LanguageModelRequest(
            bookLanguage: base,
            platform: switch (defaultTargetPlatform) {
              TargetPlatform.android => 'Android',
              TargetPlatform.windows => 'Windows',
              TargetPlatform.macOS => 'Macos',
              TargetPlatform.iOS => 'Ios',
              _ => 'Linux',
            },
            androidApi: androidApi,
            perLanguageChoices: choices.byLanguage,
            primary: automaticPrimary ? null : primary,
            allowOnlineFallback: configured.allowOnlineFallback,
            allowAutomaticSystemVoiceFallback: configured.policyVersion == 2,
            installedModelIds: installedPiper,
            systemVoices: voices,
          ),
        );
      } catch (_) {
        return null;
      }
    }

    return _LanguageRows([
      for (final base in wanted)
        _LanguageRow(
          base,
          choice: choices.choiceFor(base),
          installedModel: installedByLanguage[base],
          systemVoice: systemVoices.contains(base),
          needed: books.contains(base),
          resolution: await resolve(base),
        ),
    ]);
  }

  /// The iPhone root detail (ModelsByLanguageModel.rootDetail): the resolved voice, "System"
  /// for the system fallback, "No voice installed" when nothing reads the language.
  String _rootDetail(LanguageModelResolution? resolution, AppLocalizations t) {
    if (resolution == null) return '';
    final selection = resolution.selection;
    return switch (resolution.status) {
      LanguageModelStatus.missingModel => t.modelsRootNoVoice,
      LanguageModelStatus.systemFallback => t.modelsRootSystem,
      LanguageModelStatus.selected when selection != null => switch (selection.engine) {
        'system' => t.modelsSystemVoice,
        'edge' => 'Edge',
        _ => selection.modelId ?? selection.displayName,
      },
      _ => '',
    };
  }

  Widget _languageTile(_LanguageRow row, LanguageModelChoices choices, AppLocalizations t) {
    // ModelsRootRows.needsVoice: a book of the library needs it and Rust finds no voice.
    final missing = row.needed && row.resolution?.status == LanguageModelStatus.missingModel;
    return ListTile(
      key: ValueKey('models-language-${row.language}'),
      title: Text(languageEndonym(row.language)),
      subtitle: Text(_rootDetail(row.resolution, t)),
      leading: missing
          ? Icon(Icons.warning_amber_rounded, color: Theme.of(context).colorScheme.error)
          : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _openLanguage(row.language),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final headerStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w600,
    );
    final embedded = widget.embedded;
    final body = ListView(
      padding: embedded ? const EdgeInsets.all(20) : EdgeInsets.zero,
      children: [
        if (embedded)
          Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(t.modelsTitle, style: headerStyle),
            ),
          ),
        // The iPhone root: the fallback switches and All languages first, then the voice of each
        // language (ModelsScreenController.swift:96-107).
        Padding(
          padding: embedded
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: VoiceSelectionSettings(
            trailing: [
              ListTile(
                key: const ValueKey('models-languages-row'),
                leading: const Icon(Icons.translate),
                title: Text(t.modelsAllLanguages),
                subtitle: Text(t.modelsSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openLanguages,
              ),
            ],
          ),
        ),
        Semantics(
          header: true,
          child: Padding(
            padding: embedded
                ? const EdgeInsets.fromLTRB(16, 20, 16, 4)
                : const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(t.modelsVoiceForEachLanguage, style: headerStyle),
          ),
        ),
        FutureBuilder<_LanguageRows>(
          future: _rows,
          builder: (context, snapshot) {
            final rows = snapshot.data?.rows ?? const <_LanguageRow>[];
            // The choices are watched so a row follows the language page at once.
            final choices = ref.watch(languageModelChoicesProvider);
            return Card(
              margin: embedded ? null : const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                children: [
                  for (final row in rows) _languageTile(row, choices, t),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 24),
      ],
    );
    return Scaffold(
      appBar: embedded ? null : AppBar(title: Text(t.modelsTitle)),
      // Default/reserve voice and the online consent live here, as on the
      // Apple Models screen (Settings keeps a single row). They stay available
      // even when the language catalog cannot be loaded.
      body: body,
    );
  }
}

/// The languages of the Models root, in the iPhone order (ModelsRootRows.rows): the system's
/// languages first, then the library's, then those with a choice or an installed voice; each
/// base language once, restricted to the catalog.
List<String> modelsRootLanguageOrder({
  required Iterable<String> system,
  required Iterable<String> books,
  required Iterable<String> choices,
  required Iterable<String> installed,
  required Set<String> catalog,
}) {
  final order = <String>[];
  void add(String tag) {
    final base = LanguageModelChoices.baseLanguage(tag.trim());
    if (base.isNotEmpty && catalog.contains(base) && !order.contains(base)) order.add(base);
  }

  system.forEach(add);
  books.forEach(add);
  (choices.toList()..sort()).forEach(add);
  installed.forEach(add);
  return order;
}

class _LanguageRows {
  const _LanguageRows(this.rows);
  final List<_LanguageRow> rows;
}

class _LanguageRow {
  const _LanguageRow(
    this.language, {
    required this.choice,
    required this.installedModel,
    required this.systemVoice,
    required this.needed,
    this.resolution,
  });
  final String language;
  final TtsSelection? choice;
  final String? installedModel;
  final bool systemVoice;
  final bool needed;
  final LanguageModelResolution? resolution;
}

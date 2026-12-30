import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/models/model_detail_presentation.dart';
import '../design_system/menu_animation.dart';
import '../l10n/app_localizations.dart';
import '../models/language_model_choices.dart';
import '../models/language_names.dart';
import '../models/tts_preferences.dart';
import '../features/conversion/model_install/model_install_models.dart';
import '../features/conversion/voice_audition.dart';
import '../features/conversion/model_install/model_install_runner.dart';
import '../state/providers.dart';
import '../features/reader/reader_narration_menu.dart'
    show installedNarrationModelIdsProvider;
import 'models_languages_screen.dart' show ModelsData, loadModelsData;

export '../features/models/model_detail_presentation.dart'
    show modelInstallStageLabel;

/// One language's voice, on its own page: Automatic first, then the SYSTEM voice, the PIPER
/// models of this device (quality and size as a subtitle; a tap downloads with progress in the
/// row) and the EDGE online voices (they need the online consent). Choosing a voice here is what
/// plays books in this language; Rust resolves Automatic at job start.
/// The catalog models a language page lists. The "piper-default" alias is a catalog
/// placeholder, not a voice (iOS ModelsByLanguageViewState), so it is not a row.
List<Map<String, dynamic>> languageModelRows(
  Iterable<Map<String, dynamic>> models,
  String base,
) => [
  for (final model in models)
    if (model['id'] != 'piper-default' &&
        model['languages'] is List &&
        (model['languages'] as List).any(
          (tag) => LanguageModelChoices.baseLanguage('$tag') == base,
        ))
      model,
];

class ModelsLanguageScreen extends ConsumerStatefulWidget {
  const ModelsLanguageScreen({super.key, required this.language});

  /// Base language tag (`pt`, `en`).
  final String language;

  @override
  ConsumerState<ModelsLanguageScreen> createState() =>
      _ModelsLanguageScreenState();
}

class _ModelsLanguageScreenState extends ConsumerState<ModelsLanguageScreen> {
  late Future<ModelsData> _data = loadModelsData(ref);
  final Map<String, ModelInstallEvent?> _progress = {};
  final Map<String, ModelInstallCancellation> _cancellations = {};
  String? _error;
  String? _sampleId;
  VoiceAudition? _audition;

  @override
  void dispose() {
    final audition = _audition;
    if (audition != null) audition.stop();
    super.dispose();
  }

  /// One short sample of a voice. An online voice plays only with the online consent, and
  /// without it the same notice as the voice row is shown.
  Future<void> _sample(Map<String, dynamic> model) async {
    final audition = _audition = ref.read(voiceAuditionProvider);
    if (audition == null) return;
    final id = model['id'] as String;
    final messenger = ScaffoldMessenger.of(context);
    final t = AppLocalizations.of(context)!;
    if (audition.state.value != VoiceAuditionState.idle && _sampleId == id) {
      await audition.stop();
      return;
    }
    _sampleId = id;
    try {
      final catalog = await ref.read(ttsCatalogProvider.future);
      final selection = catalog
          .captureNewPreferences(TtsPreferences(primary: _selectionFor(model)))
          .primary;
      await audition.start(
        selection,
        _base,
        allowOnline: ref
            .read(settingsProvider)
            .ttsPreferences
            .allowOnlineFallback,
        modelsRoot: await ref.read(ttsModelRootProvider.future),
      );
    } on OnlineVoiceConsentRequired {
      messenger.showSnackBar(
        SnackBar(content: Text(t.modelsOnlineNeedsConsent)),
      );
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(t.voiceSampleFailed)));
    }
  }

  Widget _sampleButton(Map<String, dynamic> model, AppLocalizations t) {
    final id = model['id'] as String;
    final audition = ref.read(voiceAuditionProvider);
    if (audition == null) return const SizedBox.shrink();
    return ValueListenableBuilder<VoiceAuditionState>(
      valueListenable: audition.state,
      builder: (context, state, _) {
        final active =
            _sampleId == id &&
            state != VoiceAuditionState.idle &&
            state != VoiceAuditionState.failed;
        return IconButton(
          key: ValueKey('voice-sample-$id'),
          icon: Icon(
            active ? Icons.stop_circle_outlined : Icons.play_circle_outline,
          ),
          tooltip: active
              ? t.voiceSampleStop
              : (state == VoiceAuditionState.generating
                    ? t.voiceSamplePreparing
                    : t.voiceSampleTooltip),
          onPressed: () => _sample(model),
        );
      },
    );
  }

  String get _base => LanguageModelChoices.baseLanguage(widget.language);

  void _reload() {
    final next = loadModelsData(ref);
    setState(() {
      _data = next;
    });
  }

  static bool _isOnline(Map<String, dynamic> model) =>
      model['engine'] == 'edge';

  static TtsSelection _selectionFor(Map<String, dynamic> model) => TtsSelection(
    engine: model['engine'] as String,
    modelId: model['id'] as String,
  );

  bool _chosen(LanguageModelChoices choices, Map<String, dynamic> model) {
    final choice = choices.choiceFor(_base);
    return choice != null &&
        choice.engine == model['engine'] &&
        choice.modelId == model['id'];
  }

  SpeechModelTermsAcceptanceStore get _terms =>
      SpeechModelTermsAcceptanceStore(ref.read(sharedPrefsProvider));

  Future<void> _install(Map<String, dynamic> model) async {
    final id = model['id'] as String;
    if (_cancellations.containsKey(id)) return;
    final t = AppLocalizations.of(context)!;
    final allowed = await confirmModelTermsIfNeeded(
      context,
      model: model,
      terms: _terms,
      licenceLabel: _licenceLabel(t, model),
    );
    if (!allowed || !mounted) return;
    final converter = ref.read(embeddedConverterProvider);
    final token = ModelInstallCancellation();
    setState(() {
      _error = null;
      _progress[id] = null;
      _cancellations[id] = token;
    });
    try {
      final root = await ref.read(ttsModelRootProvider.future);
      ModelInstallEvent? last;
      await for (final event in converter.installTtsModelWithProgress(
        modelId: id,
        root: root,
        cancellation: token,
      )) {
        last = event;
        if (mounted && !event.stage.terminal) {
          setState(() => _progress[id] = event);
        }
      }
      if (last?.stage == ModelInstallStage.completed) {
        // Tapping a voice to download it is choosing it for this language.
        ref
            .read(languageModelChoicesProvider.notifier)
            .choose(_base, _selectionFor(model));
      } else if (last?.stage == ModelInstallStage.failed && mounted) {
        final t = AppLocalizations.of(context)!;
        final failure = last?.failure;
        setState(
          () => _error = failure != null
              ? modelInstallFailureLabel(t, failure)
              : t.modelInstallFailed,
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      _cancellations.remove(id);
      _progress.remove(id);
      ref.invalidate(installedNarrationModelIdsProvider);
      if (mounted) _reload();
    }
  }

  /// Sample plus, for an installed Piper voice, the row menu the iPhone offers: use
  /// Automatic (when this voice is the chosen one) and Remove.
  Widget _installedActions(
    Map<String, dynamic> model,
    AppLocalizations t, {
    required bool chosen,
  }) {
    final id = model['id'] as String;
    if (model['engine'] != 'piper') return _sampleButton(model, t);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _sampleButton(model, t),
        PopupMenuButton<String>(
          popUpAnimationStyle: kMenuAnimationStyle,
          key: ValueKey('voice-actions-$id'),
          tooltip: MaterialLocalizations.of(context).showMenuTooltip,
          onSelected: (action) {
            if (action == 'automatic') {
              ref.read(languageModelChoicesProvider.notifier).clear(_base);
            } else {
              _confirmRemove(model);
            }
          },
          itemBuilder: (_) => [
            if (chosen)
              PopupMenuItem(value: 'automatic', child: Text(t.modelsAutomatic)),
            PopupMenuItem(value: 'remove', child: Text(t.remove)),
          ],
        ),
      ],
    );
  }

  Future<void> _confirmRemove(Map<String, dynamic> model) async {
    final id = model['id'] as String;
    final t = AppLocalizations.of(context)!;
    final name = (model['model_name'] as String?) ?? id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t.modelRemoveConfirmTitle(name)),
        content: Text(t.modelRemoveConfirmMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t.remove),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final root = await ref.read(ttsModelRootProvider.future);
      await ref
          .read(embeddedConverterProvider)
          .removeTtsModel(modelId: id, root: root);
      // A removed voice cannot stay the chosen one: back to Automatic.
      if (_chosen(ref.read(languageModelChoicesProvider), model)) {
        ref.read(languageModelChoicesProvider.notifier).clear(_base);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      ref.invalidate(installedNarrationModelIdsProvider);
      if (mounted) _reload();
    }
  }

  void _choose(Map<String, dynamic> model) => ref
      .read(languageModelChoicesProvider.notifier)
      .choose(_base, _selectionFor(model));

  Widget _header(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );

  Widget _radio(bool selected) => Icon(
    selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
    color: selected ? Theme.of(context).colorScheme.primary : null,
  );

  String? _details(AppLocalizations t, Map<String, dynamic> model) {
    final bytes = model['download_bytes'];
    final megabytes = bytes is num && bytes > 0
        ? (bytes / 1000000).ceil()
        : null;
    return megabytes == null ? null : t.modelsSizeMb(megabytes);
  }

  String? _licenceLabel(AppLocalizations t, Map<String, dynamic> model) {
    if (model['engine'] != 'piper') return null;
    final licence = model['licence'];
    if (licence is! Map || licence['id'] is! String) {
      return t.modelLicenceUnknown;
    }
    final id = licence['id'] as String;
    return switch (licence['validation']) {
      'partial' => t.modelLicencePartial(id),
      'creator_declared' => t.modelLicenceCreatorDeclared(id),
      _ => t.modelLicenceUnknown,
    };
  }

  Widget _modelTile({
    required Map<String, dynamic> model,
    required bool installed,
    required bool usable,
    required LanguageModelChoices choices,
    required AppLocalizations t,
  }) {
    final id = model['id'] as String;
    final installing = _cancellations.containsKey(id);
    final chosen = _chosen(choices, model);
    final theme = Theme.of(context);
    final details = _details(t, model);
    final installState = model['installation'] is Map
        ? (model['installation'] as Map)['state'] as String?
        : null;
    final needsReinstall =
        installState == 'corrupted' || installState == 'stale_revision';
    final stateLabel = modelInstallationStateLabel(t, model);
    final showState =
        stateLabel != null &&
        (needsReinstall ||
            installState == 'not_applicable' ||
            installState == 'not_inspected' ||
            (installed && stateLabel.contains('·')));
    final fingerprint = SpeechModelTermsAcceptanceStore.termsFingerprint(model);
    final canRevokeTerms =
        SpeechModelTermsAcceptanceStore.requiresAcceptance(model) &&
        _terms.isAccepted(id, fingerprint);
    final subtitle = [
      if (!usable) t.modelsOnlineNeedsConsent,
      if (usable && showState) stateLabel,
      if (usable && !showState && !installed) t.modelsNotInstalled,
      ?modelQualityLabel(model),
      if (usable) ?details,
      ?_licenceLabel(t, model),
    ].join(' · ');
    return Column(
      children: [
        ListTile(
          key: ValueKey('model-$_base-$id'),
          enabled: usable,
          leading: _radio(chosen),
          title: Text(
            (model['model_name'] as String?) ?? id,
            // Not installed is said by the subtitle and the download icon; the disabled color is 2.6:1.
            style: (!installed || needsReinstall) && !installing
                ? TextStyle(color: theme.colorScheme.onSurfaceVariant)
                : null,
          ),
          subtitle: subtitle.isEmpty ? null : Text(subtitle),
          trailing: installing
              ? IconButton(
                  key: ValueKey('models-cancel-$id'),
                  icon: const Icon(Icons.close),
                  tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
                  onPressed: () => _cancellations[id]?.cancel(),
                )
              : ((!installed || needsReinstall) && usable
                    ? const Icon(Icons.download_outlined)
                    : _installedActions(model, t, chosen: chosen)),
          onTap: !usable || installing
              ? null
              : (installed && !needsReinstall)
              ? () => _choose(model)
              : () => _install(model),
        ),
        if (canRevokeTerms && !installing)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 56, bottom: 4),
              child: TextButton(
                key: ValueKey('model-revoke-terms-$id'),
                onPressed: () async {
                  await _terms.revoke(id, fingerprint!);
                  if (mounted) setState(() {});
                },
                child: Text(t.modelActionRevokeTerms),
              ),
            ),
          ),
        if (installing)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  key: ValueKey('models-progress-$id'),
                  value: _progress[id]?.fraction,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    modelInstallStageLabel(t, _progress[id]),
                    key: ValueKey('models-stage-$id'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final choices = ref.watch(languageModelChoicesProvider);
    final allowOnline = ref
        .watch(settingsProvider)
        .ttsPreferences
        .allowOnlineFallback;
    final systemVoices =
        ref.watch(systemVoiceLanguagesProvider).asData?.value ??
        const <String>[];
    final choice = choices.choiceFor(_base);
    return Scaffold(
      appBar: AppBar(title: Text(languageEndonym(_base))),
      body: ListView(
        children: [
          FutureBuilder<ModelsData>(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done &&
                  !snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(t.modelsLoadFailed, textAlign: TextAlign.center),
                );
              }
              final data = snapshot.requireData;
              final models = languageModelRows(data.models, _base);
              final piper = models.where((m) => !_isOnline(m)).toList();
              final edge = models.where(_isOnline).toList();
              final speaksSystem = systemVoices.any(
                (tag) => LanguageModelChoices.baseLanguage(tag) == _base,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(
                        _error!,
                        key: const ValueKey('models-error'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ListTile(
                    key: ValueKey('model-$_base-automatic'),
                    leading: _radio(choice == null),
                    title: Text(t.modelsAutomatic),
                    subtitle: Text(t.modelsAutomaticDesc),
                    onTap: () => ref
                        .read(languageModelChoicesProvider.notifier)
                        .clear(_base),
                  ),
                  if (speaksSystem) ...[
                    _header(t.modelsSystemSection),
                    ListTile(
                      key: ValueKey('model-$_base-system'),
                      leading: _radio(choice?.engine == 'system'),
                      title: Text(t.modelsSystemVoice),
                      onTap: () => ref
                          .read(languageModelChoicesProvider.notifier)
                          .choose(_base, TtsSelection.system),
                    ),
                  ],
                  if (piper.isNotEmpty) ...[
                    _header(t.modelsPiperSection),
                    for (final model in piper)
                      _modelTile(
                        model: model,
                        installed: data.installed.contains(model['id']),
                        usable: true,
                        choices: choices,
                        t: t,
                      ),
                  ],
                  if (edge.isNotEmpty) ...[
                    _header(t.modelsEdgeSection),
                    for (final model in edge)
                      _modelTile(
                        model: model,
                        installed: data.installed.contains(model['id']),
                        usable: allowOnline,
                        choices: choices,
                        t: t,
                      ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// The quality Rust's catalog declares for a voice (low, medium or high), as the iPhone lists it.
String? modelQualityLabel(Map<String, dynamic> model) {
  final quality = model['quality'];
  return quality is String && quality.trim().isNotEmpty ? quality.trim() : null;
}

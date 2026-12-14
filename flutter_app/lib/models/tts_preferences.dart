import 'dart:convert';

import 'tts_session_selection.dart';

bool isLowQualityPiperModel(String engine, String? modelId) {
  if (engine != 'piper' || modelId == null) return false;
  final stem = modelId.trim().toLowerCase().split('.').first;
  return stem == 'low' || stem.endsWith('-low') || stem.endsWith('_low');
}

/// Immutable provider selection captured when a conversion starts.
class TtsSelection {
  const TtsSelection({
    required this.engine,
    this.modelId,
    this.voice,
    this.session,
    this.manualModel = false,
  });
  final String engine;
  final String? modelId;
  final String? voice;
  final TtsSessionSelection? session;
  final bool manualModel;

  bool get hasManualPiperIdentity {
    final identity = session;
    return manualModel &&
        engine == 'piper' &&
        modelId?.trim().isNotEmpty == true &&
        identity?.provider == engine &&
        identity?.runtime == 'piper' &&
        identity?.modelId == modelId &&
        identity?.modelRevision?.trim().isNotEmpty == true;
  }

  bool representsSameRequest(TtsSelection other) {
    if (engine != other.engine ||
        modelId != other.modelId ||
        voice != other.voice) {
      return false;
    }
    final first = session;
    final second = other.session;
    if ((manualModel || other.manualModel) &&
        first?.modelRevision != null &&
        second?.modelRevision != null &&
        first?.modelRevision != second?.modelRevision) {
      return false;
    }
    if (first != null && second != null && first.runtime != second.runtime) {
      return false;
    }
    final options = first?.options ?? const <String, String>{};
    final otherOptions = second?.options ?? const <String, String>{};
    return options.length == otherOptions.length &&
        options.entries.every(
          (entry) => otherOptions[entry.key] == entry.value,
        );
  }

  static const automaticPiper = TtsSelection(
    engine: 'piper',
    modelId: 'piper-auto',
  );
  static const faber = TtsSelection(
    engine: 'piper',
    modelId: 'pt_BR-faber-medium',
  );
  static const edge = TtsSelection(engine: 'edge');
  static const system = TtsSelection(engine: 'system');
  String get displayName => [
    engine == 'piper'
        ? 'Piper'
        : engine == 'edge'
        ? 'Edge'
        : engine,
    modelId,
    voice,
  ].whereType<String>().join(' · ');
  Map<String, dynamic> toJson({bool includeManualModel = true}) => {
    'engine': engine,
    'model_id': modelId,
    'voice': voice,
    if (session != null) 'session': session!.toJson(),
    if (includeManualModel && manualModel) 'manual_model': true,
  };
  factory TtsSelection.fromJson(Map<String, dynamic> json) => TtsSelection(
    engine: json['engine'] as String,
    modelId: json['model_id'] as String?,
    voice: json['voice'] as String?,
    session: json['session'] == null
        ? null
        : TtsSessionSelection.fromJson(
            Map<String, dynamic>.from(json['session'] as Map),
          ),
    manualModel: json['manual_model'] == true,
  );
}

/// How the narration treats footnotes (decided and applied by the shared Rust core).
/// `inline` reads each note at its reference; `skip` leaves the notes out.
enum FootnoteNarration { inline, skip }

/// How much silence the generated speech loses (decided by the shared Rust core).
/// `off` is the default (the speech keeps its own pauses). `light` turns a pause over 600 ms into 300 ms. `medium` cuts
/// pauses over 400 ms to 200 ms; `strong` cuts pauses over 250 ms to 120 ms and treats
/// near-silence as silence. Deliberate pauses (titles, chapter ends) are never cut.
enum SilenceTrim { off, light, medium, strong }

class PunctuationNarration {
  const PunctuationNarration({
    this.quotes = true,
    this.parentheses = true,
    this.dashes = false,
    this.colons = false,
  });

  final bool quotes;
  final bool parentheses;

  /// Em/en dashes (travessão); off by default.
  final bool dashes;

  /// Colons followed by a space (dois-pontos); off by default.
  final bool colons;

  bool get isDefault => quotes && parentheses && !dashes && !colons;

  PunctuationNarration copyWith({
    bool? quotes,
    bool? parentheses,
    bool? dashes,
    bool? colons,
  }) => PunctuationNarration(
    quotes: quotes ?? this.quotes,
    parentheses: parentheses ?? this.parentheses,
    dashes: dashes ?? this.dashes,
    colons: colons ?? this.colons,
  );

  /// Only the options that differ from the Rust defaults beyond quotes/parentheses are added,
  /// so existing saved preferences and cache identities stay unchanged.
  Map<String, bool> toJson() => {
    'quotes': quotes,
    'parentheses': parentheses,
    if (dashes) 'dashes': true,
    if (colons) 'colons': true,
  };

  factory PunctuationNarration.fromJson(Object? json) => PunctuationNarration(
    quotes: json is! Map || json['quotes'] != false,
    parentheses: json is! Map || json['parentheses'] != false,
    dashes: json is Map && json['dashes'] == true,
    colons: json is Map && json['colons'] == true,
  );

  @override
  bool operator ==(Object other) =>
      other is PunctuationNarration &&
      other.quotes == quotes &&
      other.parentheses == parentheses &&
      other.dashes == dashes &&
      other.colons == colons;

  @override
  int get hashCode => Object.hash(quotes, parentheses, dashes, colons);
}

class TtsPreferences {
  /// Use supported app choices without rewriting a saved preference or job.
  TtsPreferences withSupportedPiperQuality() {
    bool isLow(TtsSelection selection) => isLowQualityPiperModel(
      selection.engine,
      selection.modelId ?? selection.session?.modelId,
    );
    final savedSecondary = secondary;
    final primaryIsLow = isLow(primary) && !primary.hasManualPiperIdentity;
    final secondaryIsLow = savedSecondary != null && isLow(savedSecondary);
    if (!primaryIsLow && !secondaryIsLow) return this;
    return TtsPreferences(
      primary: primaryIsLow ? TtsSelection.automaticPiper : primary,
      secondary: secondaryIsLow ? null : savedSecondary,
      allowOnlineFallback: allowOnlineFallback,
      policyVersion: policyVersion,
      footnoteNarration: footnoteNarration,
      silenceTrim: silenceTrim,
      punctuationNarration: punctuationNarration,
      languageVoices: languageVoices,
    );
  }

  TtsPreferences withPrimary(TtsSelection selection) => TtsPreferences(
    primary: selection,
    secondary: secondary?.representsSameRequest(selection) == true
        ? null
        : secondary,
    allowOnlineFallback: allowOnlineFallback,
    policyVersion: policyVersion,
    footnoteNarration: footnoteNarration,
    silenceTrim: silenceTrim,
    punctuationNarration: punctuationNarration,
    languageVoices: languageVoices,
  );

  TtsPreferences withFootnoteNarration(FootnoteNarration value) =>
      TtsPreferences(
        primary: primary,
        secondary: secondary,
        allowOnlineFallback: allowOnlineFallback,
        policyVersion: policyVersion,
        footnoteNarration: value,
        silenceTrim: silenceTrim,
        punctuationNarration: punctuationNarration,
        languageVoices: languageVoices,
      );

  TtsPreferences withSilenceTrim(SilenceTrim value) => TtsPreferences(
    primary: primary,
    secondary: secondary,
    allowOnlineFallback: allowOnlineFallback,
    policyVersion: policyVersion,
    footnoteNarration: footnoteNarration,
    silenceTrim: value,
    punctuationNarration: punctuationNarration,
    languageVoices: languageVoices,
  );

  /// Policy 2 continues with an installed system voice when the chosen voices
  /// fail; policy 3 continues natively but only with the chosen voices.
  bool get allowAutomaticSystemFallback => policyVersion == 2;

  TtsPreferences withAutomaticSystemFallback(bool allowed) => TtsPreferences(
    primary: primary,
    secondary: secondary,
    allowOnlineFallback: allowOnlineFallback,
    policyVersion: allowed ? 2 : 3,
    footnoteNarration: footnoteNarration,
    silenceTrim: silenceTrim,
    punctuationNarration: punctuationNarration,
    languageVoices: languageVoices,
  );

  TtsPreferences withPunctuationNarration({
    bool? quotes,
    bool? parentheses,
    bool? dashes,
    bool? colons,
  }) => TtsPreferences(
    primary: primary,
    secondary: secondary,
    allowOnlineFallback: allowOnlineFallback,
    policyVersion: policyVersion,
    footnoteNarration: footnoteNarration,
    silenceTrim: silenceTrim,
    punctuationNarration: punctuationNarration.copyWith(
      quotes: quotes,
      parentheses: parentheses,
      dashes: dashes,
      colons: colons,
    ),
    languageVoices: languageVoices,
  );

  /// The narration plan's voice for each other language of the book (base tag -> voice): a
  /// passage in that language is read with it instead of the book's main voice.
  TtsPreferences withLanguageVoices(Map<String, TtsSelection> voices) =>
      TtsPreferences(
        primary: primary,
        secondary: secondary,
        allowOnlineFallback: allowOnlineFallback,
        policyVersion: policyVersion,
        footnoteNarration: footnoteNarration,
        silenceTrim: silenceTrim,
        punctuationNarration: punctuationNarration,
        languageVoices: voices,
      );

  const TtsPreferences({
    this.primary = TtsSelection.faber,
    this.secondary,
    this.allowOnlineFallback = false,
    this.policyVersion = 1,
    this.footnoteNarration = FootnoteNarration.inline,
    this.silenceTrim = SilenceTrim.off,
    this.punctuationNarration = const PunctuationNarration(),
    this.languageVoices = const {},
  });

  /// New app preferences only; legacy jobs retain their captured strict policy.
  const TtsPreferences.appDefaults({this.primary = TtsSelection.automaticPiper})
    : secondary = TtsSelection.system,
      allowOnlineFallback = false,
      policyVersion = 2,
      footnoteNarration = FootnoteNarration.inline,
      silenceTrim = SilenceTrim.off,
      punctuationNarration = const PunctuationNarration(),
      languageVoices = const {};
  final TtsSelection primary;
  final TtsSelection? secondary;
  final bool allowOnlineFallback;
  final int policyVersion;
  final FootnoteNarration footnoteNarration;
  final SilenceTrim silenceTrim;
  final PunctuationNarration punctuationNarration;
  final Map<String, TtsSelection> languageVoices;
  Map<String, dynamic> toJson({bool includeManualModel = true}) => {
    'primary': primary.toJson(includeManualModel: includeManualModel),
    'secondary': secondary?.toJson(includeManualModel: includeManualModel),
    'allow_online_fallback': allowOnlineFallback,
    if (policyVersion != 1) 'policy_version': policyVersion,
    if (footnoteNarration != FootnoteNarration.inline)
      'footnote_narration': footnoteNarration.name,
    if (silenceTrim != SilenceTrim.off) 'silence_trim': silenceTrim.name,
    if (!punctuationNarration.isDefault)
      'punctuation_narration': punctuationNarration.toJson(),
    if (languageVoices.isNotEmpty)
      'language_voices': {
        for (final entry in languageVoices.entries)
          entry.key: entry.value.toJson(includeManualModel: includeManualModel),
      },
  };
  factory TtsPreferences.fromJson(Map<String, dynamic> json) => TtsPreferences(
    primary: TtsSelection.fromJson(
      Map<String, dynamic>.from(json['primary'] as Map),
    ),
    secondary: json['secondary'] == null
        ? null
        : TtsSelection.fromJson(
            Map<String, dynamic>.from(json['secondary'] as Map),
          ),
    allowOnlineFallback: json['allow_online_fallback'] == true,
    policyVersion: json['policy_version'] as int? ?? 1,
    footnoteNarration: json['footnote_narration'] == 'skip'
        ? FootnoteNarration.skip
        : FootnoteNarration.inline,
    silenceTrim: SilenceTrim.values.firstWhere(
      (level) => level.name == json['silence_trim'],
      orElse: () => SilenceTrim.off,
    ),
    punctuationNarration: PunctuationNarration.fromJson(
      json['punctuation_narration'],
    ),
    languageVoices: {
      if (json['language_voices'] is Map)
        for (final entry in (json['language_voices'] as Map).entries)
          if (entry.value is Map)
            '${entry.key}': TtsSelection.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            ),
    },
  );
  String optionsJson({
    String? modelsRoot,
    String? language,
    bool clearCache = false,
    bool forceReprocess = false,
  }) => jsonEncode({
    if (primary.session != null || secondary?.session != null)
      'contract_version': 2,
    'tts_preferences': toJson(includeManualModel: false),
    'models_root': ?modelsRoot,
    'language': ?language,
    if (clearCache) 'clear_cache': true,
    if (forceReprocess) 'force_reprocess': true,
  });
}

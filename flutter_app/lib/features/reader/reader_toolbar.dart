import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/reader_listening_position.dart';
import '../../models/tts_preferences.dart';
import '../../state/providers.dart';
import 'reader_narration_menu.dart';

/// The top bar of every reader (EPUB and PDF): back, title, the tools of the Apple
/// reader in its order, then the overflow menu. One widget, so the formats cannot drift.
class ReaderToolbar extends ConsumerWidget {
  const ReaderToolbar({
    super.key,
    required this.title,
    required this.background,
    required this.foreground,
    required this.onBack,
    required this.onTool,
    this.bookId,
    this.applies = _everyTool,
    this.onNarrationChanged,
    this.currentSentence,
  });

  final String title;
  final String? bookId;
  final Color background;
  final Color foreground;
  final VoidCallback onBack;

  /// Runs a tool other than voice models, which the bar opens itself.
  final void Function(ReaderTool tool) onTool;

  /// Whether the tool can act in the open book (Listen needs a way to start listening).
  final bool Function(ReaderTool tool) applies;

  final Future<void> Function(
    TtsSelection selection,
    ReaderListeningPosition? sentence,
  )?
  onNarrationChanged;
  final Future<ReaderListeningPosition?> Function()? currentSentence;

  static bool _everyTool(ReaderTool _) => true;

  static const _icons = {
    ReaderTool.appearance: Icons.text_format,
    ReaderTool.contents: Icons.list,
    ReaderTool.search: Icons.search,
    ReaderTool.footnotes: Icons.notes,
    ReaderTool.listen: Icons.play_arrow,
    ReaderTool.voiceModels: Icons.record_voice_over,
  };

  static String _label(AppLocalizations t, ReaderTool tool) => switch (tool) {
    ReaderTool.appearance => t.readerAppearance,
    ReaderTool.contents => t.tableOfContents,
    ReaderTool.search => t.searchInBook,
    ReaderTool.footnotes => t.readerFootnotes,
    ReaderTool.listen => t.play,
    ReaderTool.voiceModels => t.readerVoiceModels,
  };

  /// Tablet Android, Linux and Windows show every tool in the bar; a phone keeps the
  /// recent tool beside More.
  static bool showsEveryTool(BuildContext context) {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.linux || TargetPlatform.windows => true,
      TargetPlatform.android => MediaQuery.sizeOf(context).shortestSide >= 600,
      _ => false,
    };
  }

  /// The tools shown as bar buttons for [barWidth]; the rest go to More.
  List<ReaderTool> barTools(
    BuildContext context,
    WidgetRef ref,
    double barWidth,
  ) {
    final recent = ref.watch(readerRecentToolProvider);
    if (!showsEveryTool(context)) {
      return [applies(recent) ? recent : ReaderTool.appearance];
    }
    const button = 48.0, back = 48.0, more = 48.0, titleMin = 120.0;
    final fit = ((barWidth - back - more - titleMin) / button).floor();
    final applicable = [
      for (final tool in ReaderTool.values)
        if (applies(tool)) tool,
    ];
    return applicable.take(fit.clamp(0, applicable.length)).toList();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context)!;
    final everyTool = showsEveryTool(context);
    return Container(
      color: background,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, bar) {
            final shown = barTools(context, ref, bar.maxWidth);
            return Row(
              children: [
                BackButton(color: foreground, onPressed: onBack),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: foreground,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                ReaderNarrationMenu(
                  bookId: bookId,
                  onChanged: onNarrationChanged,
                  currentSentence: currentSentence,
                  toolbarBuilder: (openVoicePicker) {
                    void run(ReaderTool tool) => tool == ReaderTool.voiceModels
                        ? openVoicePicker()
                        : onTool(tool);
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final tool in shown)
                          IconButton(
                            key: ValueKey(
                              everyTool
                                  ? 'reader-tool-${tool.name}'
                                  : 'reader-recent-tool',
                            ),
                            icon: Icon(_icons[tool], color: foreground),
                            tooltip: _label(t, tool),
                            onPressed: () => run(tool),
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                          ),
                        ReaderToolsMenu(
                          color: foreground,
                          entries: [
                            for (final tool in ReaderTool.values)
                              if (!(everyTool && shown.contains(tool)) &&
                                  applies(tool))
                                ReaderMenuEntry(
                                  icon: _icons[tool]!,
                                  label: _label(t, tool),
                                  tool: tool,
                                  onSelected: () => run(tool),
                                ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../conversion/desktop_embedded_converter.dart'
    show desktopBookStructure;
import '../conversion/manual_conversion_inputs.dart';

/// Loads the "number title" label of each chapter of the book at a path, in source order.
typedef ChapterLabelsLoader = Future<List<String>> Function(String path);

/// Every native platform reads Rust's `converter_session_structure_json`, whose `index` is the
/// chapter's own index (`2.1` for a nested chapter), the one Rust's range selectors use
/// (SHARED-F9: Android used to get an empty list and a disabled picker).
final chapterLabelsLoaderProvider = Provider<ChapterLabelsLoader>(
  (ref) => chapterLabelsLoader(),
);

/// [structure] reads the chapter list at a path; it is injectable for tests.
ChapterLabelsLoader chapterLabelsLoader({
  Future<Map<String, dynamic>> Function(String path)? structure,
  bool? native,
}) {
  if (!(native ?? !kIsWeb)) return (_) async => const [];
  final read = structure ?? desktopBookStructure;
  return (path) async {
    final book = await read(path);
    final chapters = (book['chapters'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    return chapterRangeLabels(chapters);
  };
}

/// "index title" for each Rust chapter entry; an entry without an index uses its 1-based
/// position.
List<String> chapterRangeLabels(List<Map> chapters) => [
  for (final (position, chapter) in chapters.indexed)
    () {
      final index = '${chapter['index'] ?? ''}'.trim();
      final name = '${chapter['name'] ?? ''}'.trim();
      return '${index.isEmpty ? position + 1 : index} $name'.trim();
    }(),
];

/// The picker's reading of the 1-based book-numbered range text into internal zero-based
/// positions: empty text is every chapter; text that names no chapter of the book is a range
/// without bounds. [chaptersOrCount] may be the book's formatted chapter labels or a chapter count.
({bool all, int? from, int? to}) chapterRangeFromText(
  String text,
  Object chaptersOrCount,
) {
  if (text.trim().isEmpty) return (all: true, from: null, to: null);
  final labels = chaptersOrCount is List<String> ? chaptersOrCount : null;
  final count = labels?.length ?? (chaptersOrCount as int);
  final range = parseChapterRange(text, chapterLabels: labels);
  final from = range.start;
  final to = range.end ?? from;
  if (range.error != null || from == null || to == null || to >= count) {
    return (all: false, from: null, to: null);
  }
  return (all: false, from: from, to: to);
}

/// The 1-based book-numbered range text for internal zero-based positions [from]..[to].
String chapterRangeText(int from, int to, [List<String>? chapterLabels]) =>
    formatBookChapterRange(from, to, chapterLabels: chapterLabels);

/// A print-dialog style chapter choice: "All chapters" or a "From"/"To" range of the chosen
/// book's chapters. It reads and writes [controller], the range field's own text, so the two
/// always agree. Disabled while [chapterLabels] is null or empty (no book yet).
class ChapterRangePicker extends StatelessWidget {
  const ChapterRangePicker({
    super.key,
    required this.controller,
    required this.chapterLabels,
  });

  final TextEditingController controller;
  final List<String>? chapterLabels;

  void _write(String text) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final labels = chapterLabels ?? const <String>[];
    final enabled = labels.isNotEmpty;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final range = chapterRangeFromText(controller.text, labels);
        final from = range.from;
        final to = range.to;
        final rangeEnabled = enabled && !range.all;
        Widget list({
          required String key,
          required String label,
          required String semantics,
          required int? value,
          required ValueChanged<int> onChanged,
          bool Function(int position)? allowed,
        }) => Semantics(
          key: ValueKey(key),
          container: true,
          label: semantics,
          child: InputDecorator(
            isEmpty: value == null,
            decoration: InputDecoration(labelText: label),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                isExpanded: true,
                isDense: true,
                value: value,
                items: [
                  for (final (position, text) in labels.indexed)
                    DropdownMenuItem(
                      value: position,
                      enabled: allowed?.call(position) ?? true,
                      child: Text(text, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: rangeEnabled
                    ? (position) {
                        if (position != null) onChanged(position);
                      }
                    : null,
              ),
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 12),
            Text(
              t.convertChapterPicker,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: true,
                  label: Text(t.convertChapterPickerAll),
                ),
                ButtonSegment(
                  value: false,
                  label: Text(t.convertChapterPickerRange),
                ),
              ],
              selected: {range.all},
              onSelectionChanged: enabled
                  ? (selection) => _write(
                      selection.first
                          ? ''
                          : chapterRangeText(0, labels.length - 1, labels),
                    )
                  : null,
            ),
            if (!enabled)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(t.convertChapterPickerNoBook),
              ),
            if (rangeEnabled) ...[
              const SizedBox(height: 8),
              list(
                key: 'chapter-range-from',
                label: t.convertChapterPickerFrom,
                semantics: t.convertChapterPickerFromA11y,
                value: from,
                onChanged: (position) => _write(
                  chapterRangeText(
                    position,
                    math.max(position, to ?? position),
                    labels,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              list(
                key: 'chapter-range-to',
                label: t.convertChapterPickerTo,
                semantics: t.convertChapterPickerToA11y,
                value: to,
                allowed: (position) => from == null || position >= from,
                onChanged: (position) => _write(
                  chapterRangeText(
                    math.min(from ?? position, position),
                    position,
                    labels,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

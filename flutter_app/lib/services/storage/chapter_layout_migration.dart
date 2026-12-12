import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/book_language_corrections.dart';
import '../../models/ebook_fulltext.dart';
import '../../features/reader/chapter_layout_map.dart';

/// Moves what a reader saved for one book to the one-chapter-per-file layout.
/// Nothing is deleted: audio of a split chapter stays on disk and its old record
/// in the backup, and the new chapters wait until they are played or converted.
class ChapterLayoutMigration {
  ChapterLayoutMigration(this._prefs);

  final SharedPreferences _prefs;

  static const _bookmarks = 'bookmarks.v1';

  static String backupKey(String bookId) => 'chapterLayout:$bookId:backup';
  static String doneKey(String bookId) => 'chapterLayout:$bookId:done';

  /// False when [perFile] is not an exact split of [folded]; nothing changes.
  Future<bool> run(
    String bookId, {
    required List<FulltextChapter> folded,
    required List<FulltextChapter> perFile,
  }) async {
    if (_prefs.getBool(doneKey(bookId)) ?? false) return true;
    final map = ChapterLayoutMap.between(folded, perFile);
    if (map == null) return false;

    // Always translate from the originals, so a run interrupted half way
    // cannot move a value twice.
    var raw = _prefs.getString(backupKey(bookId));
    if (raw == null) {
      raw = jsonEncode(_originals(bookId));
      await _prefs.setString(backupKey(bookId), raw);
    }
    final saved = jsonDecode(raw) as Map<String, dynamic>;

    await _moveReadingPosition(bookId, saved, map);
    await _moveBookmarks(bookId, saved, map, folded, perFile);
    await _moveCorrections(bookId, saved, map);
    await _moveListeningPosition(bookId, saved, map);
    await _moveConversions(saved, map, perFile);
    await _prefs.setBool(doneKey(bookId), true);
    return true;
  }

  Map<String, dynamic> _originals(String bookId) => {
    'readPos_ch': _prefs.getInt('readPos_ch_$bookId'),
    'readPos_sourceChapter': _prefs.getInt('readPos_sourceChapter_$bookId'),
    'readPos_offset': _prefs.getInt('readPos_offset_$bookId'),
    'bookmarks': [
      for (final entry in _list(_prefs.getString(_bookmarks)))
        if (entry['bookId'] == bookId) entry,
    ],
    'corrections': _corrections()[bookId],
    'listeningChapter': _prefs.getInt('resume:book:$bookId:chapter'),
    'conversions': {
      for (final key in _prefs.getKeys())
        if (key.startsWith('local-conversion.v1:$bookId:'))
          key: _prefs.getString(key),
    },
  };

  List<Map<String, dynamic>> _list(String? raw) =>
      raw == null ? [] : (jsonDecode(raw) as List).cast<Map<String, dynamic>>();

  Map<String, dynamic> _corrections() => Map<String, dynamic>.from(
    jsonDecode(_prefs.getString(BookLanguageCorrections.preferenceKey) ?? '{}')
        as Map,
  );

  Future<void> _moveReadingPosition(
    String bookId,
    Map<String, dynamic> saved,
    ChapterLayoutMap map,
  ) async {
    final chapter = saved['readPos_ch'] as int?;
    final source = saved['readPos_sourceChapter'] as int?;
    ChapterPosition? exact;
    if (source != null) {
      exact = map.locate(source, saved['readPos_offset'] as int? ?? 0);
      await _prefs.setInt('readPos_sourceChapter_$bookId', exact.chapter);
      await _prefs.setInt('readPos_offset_$bookId', exact.offset);
    }
    if (chapter != null) {
      // The reader must open the file that holds the saved offset.
      await _prefs.setInt(
        'readPos_ch_$bookId',
        chapter == source ? exact!.chapter : map.locate(chapter, 0).chapter,
      );
    }
  }

  Future<void> _moveBookmarks(
    String bookId,
    Map<String, dynamic> saved,
    ChapterLayoutMap map,
    List<FulltextChapter> folded,
    List<FulltextChapter> perFile,
  ) async {
    final originals = (saved['bookmarks'] as List).cast<Map<String, dynamic>>();
    if (originals.isEmpty) return;
    final moved = [
      for (final entry in originals)
        if ((entry['selectedText'] as String? ?? '').isEmpty)
          _movedBookmark(entry, map)
        else
          ..._movedHighlight(entry, map, folded, perFile),
    ];
    await _prefs.setString(
      _bookmarks,
      jsonEncode([
        for (final entry in _list(_prefs.getString(_bookmarks)))
          if (entry['bookId'] != bookId) entry,
        ...moved,
      ]),
    );
  }

  /// A plain bookmark stores the list position and a scalar offset.
  Map<String, dynamic> _movedBookmark(
    Map<String, dynamic> entry,
    ChapterLayoutMap map,
  ) {
    final at = map.locate(
      entry['chapterIndex'] as int,
      entry['startChar'] as int? ?? 0,
    );
    return {...entry, 'chapterIndex': at.chapter, 'startChar': at.offset};
  }

  /// A highlight stores [FulltextChapter.index] and UTF-16 offsets. Several
  /// chapters can share an index, so the selected text picks the chapter. A
  /// highlight that cannot be placed with certainty is kept as it is.
  List<Map<String, dynamic>> _movedHighlight(
    Map<String, dynamic> entry,
    ChapterLayoutMap map,
    List<FulltextChapter> folded,
    List<FulltextChapter> perFile,
  ) {
    final start = entry['startChar'] as int? ?? 0;
    final end = entry['endChar'] as int? ?? 0;
    final matches = [
      for (final (position, chapter) in folded.indexed)
        if (chapter.index == entry['chapterIndex'] &&
            start >= 0 &&
            start < end &&
            end <= chapter.text.length &&
            chapter.text.substring(start, end) == entry['selectedText'])
          position,
    ];
    if (matches.length != 1) return [entry];
    final text = folded[matches.single].text;
    final ranges = map.locateRange(
      matches.single,
      text.substring(0, start).runes.length,
      text.substring(0, end).runes.length,
    );
    if (ranges.isEmpty) return [entry];
    return [
      for (final (part, range) in ranges.indexed)
        () {
          final chapter = perFile[range.chapter];
          final runes = chapter.text.runes.toList();
          final before = String.fromCharCodes(runes, 0, range.start);
          final selected = String.fromCharCodes(runes, range.start, range.end);
          return {
            ...entry,
            if (part > 0) 'id': '${entry['id']}-$part',
            'chapterIndex': chapter.index,
            'startChar': before.length,
            'endChar': before.length + selected.length,
            'selectedText': selected,
          };
        }(),
    ];
  }

  /// Corrections store the list position and scalar offsets.
  Future<void> _moveCorrections(
    String bookId,
    Map<String, dynamic> saved,
    ChapterLayoutMap map,
  ) async {
    final original = saved['corrections'] as Map<String, dynamic>?;
    if (original == null) return;
    final all = _corrections();
    all[bookId] = {
      ...original,
      'passages': _movedPassages(original['passages'], map),
    };
    await _prefs.setString(
      BookLanguageCorrections.preferenceKey,
      jsonEncode(all),
    );
  }

  List<Map<String, dynamic>> _movedPassages(
    Object? passages,
    ChapterLayoutMap map,
  ) => [
    for (final passage
        in (passages as List? ?? const []).cast<Map<String, dynamic>>())
      for (final range in map.locateRange(
        passage['chapter_index'] as int,
        passage['start'] as int,
        passage['end'] as int,
      ))
        {
          ...passage,
          'chapter_index': range.chapter,
          'start': range.start,
          'end': range.end,
        },
  ];

  /// Seconds only mean something in the same audio. A split chapter restarts
  /// at the file that holds the saved text position, or at its first file.
  Future<void> _moveListeningPosition(
    String bookId,
    Map<String, dynamic> saved,
    ChapterLayoutMap map,
  ) async {
    final chapter = saved['listeningChapter'] as int?;
    if (chapter == null) return;
    final files = map.filesOf(chapter);
    if (files.isEmpty) return;
    var file = files.first;
    if (files.length > 1) {
      if (saved['readPos_sourceChapter'] == chapter) {
        file = map
            .locate(chapter, saved['readPos_offset'] as int? ?? 0)
            .chapter;
      }
      await _prefs.setDouble('resume:book:$bookId:position', 0);
    }
    await _prefs.setInt('resume:book:$bookId:chapter', file);
  }

  Future<void> _moveConversions(
    Map<String, dynamic> saved,
    ChapterLayoutMap map,
    List<FulltextChapter> perFile,
  ) async {
    final conversions = saved['conversions'] as Map<String, dynamic>;
    for (final MapEntry(:key, :value) in conversions.entries) {
      final Map<String, dynamic> job;
      try {
        job = jsonDecode(value as String) as Map<String, dynamic>;
        await _prefs.setString(key, jsonEncode(_movedJob(job, map, perFile)));
      } on FormatException {
        // A damaged record stays as it is, as the job store expects.
      }
    }
  }

  Map<String, dynamic> _movedJob(
    Map<String, dynamic> job,
    ChapterLayoutMap map,
    List<FulltextChapter> perFile,
  ) {
    final chapters = <Map<String, dynamic>>[];
    var waiting = false;
    for (final chapter
        in (job['chapters'] as List).cast<Map<String, dynamic>>()) {
      final files = map.filesOf(chapter['index'] as int);
      if (files.length == 1) {
        chapters.add({...chapter, 'index': files.single});
        continue;
      }
      for (final file in files) {
        // Conversion jobs never list a chapter without text.
        if (perFile[file].text.trim().isEmpty) continue;
        waiting = true;
        chapters.add({
          'index': file,
          'name': perFile[file].name ?? '',
          'status': 'pending',
          'textOffset': 0,
        });
      }
    }
    final kept = {for (final chapter in chapters) chapter['outputPath']};
    final current = job['currentChapterIndex'] as int?;
    final options = job['conversionOptionsJson'] as String?;
    return {
      ...job,
      'chapters': chapters,
      if (waiting && job['status'] == 'completed') 'status': 'pending',
      'completedOutputs': [
        for (final path in job['completedOutputs'] as List? ?? const [])
          if (kept.contains(path)) path,
      ],
      if (current != null)
        'currentChapterIndex': map.filesOf(current).firstOrNull ?? current,
      if (options != null) 'conversionOptionsJson': _movedOptions(options, map),
    };
  }

  /// A job keeps its own copy of the language corrections.
  String _movedOptions(String raw, ChapterLayoutMap map) {
    final options = jsonDecode(raw) as Map<String, dynamic>;
    if (options['language_overrides'] == null) return raw;
    return jsonEncode({
      ...options,
      'language_overrides': _movedPassages(options['language_overrides'], map),
    });
  }
}

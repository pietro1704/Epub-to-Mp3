import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/book_entity.dart';
import 'cover_search.dart';
import 'storage/library_store.dart';

/// Opens the "Change cover" chooser. Returns true when the cover of [book] changed.
Future<bool> showCoverChooser(
  BuildContext context,
  LibraryStore store,
  BookEntity book, {
  CoverSearchCall? call,
}) async {
  final changed = await showDialog<bool>(
    context: context,
    builder: (_) => CoverChooserDialog(store: store, book: book, call: call),
  );
  return changed ?? false;
}

class CoverChooserDialog extends StatefulWidget {
  const CoverChooserDialog({
    super.key,
    required this.store,
    required this.book,
    this.call,
  });
  final LibraryStore store;
  final BookEntity book;
  final CoverSearchCall? call;

  @override
  State<CoverChooserDialog> createState() => _CoverChooserDialogState();
}

class _CoverChooserDialogState extends State<CoverChooserDialog> {
  late final _model = CoverChooserModel(book: widget.book, call: widget.call);
  final _search = TextEditingController();
  String? _shownQuery;

  @override
  void initState() {
    super.initState();
    _model.addListener(_update);
    _model.start();
  }

  @override
  void dispose() {
    _model.dispose();
    _search.dispose();
    super.dispose();
  }

  void _update() {
    // Only a new search rewrites the field, so typing is not overwritten by results.
    if (_shownQuery != _model.query) {
      _shownQuery = _model.query;
      _search.text = _model.query;
    }
    setState(() {});
  }

  Future<void> _chooseImage() async {
    final path = (await FilePicker.pickFiles(type: FileType.image))
        .map((file) => file.path)
        .nonNulls
        .firstOrNull;
    if (path != null && mounted) await _model.chooseImage(path);
  }

  Future<void> _apply() async {
    final image = await _model.apply();
    if (image == null || !mounted) return;
    widget.store.setChosenCover(widget.book.id, base64Encode(image));
    Navigator.pop(context, true);
  }

  void _restore() {
    widget.store.setChosenCover(widget.book.id, null);
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final message = switch (_model.message) {
      CoverMessage.failed => t.coverFailed,
      CoverMessage.searching => t.coverSearching,
      CoverMessage.offline => t.coverOffline,
      CoverMessage.unavailable => t.coverUnavailable,
      CoverMessage.empty => t.coverEmpty,
      null => null,
    };
    return Dialog(
      key: const ValueKey('cover.chooser'),
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(t.coverTitle, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('cover.search'),
                controller: _search,
                textInputAction: TextInputAction.search,
                onSubmitted: _model.search,
                decoration: InputDecoration(
                  labelText: t.coverSearchHint,
                  prefixIcon: const Icon(Icons.search),
                ),
              ),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(message, textAlign: TextAlign.center),
                  ),
                ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 160,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 0.5,
                  ),
                  itemCount: _model.candidates.length,
                  itemBuilder: (context, i) => _tile(context, t, i),
                ),
              ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    key: const ValueKey('cover.chooseImage'),
                    onPressed: _chooseImage,
                    child: Text(t.coverChooseImage),
                  ),
                  TextButton(
                    key: const ValueKey('cover.restore'),
                    onPressed: widget.book.chosenCoverBase64 == null
                        ? null
                        : _restore,
                    child: Text(t.coverRestore),
                  ),
                  TextButton(
                    key: const ValueKey('cover.cancel'),
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(t.cancel),
                  ),
                  FilledButton(
                    key: const ValueKey('cover.use'),
                    onPressed: _model.canApply ? _apply : null,
                    child: Text(t.coverUse),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, AppLocalizations t, int index) {
    final candidate = _model.candidates[index];
    final selected = candidate.id == _model.selectedId;
    final badge = candidate.id == _model.recommendedId
        ? t.coverRecommended
        : null;
    final source = switch (candidate.source) {
      'openLibrary' => 'Open Library',
      'googleBooks' => 'Google Books',
      'itunes' => 'Apple Books',
      CoverCandidate.fileId => t.coverYourImage,
      _ => t.coverFromBook,
    };
    final image = _model.thumbnails[candidate.id];
    return Semantics(
      label: [
        candidate.title,
        candidate.author,
        source,
        ?badge,
      ].where((part) => part.isNotEmpty).join(', '),
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey('cover.result.$index'),
        onTap: () => _model.select(candidate.id),
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(
                      width: 3,
                      color: selected
                          ? Theme.of(context).colorScheme.primary
                          : Colors.transparent,
                    ),
                  ),
                  child: image == null
                      ? const Icon(Icons.image_outlined)
                      : Image.memory(image, fit: BoxFit.contain),
                ),
              ),
              Text(
                [?badge, source].join('\n'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

part of 'library_screen.dart';

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.menu_book_outlined, size: 80, color: cs.secondary),
              const SizedBox(height: 24),
              Text(
                t.libraryEmpty,
                style: tt.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                t.libraryEmptyDesc,
                textAlign: TextAlign.center,
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add),
                label: Text(t.addBook),
              ),
              const SizedBox(height: 16),
              Text(
                t.drmFootnote,
                textAlign: TextAlign.center,
                style: tt.bodySmall?.copyWith(color: cs.outline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookGrid extends StatelessWidget {
  const _BookGrid({
    required this.books,
    required this.onTap,
    required this.onLongPress,
    this.requestedColumns,
  });
  final int? requestedColumns;
  final List<BookEntity> books;
  final ValueChanged<BookEntity> onTap;
  final ValueChanged<BookEntity> onLongPress;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= 0) return const SizedBox.shrink();
        final columns = libraryColumnCount(
          constraints.maxWidth,
          requested: requestedColumns,
        );
        final tileWidth =
            (constraints.maxWidth - 32 - (columns - 1) * 16) / columns;
        final textTheme = Theme.of(context).textTheme;
        double labelHeight(String text, TextStyle? style) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final height = painter.height;
          painter.dispose();
          return height;
        }

        // Reserve two title lines and one author line below a 2:3 cover.
        final tileHeight =
            (tileWidth - 8) * 1.5 +
            labelHeight('Ag\nAg', textTheme.labelLarge) +
            labelHeight('Ag', textTheme.bodySmall) +
            labelHeight('Ag\nAg\nAg\nAg', textTheme.labelSmall) +
            24;
        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            mainAxisExtent: tileHeight,
          ),
          itemCount: books.length,
          itemBuilder: (context, i) {
            final book = books[i];
            return Consumer(
              builder: (context, ref, _) => LibraryBookTile(
                facts: ref.watch(libraryBookFactsProvider(book)).value,
                book: book,
                onTap: () => onTap(book),
                onLongPress: () => onLongPress(book),
              ),
            );
          },
        );
      },
    );
  }
}

class LibraryBookTile extends StatelessWidget {
  const LibraryBookTile({
    super.key,
    required this.book,
    required this.onTap,
    required this.onLongPress,
    this.facts,
  });
  final LibraryBookFacts? facts;
  final BookEntity book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: book.resolvedTitle,
      button: true,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          onSecondaryTap: onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: ExcludeSemantics(child: _cover(cs))),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.resolvedTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    if (book.author != null)
                      Text(
                        book.author!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (facts != null) _FactsLines(facts: facts!),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cover(ColorScheme cs) {
    // A cover Flutter cannot draw (an SVG file, a corrupt picture) falls back to the
    // placeholder instead of leaving a blank card.
    if (book.displayCoverBase64 != null) {
      final bytes = CoverDecoder.decode(book.displayCoverBase64);
      if (bytes != null) {
        return CoverImage(
          bytes,
          errorBuilder: (_, _, _) => _placeholderCover(cs),
        );
      }
    }
    return _placeholderCover(cs);
  }

  Widget _placeholderCover(ColorScheme cs) {
    final isPdf = book.filePath.toLowerCase().endsWith('.pdf');
    final placeholder = Container(
      color: cs.primaryContainer,
      child: Center(
        child: Icon(
          isPdf ? Icons.picture_as_pdf : Icons.book,
          size: 48,
          color: cs.onPrimaryContainer,
        ),
      ),
    );
    final fileName = book.filePath.split(RegExp(r'[\\/]')).last;
    return FutureBuilder<FilenameCover?>(
      future: FilenameCoverResolver.instance.resolve(fileName),
      builder: (context, snapshot) {
        final cover = snapshot.data;
        if (cover == null) return placeholder;
        return Container(
          color: cover.background,
          padding: const EdgeInsets.all(8),
          alignment: Alignment.center,
          child: Text(
            cover.label,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
          ),
        );
      },
    );
  }
}

/// Format, size, progress, audio state and date, as small lines under the author.
class _FactsLines extends StatelessWidget {
  const _FactsLines({required this.facts});
  final LibraryBookFacts facts;

  /// "12 min" or "1 h 5 min", written the same way in every supported language.
  static String _duration(double seconds) {
    final minutes = (seconds / 60).round().clamp(1, 1 << 30);
    return minutes >= 60
        ? '${minutes ~/ 60} h ${minutes % 60} min'
        : '$minutes min';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final count = facts.unitCount;
    final language = facts.languageCode;
    final size = count == null
        ? null
        : facts.isPdf
        ? t.libraryMetaPages(count)
        : t.libraryMetaChapters(count);
    final percent = facts.progressPercent;
    final audioState = switch (facts.audioState) {
      LibraryAudioState.notConverted => t.libraryMetaAudioNone,
      LibraryAudioState.partial => t.libraryMetaAudioPartial(
        facts.audioDone,
        facts.audioTotal,
      ),
      LibraryAudioState.complete => t.libraryMetaAudioComplete,
    };
    final seconds = facts.audioSeconds;
    final audio = [
      audioState,
      if (facts.audioState != LibraryAudioState.notConverted &&
          seconds != null &&
          seconds >= 1)
        _duration(seconds),
    ].join(' · ');
    String? day(DateTime? value) => value == null
        ? null
        : MaterialLocalizations.of(context).formatCompactDate(value);
    final added = day(facts.addedAt);
    final lastRead = day(facts.lastReadAt);
    final lines = <String>[
      [
        facts.format,
        ?size,
        if (language != null && language.isNotEmpty)
          libraryLanguageName(
            language,
            Localizations.localeOf(context).languageCode,
          ),
      ].join(' · '),
      if (percent != null && count != null)
        facts.isPdf
            ? t.libraryMetaPageProgress(percent, facts.position!, count)
            : t.libraryMetaProgress(percent, facts.position!, count),
      audio,
      if (added != null) t.libraryMetaAdded(added),
      if (lastRead != null) t.libraryMetaLastRead(lastRead),
    ];
    return Column(
      key: const ValueKey('library-book-facts'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Text(
            line,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
      ],
    );
  }
}

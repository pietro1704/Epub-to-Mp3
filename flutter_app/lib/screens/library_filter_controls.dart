part of 'library_screen.dart';

class LibraryFilterControls extends StatefulWidget {
  const LibraryFilterControls({
    super.key,
    required this.searchQuery,
    required this.selectedTag,
    required this.allTags,
    required this.onSearchChanged,
    required this.onTagChanged,
  });

  final String searchQuery;
  final String? selectedTag;
  final Iterable<String> allTags;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String?> onTagChanged;

  @override
  State<LibraryFilterControls> createState() => _LibraryFilterControlsState();
}

class _LibraryFilterControlsState extends State<LibraryFilterControls> {
  late final _search = TextEditingController(text: widget.searchQuery);

  @override
  void didUpdateWidget(covariant LibraryFilterControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchQuery != widget.searchQuery &&
        _search.text != widget.searchQuery) {
      _search.value = TextEditingValue(
        text: widget.searchQuery,
        selection: TextSelection.collapsed(offset: widget.searchQuery.length),
      );
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Search bar
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: SearchBar(
            controller: _search,
            hintText: t.searchLibrary,
            leading: const Icon(Icons.search),
            trailing: widget.searchQuery.isNotEmpty
                ? [
                    IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _search.clear();
                        widget.onSearchChanged('');
                      },
                    ),
                  ]
                : null,
            onChanged: (v) => widget.onSearchChanged(v),
          ),
        ),
        // Tag filter chips
        if (widget.allTags.isNotEmpty)
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(t.allFilter),
                    selected: widget.selectedTag == null,
                    onSelected: (_) => widget.onTagChanged(null),
                  ),
                ),
                for (final tag in widget.allTags)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(tag),
                      selected: widget.selectedTag == tag,
                      onSelected: (_) => widget.onTagChanged(
                        widget.selectedTag == tag ? null : tag,
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

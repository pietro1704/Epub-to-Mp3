import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design_system/app_theme.dart';
import '../l10n/app_localizations.dart';
import '../state/providers.dart';
import '../features/playback/mini_player_bar.dart';
import '../features/reader/reader_theme_colors.dart';
import '../features/library/library_screen.dart';
import '../features/reader/reader_tab.dart';
import '../features/settings/desktop_backup_settings.dart';
import '../features/settings/settings_screen.dart';
import '../features/conversion/convert_screen.dart';
import '../features/conversion/jobs_list_screen.dart';

/// Owns compact/expanded navigation and the reader's complete chrome.
class RootScreen extends ConsumerWidget {
  const RootScreen({super.key});

  static const destinations = [
    AppDestination.library,
    AppDestination.settings,
    AppDestination.conversion,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context)!;
    final destination = ref.watch(appDestinationProvider);
    final book = ref.watch(currentlyReadingBookIdProvider);
    final reader = destination == AppDestination.reader && book != null;
    final chromeVisible = !reader || ref.watch(readerChromeVisibleProvider);
    final readerSettings = reader
        ? ref.watch(appliedReaderSettingsProvider(book))
        : null;
    final readerBackground = readerSettings == null
        ? null
        : ReaderThemeColors.background(
            readerSettings.readerTheme,
            custom: readerSettings.readerCustomColors,
          );
    ref.watch(playbackResumePersistenceProvider);
    ref.watch(playbackRecencyProvider);
    ref.watch(backgroundPacingProvider);
    if (defaultTargetPlatform == TargetPlatform.android) {
      ref.watch(androidAutoBackupProvider);
    }
    final selected = destinations.indexOf(destination);
    final labels = [t.libraryTitle, t.navSettings, t.convertTitle];
    const icons = [
      Icons.library_books_outlined,
      Icons.settings_outlined,
      Icons.auto_fix_high_outlined,
    ];
    // Material 3 marks the selected destination with the filled icon.
    const selectedIcons = [
      Icons.library_books,
      Icons.settings,
      Icons.auto_fix_high,
    ];
    final shellIndex = selected < 0 ? 2 : selected;

    void select(int index) {
      ref.read(appDestinationProvider.notifier).state = destinations[index];
    }

    final content = Column(
      children: [
        Expanded(
          child: IndexedStack(
            index: reader
                ? 3
                : destination == AppDestination.history
                ? 4
                : shellIndex,
            children: [
              const LibraryScreen(),
              const SettingsScreen(),
              const ConvertScreen(),
              if (book != null) const ReaderTab() else const SizedBox.shrink(),
              const JobsListScreen(),
            ],
          ),
        ),
        // Hidden with the reader chrome, but its space stays reserved so the
        // page area never moves or resizes.
        // The reserved space shows the page colour, not the scaffold.
        ColoredBox(
          color: chromeVisible
              ? Colors.transparent
              : readerBackground ?? Colors.transparent,
          child: Visibility(
            visible: chromeVisible,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: const MiniPlayerBar(),
          ),
        ),
      ],
    );

    return PopScope(
      canPop: !reader && destination != AppDestination.history,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          ref.read(appDestinationProvider.notifier).state = reader
              ? AppDestination.library
              : AppDestination.conversion;
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final expanded = constraints.maxWidth >= AppTheme.expandedWidth;
          return Scaffold(
            body: Row(
              children: [
                if (expanded && !reader)
                  NavigationRail(
                    key: const ValueKey('tablet-navigation'),
                    extended: constraints.maxWidth >= 1000,
                    selectedIndex: shellIndex,
                    onDestinationSelected: select,
                    labelType: constraints.maxWidth >= 1000
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    destinations: [
                      for (var i = 0; i < labels.length; i++)
                        NavigationRailDestination(
                          icon: Icon(icons[i]),
                          selectedIcon: Icon(selectedIcons[i]),
                          label: Text(labels[i]),
                        ),
                    ],
                  ),
                Expanded(child: content),
              ],
            ),
            bottomNavigationBar: expanded || reader
                ? null
                // Android presents the iPhone tab bar as the Material 3 navigation bar.
                : NavigationBar(
                    key: const ValueKey('phone-navigation'),
                    selectedIndex: shellIndex,
                    onDestinationSelected: select,
                    destinations: [
                      for (var i = 0; i < labels.length; i++)
                        NavigationDestination(
                          icon: Icon(icons[i]),
                          selectedIcon: Icon(selectedIcons[i]),
                          label: labels[i],
                        ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}

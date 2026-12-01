import 'package:flutter/material.dart';

class PlayerAdaptiveLayout extends StatelessWidget {
  const PlayerAdaptiveLayout({
    super.key,
    required this.header,
    required this.artwork,
    required this.controls,
    this.landscapeCover,
    this.landscapeTitles,
  });
  final Widget header, artwork, controls;

  /// A phone on its side shows only the cover on the left and the titles
  /// above the controls on the right.
  final Widget? landscapeCover, landscapeTitles;

  static bool isPhoneLandscape(Size size) =>
      size.width > size.height && size.height < 500;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final cover = landscapeCover;
      if (cover != null && isPhoneLandscape(MediaQuery.sizeOf(context))) {
        return Column(
          children: [
            header,
            Expanded(
              child: Row(
                key: const ValueKey('phone-landscape-player-columns'),
                children: [
                  Expanded(
                    flex: 2,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 24, bottom: 8),
                      child: Center(child: cover),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [?landscapeTitles, controls],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      }
      final expanded = constraints.maxWidth >= 700;
      return Column(
        children: [
          header,
          Expanded(
            child: expanded
                ? Row(
                    key: const ValueKey('tablet-player-columns'),
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: artwork,
                        ),
                      ),
                      Expanded(child: SingleChildScrollView(child: controls)),
                    ],
                  )
                : Column(
                    key: const ValueKey('phone-player-stack'),
                    children: [
                      Expanded(child: artwork),
                      controls,
                    ],
                  ),
          ),
        ],
      );
    },
  );
}

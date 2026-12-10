import 'package:flutter/material.dart';

/// Wide settings (>= 960 dp) expose two independently scrollable columns.
/// When [wideNarration] is provided it replaces the narration list in the left
/// column (for example the embedded Models screen with its own nested route
/// stack), while narrow layouts (< 960 dp) keep the sequential grouped list.
class AdaptiveSettingsLayout extends StatelessWidget {
  const AdaptiveSettingsLayout({
    super.key,
    required this.narration,
    required this.preferences,
    this.wideNarration,
  });
  final List<Widget> narration, preferences;
  final Widget? wideNarration;

  Widget _list(List<Widget> children) =>
      ListView(padding: const EdgeInsets.all(20), children: children);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 960) {
        return _list([...narration, ...preferences]);
      }
      return Row(
        key: const ValueKey('tablet-settings-columns'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: wideNarration ?? _list(narration)),
          const VerticalDivider(width: 1),
          Expanded(child: _list(preferences)),
        ],
      );
    },
  );
}

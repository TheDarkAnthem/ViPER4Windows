import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// One entry of the navigation rail.
class ShellDestination {
  const ShellDestination({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// The window frame: a title bar across the top, a navigation rail down the
/// left, and the current page set into the remaining area.
///
/// Presentation only. It knows nothing about the audio state, so it can be
/// rendered on its own (see test/shell_preview_test.dart).
///
/// Destinations are numbered in display order: [destinations] first, then
/// [footerDestinations], which sit at the bottom of the rail.
class AppShell extends StatelessWidget {
  const AppShell({
    required this.leading,
    required this.trailing,
    required this.windowButtons,
    required this.destinations,
    required this.footerDestinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.onDragStart,
    required this.body,
    super.key,
  });

  static const double titleBarHeight = 40;
  static const double railWidth = 76;

  /// Left end of the title bar: app mark and name.
  final Widget leading;

  /// Right end of the title bar, before the window buttons.
  final Widget trailing;

  final Widget windowButtons;
  final List<ShellDestination> destinations;
  final List<ShellDestination> footerDestinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  /// Called when a drag starts on an empty part of the title bar.
  final VoidCallback onDragStart;

  final Widget body;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.chrome,
      child: Column(
        children: [
          SizedBox(
            height: titleBarHeight,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => onDragStart(),
              child: Row(
                children: [
                  const SizedBox(width: 18),
                  leading,
                  const Spacer(),
                  trailing,
                  const SizedBox(width: 16),
                  windowButtons,
                ],
              ),
            ),
          ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: railWidth, child: _buildRail()),
                Expanded(
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: const BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(10),
                      ),
                    ),
                    child: body,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRail() {
    return Column(
      children: [
        const SizedBox(height: 2),
        for (var i = 0; i < destinations.length; i++)
          _RailItem(
            destination: destinations[i],
            selected: selectedIndex == i,
            onPressed: () => onDestinationSelected(i),
          ),
        const Spacer(),
        for (var i = 0; i < footerDestinations.length; i++)
          _RailItem(
            destination: footerDestinations[i],
            selected: selectedIndex == destinations.length + i,
            onPressed: () => onDestinationSelected(destinations.length + i),
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.destination,
    required this.selected,
    required this.onPressed,
  });

  final ShellDestination destination;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: HoverButton(
        onPressed: onPressed,
        semanticLabel: destination.label,
        builder: (context, states) {
          final Color foreground;
          final Color background;
          if (selected) {
            foreground = AppColors.accent;
            background = AppColors.accent.withValues(alpha: 0.14);
          } else if (states.isPressed) {
            foreground = AppColors.enabledText;
            background = Colors.white.withValues(alpha: 0.04);
          } else if (states.isHovered) {
            foreground = AppColors.enabledText;
            background = Colors.white.withValues(alpha: 0.07);
          } else {
            foreground = AppColors.railText;
            background = Colors.transparent;
          }
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 54,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Stack(
              children: [
                if (selected)
                  Positioned(
                    left: 0,
                    top: 18,
                    bottom: 18,
                    child: Container(
                      width: 3,
                      decoration: BoxDecoration(
                        color: AppColors.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(destination.icon, size: 18, color: foreground),
                      const SizedBox(height: 6),
                      Text(
                        destination.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.1,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: foreground,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

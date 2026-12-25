import 'package:fluent_ui/fluent_ui.dart';
import 'package:window_manager/window_manager.dart';

/// Minimize, maximize/restore and close buttons for the in-app title bar.
///
/// The window has no native title bar (see `TitleBarStyle.hidden` in
/// main.dart), so these stand in for the system caption buttons. Close goes
/// through [WindowManager.close], which the shell intercepts to hide the
/// window to the tray.
class AppWindowButtons extends StatelessWidget {
  const AppWindowButtons({
    required this.isMaximized,
    required this.height,
    super.key,
  });

  /// Whether the window is maximized: picks the maximize or restore glyph.
  final bool isMaximized;

  /// Title bar height, so the hover fill reaches the top edge of the window.
  final double height;

  @override
  Widget build(BuildContext context) {
    const brightness = Brightness.dark;
    return SizedBox(
      height: height,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WindowCaptionButton.minimize(
            brightness: brightness,
            onPressed: () => windowManager.minimize(),
          ),
          if (isMaximized)
            WindowCaptionButton.unmaximize(
              brightness: brightness,
              onPressed: () => windowManager.unmaximize(),
            )
          else
            WindowCaptionButton.maximize(
              brightness: brightness,
              onPressed: () => windowManager.maximize(),
            ),
          WindowCaptionButton.close(
            brightness: brightness,
            onPressed: () => windowManager.close(),
          ),
        ],
      ),
    );
  }
}

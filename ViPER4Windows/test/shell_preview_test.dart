// Renders the window frame to PNG files under build/preview, so its look can
// be reviewed without running the app:
//
//   flutter test test/shell_preview_test.dart
//
// It checks nothing; a render that throws is the only failure.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/app_shell.dart';
import 'package:viper4windows/widgets/app_window_buttons.dart';
import 'package:viper4windows/widgets/device_chip.dart';

Future<void> _loadFonts() async {
  final manifest =
      json.decode(await rootBundle.loadString('FontManifest.json'))
          as List<dynamic>;
  for (final entry in manifest) {
    final loader = FontLoader((entry as Map<String, dynamic>)['family'] as String);
    for (final font in entry['fonts'] as List<dynamic>) {
      loader.addFont(
        rootBundle.load((font as Map<String, dynamic>)['asset'] as String),
      );
    }
    await loader.load();
  }
}

const _main = [
  ShellDestination(icon: FluentIcons.volume2, label: 'Output'),
  ShellDestination(icon: FluentIcons.equalizer, label: 'Equalizer'),
  ShellDestination(icon: FluentIcons.music_note, label: 'Tone'),
  ShellDestination(icon: FluentIcons.communications, label: 'Spatial'),
  ShellDestination(
    icon: FluentIcons.charticulator_linking_sequence,
    label: 'Dynamics',
  ),
];
const _footer = [
  ShellDestination(icon: FluentIcons.speakers, label: 'Devices'),
  ShellDestination(icon: FluentIcons.documentation, label: 'Presets'),
  ShellDestination(icon: FluentIcons.settings, label: 'Settings'),
];

Widget _card(String title, List<String> rows) {
  return Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.cardBackground,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppColors.accent,
          ),
        ),
        const SizedBox(height: 12),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Text(
                  row,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.subtitleText,
                  ),
                ),
                const Spacer(),
                const Text(
                  'Value',
                  style: TextStyle(fontSize: 13, color: AppColors.enabledText),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

Widget _frame(int selected, String pageTitle) {
  return FluentApp(
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.dark,
    darkTheme: FluentThemeData(
      brightness: Brightness.dark,
      accentColor: Colors.purple,
      scaffoldBackgroundColor: AppColors.surface,
      fontFamily: 'Inter',
    ),
    home: AppShell(
      onDragStart: () {},
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFFFFD740),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            'ViPER4Windows',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: AppColors.accent,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.only(right: 16),
            child: DeviceChip(name: "Headphones (2- Minul's Buds4 Pro)"),
          ),
          Text(
            'Master',
            style: TextStyle(fontSize: 12, color: AppColors.accent),
          ),
          const SizedBox(width: 8),
          ToggleSwitch(checked: true, onChanged: (_) {}),
        ],
      ),
      windowButtons: const AppWindowButtons(
        isMaximized: false,
        height: AppShell.titleBarHeight,
      ),
      destinations: _main,
      footerDestinations: _footer,
      selectedIndex: selected,
      onDestinationSelected: (_) {},
      body: ScaffoldPage.scrollable(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            pageTitle,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: AppColors.accent,
            ),
          ),
          const SizedBox(height: 16),
          _card('APO Status', ['Driver', 'Streaming', 'Sampling Rate']),
          _card('Audio Endpoints', ['Speakers', 'Headphones']),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  for (final shot in const [(7, 'Settings'), (1, 'Equalizer')]) {
    testWidgets('shell preview: ${shot.$2}', (tester) async {
      tester.view.physicalSize = const Size(1100, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(key: key, child: _frame(shot.$1, shot.$2)),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/preview/shell_${shot.$2.toLowerCase()}.png');
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(data!.buffer.asUint8List());
      });
    });
  }
}

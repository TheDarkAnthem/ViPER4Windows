import 'dart:ffi' hide Size;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:system_tray/system_tray.dart';
import 'package:viper4windows/l10n/app_localizations.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/pages/devices_page.dart';
import 'package:viper4windows/pages/settings_page.dart';
import 'package:viper4windows/pages/dynamics_page.dart';
import 'package:viper4windows/pages/equalizer_page.dart';
import 'package:viper4windows/pages/output_page.dart';
import 'package:viper4windows/pages/preset_page.dart';
import 'package:viper4windows/pages/spatial_page.dart';
import 'package:viper4windows/pages/tone_page.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/settings_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/app_shell.dart';
import 'package:viper4windows/widgets/app_window_buttons.dart';
import 'package:viper4windows/widgets/device_chip.dart';
import 'package:viper4windows/widgets/status_indicator.dart';
import 'package:window_manager/window_manager.dart';

const _deepBg = AppColors.surface;
final _log = AppLogger('App');

class ViperApp extends StatefulWidget {
  const ViperApp({required this.settings, super.key});

  final SettingsService settings;

  @override
  State<ViperApp> createState() => _ViperAppState();
}

class _ViperAppState extends State<ViperApp> {
  Locale? _locale;

  @override
  void initState() {
    super.initState();
    _locale = switch (widget.settings.loadLocale()) {
      'en' => const Locale('en'),
      'zh_CN' => const Locale('zh', 'CN'),
      'zh_TW' => const Locale('zh', 'TW'),
      _ => null,
    };
  }

  void _setLocale(Locale locale) {
    widget.settings.saveLocale(locale.toString());
    setState(() => _locale = locale);
  }

  @override
  Widget build(BuildContext context) {
    return FluentApp(
      title: 'ViPER4Windows',
      debugShowCheckedModeBanner: false,
      locale: _locale,
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        FluentLocalizations.delegate,
      ],
      supportedLocales: SettingsPage.supportedLocales,
      themeMode: ThemeMode.dark,
      darkTheme: FluentThemeData(
        brightness: Brightness.dark,
        accentColor: Colors.purple,
        scaffoldBackgroundColor: _deepBg,
        fontFamily: 'Inter',
      ),
      home: _Shell(onLocaleChanged: _setLocale),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell({required this.onLocaleChanged});

  final ValueChanged<Locale> onLocaleChanged;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with WindowListener {
  int _selectedIndex = 0;
  final SystemTray _systemTray = SystemTray();
  bool _trayReady = false;
  Locale? _trayLocale;
  bool _trayBusy = false;
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
    windowManager.isMaximized().then(_setMaximized);
    _log.info('Shell initialized');
  }

  void _setMaximized(bool value) {
    if (!mounted || value == _isMaximized) return;
    setState(() => _isMaximized = value);
  }

  @override
  void onWindowMaximize() => _setMaximized(true);

  @override
  void onWindowUnmaximize() => _setMaximized(false);

  Future<void> _toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  // Double-click on the title bar maximizes or restores, as a native title
  // bar does. This is done with raw pointer events instead of TitleBar's
  // onDoubleTap: a double-tap recognizer on the bar would hold back every
  // single tap inside it (Master switch, window buttons) by 300 ms.
  final GlobalKey _titleBarControlsKey = GlobalKey();
  final GlobalKey _windowButtonsKey = GlobalKey();
  Duration? _lastTitleBarDown;
  Offset _lastTitleBarDownAt = Offset.zero;

  bool _isInside(GlobalKey key, Offset position) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(position);
  }

  void _onPointerDown(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton) return;
    final position = event.position;
    final onEmptyTitleBar =
        position.dy <= AppShell.titleBarHeight &&
        !_isInside(_titleBarControlsKey, position) &&
        !_isInside(_windowButtonsKey, position);
    if (!onEmptyTitleBar) {
      _lastTitleBarDown = null;
      return;
    }
    final last = _lastTitleBarDown;
    if (last != null &&
        event.timeStamp - last <= const Duration(milliseconds: 400) &&
        (position - _lastTitleBarDownAt).distance <= 8) {
      _lastTitleBarDown = null;
      _toggleMaximize();
      return;
    }
    _lastTitleBarDown = event.timeStamp;
    _lastTitleBarDownAt = position;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context);
    if (!_trayReady) {
      _trayReady = true;
      _trayLocale = locale;
      _initTray();
    } else if (locale != _trayLocale) {
      _trayLocale = locale;
      _updateTrayMenu();
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _systemTray.destroy();
    super.dispose();
  }

  Rect? _lastBounds;

  @override
  void onWindowBlur() {
    context.read<ViperState>().saveIfDirty();
  }

  @override
  void onWindowMinimize() {
    context.read<ViperState>().saveIfDirty();
  }

  @override
  void onWindowClose() async {
    final viperState = context.read<ViperState>();
    final isPreventClose = await windowManager.isPreventClose();
    if (isPreventClose) {
      _log.info('Window close -> minimize to tray');
      _lastBounds = await windowManager.getBounds();
      viperState.saveIfDirty();
      await windowManager.hide();
    }
  }

  Future<void> _restoreWindow() async {
    if (await windowManager.isVisible()) {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.focus();
      return;
    }
    if (_lastBounds != null) {
      await windowManager.setBounds(_lastBounds);
    } else {
      final user32 = DynamicLibrary.open('user32.dll');
      final fn = user32.lookupFunction<Uint32 Function(), int Function()>(
        'GetDpiForSystem',
      );
      final s = fn() / 96.0;
      await windowManager.setSize(Size(1100 * s, 720 * s));
      await windowManager.center();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _initTray() async {
    await _systemTray.initSystemTray(
      iconPath: 'assets/app_icon.ico',
      toolTip: 'ViPER4Windows',
    );

    await _updateTrayMenu();

    _systemTray.registerSystemTrayEventHandler((eventName) async {
      if (eventName == kSystemTrayEventClick ||
          eventName == kSystemTrayEventDoubleClick) {
        _restoreWindow();
      } else if (eventName == kSystemTrayEventRightClick) {
        if (_trayBusy) return;
        _trayBusy = true;
        try {
          await _systemTray.popUpContextMenu();
        } finally {
          _trayBusy = false;
        }
      }
    });
  }

  Future<void> _updateTrayMenu() async {
    if (!mounted || _trayBusy) return;
    _trayBusy = true;
    try {
      final l = S.of(context);
      if (l == null) return;
      final menu = Menu();
      await menu.buildFrom([
        MenuItemLabel(
          label: l.trayShow,
          onClicked: (_) async {
            await _restoreWindow();
          },
        ),
        MenuSeparator(),
        MenuItemLabel(
          label: l.trayQuit,
          onClicked: (_) async {
            _log.info('Quit requested');
            FileLogger.shared.flush();
            context.read<ViperState>().saveIfDirty();
            await _systemTray.destroy();
            await windowManager.setPreventClose(false);
            await windowManager.destroy();
          },
        ),
      ]);
      await _systemTray.setContextMenu(menu);
    } finally {
      _trayBusy = false;
    }
  }

  Widget _pageFor(int index) {
    switch (index) {
      case 0:
        return const OutputPage();
      case 1:
        return const EqualizerPage();
      case 2:
        return const TonePage();
      case 3:
        return const SpatialPage();
      case 4:
        return const DynamicsPage();
      case 5:
        return const DevicesPage();
      case 6:
        return const PresetPage();
      default:
        return SettingsPage(onLocaleChanged: widget.onLocaleChanged);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ViperState>();
    final l = S.of(context)!;

    return Listener(
      onPointerDown: _onPointerDown,
      child: AppShell(
        // Dragging an empty part of the title bar moves the window.
        onDragStart: windowManager.startDragging,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const StatusIndicator(),
            const SizedBox(width: 10),
            Text(
              l.appTitle,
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
            if (state.currentDeviceName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: DeviceChip(name: state.currentDeviceName),
              ),
            KeyedSubtree(
              key: _titleBarControlsKey,
              child: _buildMasterToggle(state, l),
            ),
          ],
        ),
        windowButtons: AppWindowButtons(
          key: _windowButtonsKey,
          isMaximized: _isMaximized,
          height: AppShell.titleBarHeight,
        ),
        destinations: [
          ShellDestination(icon: FluentIcons.volume2, label: l.navOutput),
          ShellDestination(icon: FluentIcons.equalizer, label: l.navEqualizer),
          ShellDestination(icon: FluentIcons.music_note, label: l.navTone),
          ShellDestination(
            icon: FluentIcons.communications,
            label: l.navSpatial,
          ),
          ShellDestination(
            icon: FluentIcons.charticulator_linking_sequence,
            label: l.navDynamics,
          ),
        ],
        footerDestinations: [
          ShellDestination(icon: FluentIcons.speakers, label: l.navDevices),
          ShellDestination(
            icon: FluentIcons.documentation,
            label: l.navPresets,
          ),
          ShellDestination(icon: FluentIcons.settings, label: l.navSettings),
        ],
        selectedIndex: _selectedIndex,
        onDestinationSelected: (i) => setState(() => _selectedIndex = i),
        // Only the current page is built, as before: a page starts fresh
        // each time it is opened.
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 120),
          child: KeyedSubtree(
            key: ValueKey<int>(_selectedIndex),
            child: _pageFor(_selectedIndex),
          ),
        ),
      ),
    );
  }

  Widget _buildMasterToggle(ViperState state, S l) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l.master,
          style: TextStyle(
            fontSize: 12,
            color: state.masterEnabled
                ? AppColors.accent
                : AppColors.disabledText,
          ),
        ),
        const SizedBox(width: 8),
        ToggleSwitch(
          checked: state.masterEnabled,
          onChanged: (v) => state.masterEnabled = v,
        ),
      ],
    );
  }
}

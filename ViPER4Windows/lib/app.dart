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
import 'package:viper4windows/widgets/app_window_buttons.dart';
import 'package:viper4windows/widgets/status_indicator.dart';
import 'package:window_manager/window_manager.dart';

const _deepBg = Color(0xFF1A1A2E);
const _navBg = Color(0xFF0F3460);
// The in-app title bar is the window's only title bar.
const _titleBarHeight = 40.0;
const _paneCompactWidth = 40.0;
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
        navigationPaneTheme: NavigationPaneThemeData(
          backgroundColor: _navBg,
          highlightColor: AppColors.accent,
        ),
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
        position.dy <= _titleBarHeight &&
        // The pane toggle button sits at the left end of the bar.
        position.dx > _paneCompactWidth &&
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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ViperState>();
    final l = S.of(context)!;

    return Listener(
      onPointerDown: _onPointerDown,
      child: _buildNavigationView(state, l),
    );
  }

  Widget _buildNavigationView(ViperState state, S l) {
    return NavigationView(
      titleBar: TitleBar(
        isBackButtonVisible: false,
        height: _titleBarHeight,
        // Dragging an empty part of the bar moves the window.
        onDragStarted: windowManager.startDragging,
        captionControls: AppWindowButtons(
          key: _windowButtonsKey,
          isMaximized: _isMaximized,
          height: _titleBarHeight,
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const StatusIndicator(),
            const SizedBox(width: 10),
            Text(
              l.appTitle,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.accent,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
        endHeader: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.currentDeviceName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF00E676),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(
                              0xFF00E676,
                            ).withValues(alpha: 0.5),
                            blurRadius: 4,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      state.currentDeviceName,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF888888),
                      ),
                    ),
                  ],
                ),
              ),
            KeyedSubtree(
              key: _titleBarControlsKey,
              child: _buildMasterToggle(state, l),
            ),
          ],
        ),
      ),
      pane: NavigationPane(
        selected: _selectedIndex,
        onChanged: (i) => setState(() => _selectedIndex = i),
        displayMode: PaneDisplayMode.compact,
        size: const NavigationPaneSize(
          compactWidth: _paneCompactWidth,
          openWidth: 180,
        ),
        items: [
          PaneItem(
            icon: Icon(FluentIcons.volume2, size: 16.0),
            title: Text(l.navOutput),
            body: const OutputPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.equalizer, size: 16.0),
            title: Text(l.navEqualizer),
            body: const EqualizerPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.music_note, size: 16.0),
            title: Text(l.navTone),
            body: const TonePage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.communications, size: 16.0),
            title: Text(l.navSpatial),
            body: const SpatialPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.charticulator_linking_sequence, size: 16.0),
            title: Text(l.navDynamics),
            body: const DynamicsPage(),
          ),
        ],
        footerItems: [
          PaneItem(
            icon: Icon(FluentIcons.speakers, size: 16.0),
            title: Text(l.navDevices),
            body: const DevicesPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.documentation, size: 16.0),
            title: Text(l.navPresets),
            body: const PresetPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.settings, size: 16.0),
            title: Text(l.navSettings),
            body: SettingsPage(onLocaleChanged: widget.onLocaleChanged),
          ),
        ],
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

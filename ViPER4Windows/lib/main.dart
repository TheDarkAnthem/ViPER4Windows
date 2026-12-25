import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/app.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/apo_registration_service.dart';
import 'package:viper4windows/services/control_dispatch.dart';
import 'package:viper4windows/services/control_pipe_server.dart';
import 'package:viper4windows/services/diagnostics_service.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/settings_service.dart';
import 'package:viper4windows/services/shared_memory_service.dart';
import 'package:window_manager/window_manager.dart';

typedef _CreateMutexW =
    IntPtr Function(
      Pointer lpAttributes,
      Int32 bInitialOwner,
      Pointer<Utf16> lpName,
    );
typedef _CreateMutexWDart =
    int Function(
      Pointer lpAttributes,
      int bInitialOwner,
      Pointer<Utf16> lpName,
    );
typedef _GetLastError = Uint32 Function();
typedef _GetLastErrorDart = int Function();

const _errorAlreadyExists = 183;

bool _acquireSingleInstanceLock() {
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final createMutex = kernel32.lookupFunction<_CreateMutexW, _CreateMutexWDart>(
    'CreateMutexW',
  );
  final getLastError = kernel32
      .lookupFunction<_GetLastError, _GetLastErrorDart>('GetLastError');
  final name = 'Global\\ViPER4Windows_SingleInstance'.toNativeUtf16();
  final handle = createMutex(nullptr, 1, name);
  final error = getLastError();
  calloc.free(name);
  if (handle == 0) return true;
  return error != _errorAlreadyExists;
}

final _log = AppLogger('Main');

// The app publishes no accessibility (semantics) tree unless it is built with
// --dart-define=V4W_SEMANTICS=true.
//
// Reason: with a tree, the Flutter Windows engine crashes the app as soon as
// any UI Automation client looks at the window and a widget is then moved
// under a new parent. The engine's AccessibilityBridge dereferences a null
// parent in CreateRemoveReparentedNodesUpdate (accessibility_bridge.cc), an
// access violation in flutter_windows.dll with no Dart error. Seen on
// Flutter 3.50.4 and on the engine upstream 2.0.1 shipped with.
//
// Cost: screen readers and other UI Automation tools cannot read the app.
const _semanticsEnabled = bool.fromEnvironment('V4W_SEMANTICS');

late final bool isAutoStart;

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  isAutoStart = args.contains('--autostart');
  _log.info('App starting, args=$args, autostart=$isAutoStart');

  if (!_acquireSingleInstanceLock()) {
    _log.warning('Another instance running, exiting');
    exit(0);
  }
  _log.info('Single instance lock acquired');

  await windowManager.ensureInitialized();
  // No native title bar: the app draws its own (see _Shell in app.dart). Set
  // here as well as in the options below, because an autostart launch never
  // reaches waitUntilReadyToShow and would keep the system title bar.
  await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
  const windowOptions = WindowOptions(
    size: Size(1100, 720),
    minimumSize: Size(1100, 720),
    center: true,
    title: 'ViPER4Windows',
    titleBarStyle: TitleBarStyle.hidden,
  );
  if (!isAutoStart) {
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final shm = SharedMemoryService();
  final settings = SettingsService();
  final viperState = ViperState(shm: shm, settings: settings);

  await viperState.loadSettings();
  _log.info('Settings loaded, launching UI');

  ApoRegistrationService().ensureProtectedAudioDGDisabled();
  ApoRegistrationService().ensureDriverLogFolder();
  // A snapshot of the driver's state shortly after start, for troubleshooting.
  unawaited(
    Future.delayed(const Duration(seconds: 20), DiagnosticsService.write),
  );

  final dispatch = ControlDispatch(viperState);
  final pipeServer = ControlPipeServer(dispatch.dispatch);
  unawaited(pipeServer.start());

  final Widget app = ChangeNotifierProvider<ViperState>(
    create: (_) => viperState,
    child: ViperApp(settings: settings),
  );
  runApp(_semanticsEnabled ? app : ExcludeSemantics(child: app));
}

# Local fixes

Changes made on top of upstream commit `24d31c7` (2026-12-13), with the
`ViPERDSP` submodule at `f515736`. Nothing here has been built or run on
Windows yet. See "What is verified" below.

## Bugs fixed

### 1. Default processing mode was never written at registration

`ViPER4Windows/windows/runner/apo_registry.cpp` opened `FxProperties` with
`KEY_SET_VALUE` only, then called `RegQueryValueExW` on that handle to check
whether the ProcessingModes values exist. A handle without `KEY_QUERY_VALUE`
fails every query with `ERROR_ACCESS_DENIED`, never `ERROR_FILE_NOT_FOUND`, so
the "write the default mode if it is missing" branch could not run.

Effect: on an endpoint whose driver ships no ProcessingModes values, ViPER sat
in the SFX/MFX slots with no mode list. Windows loads an SFX/MFX only for the
modes it lists, so the APO would not be loaded. This is a likely cause of upstream
issues #2, #4, #16 and #20 (Bluetooth A2DP, NVIDIA HDMI/DP).

Fix: the key is opened with `KEY_QUERY_VALUE | KEY_SET_VALUE`.

### 2. No fallback for endpoints that ignore the modern slots

New registration modes, picked per endpoint on the Driver Status page:

| Mode | Slots written | Use |
|---|---|---|
| SFX + MFX (default) | `,5` `,6` `,13` `,14` | upstream behaviour |
| MFX only | `,6` `,14` | one APO instance per endpoint |
| LFX + GFX (legacy) | `,1` `,2`, modern slots removed | endpoints that ignore SFX/MFX (issue #20) |
| GFX only (legacy) | `,2`, modern slots removed | legacy, one APO instance per endpoint |

Changing the mode of a registered endpoint turns its button into "Apply".

### 3. Original effect values were overwritten and lost

Registration replaced the endpoint's own effect CLSIDs without saving them, so
Unregister could not bring vendor effects back. The originals are now saved
once under `HKLM\SOFTWARE\ViPER4Windows\Backup\<endpoint>` and restored on
Unregister, on a mode change, and by the uninstaller.

### 4. Settings changes reached only one APO instance

The app signals changes with an auto-reset event. One `SetEvent` wakes one
waiter, and each APO instance waited on it with no timeout. With two or more
instances alive (SFX + MFX on one endpoint, or several streams) the others kept
the old settings. Symptom: an effect switched off and on again stays off.

Fix: the watcher thread in `ViPER4WindowsAPO.cpp` now also polls every 50 ms.

### 5. Update counter restarted at zero when the app restarted

The shared memory outlives the app while audiodg holds it. A restarted app
reset `update_count` to 0, and could then land on the count the driver had
already seen, which made the driver skip that update. The app now continues
from the existing counter.

### 6. App crashed with no error while running

Crash dumps show an access violation in `flutter_windows.dll`, in
`flutter::AccessibilityBridge::CreateRemoveReparentedNodesUpdate`
(`accessibility_bridge.cc`). The engine reads the parent of a node that has
none. It happens when some program inspects the window through UI Automation
and the UI then moves a widget under a new parent. The upstream 2.0.1 build
crashes at the same instruction, so this is an engine bug, not a change made
here.

Workaround: the app no longer publishes an accessibility tree
(`ExcludeSemantics` at the root, `main.dart`). Screen readers cannot read the
app as a result. Build with `--dart-define=V4W_SEMANTICS=true` to turn the
tree back on.

Not fixed: upstream builds also crash while quitting, at a different place in
the engine. That one only happens on exit.

`tools/symbolize` on the `debug/symbolize-crash` branch resolves engine
addresses from a dump to function names.

### 7. Driver could not talk to the app when the audio engine is sandboxed

Still open: on Windows 11 build 26300 the driver reports nothing and no effect
is heard. Two likely causes are addressed, neither confirmed on the machine yet.

- The shared memory and events were open to "Everyone", which does not include
  AppContainer processes. On a build that runs `audiodg` in one, the driver
  loads but cannot read settings or report status. They now also admit
  ALL APPLICATION PACKAGES and ALL RESTRICTED APPLICATION PACKAGES
  (`win32_security.dart`). The driver's log folder gets matching permissions.
- After registering, only `Audiosrv` was restarted. `AudioEndpointBuilder`
  caches endpoint effect properties, so it is now restarted too.

`Save diagnostics` on the Settings page writes
`%APPDATA%\ViPER4Windows\diagnostics.txt`: registration, each active
endpoint's FxProperties, whether `audiodg` has the driver loaded and whether it
is sandboxed, the driver log, and related event log entries. It is also
written 20 s after start and after each register or unregister.

## Window frame

The fluent `NavigationView` is replaced by a custom frame
(`lib/widgets/app_shell.dart`).

- **Navigation rail.** Icon with its label for every page, always visible. No
  hamburger and no fly-out pane. The selected page has a filled pill and an
  accent bar. Devices, Presets and Settings sit at the bottom.
- **Title bar.** The native Windows title bar is gone (`TitleBarStyle.hidden`
  in `main.dart`). Drag an empty part of the bar to move the window,
  double-click it to maximize or restore. Minimize, maximize/restore and close
  are at the right end. Close still hides to the tray.
- Double-click is handled with raw pointer events in `app.dart`. A double-tap
  recognizer on the bar would delay every tap on the Master switch and the
  window buttons by 300 ms.
- Not available with a custom bar: the Windows 11 snap layout flyout on the
  maximize button.

`test/shell_preview_test.dart` renders the frame to PNG. The pages themselves
are not part of that render and are 36 px narrower than before.

## Installer

- No forced reboot. Setup stops the audio services, replaces the files, and
  starts the services again. It asks for a reboot only when
  `DisableProtectedAudioDG` was not already set, which is the first install.
- Setup can launch the app when it finishes.

## Also added

- `viper_apo.log` now prints `endpoint=` and `locked_instances=` on every
  `LockForProcess`. The count covers all endpoints. Two instances for the same
  endpoint with a single app playing means the audio is processed twice. Pick
  "MFX only" or "GFX only" in that case.
- `tools/apo_registry_test`: runs the registration logic against a fake registry.
- `.github/workflows/build.yml`: builds driver, app and installer on GitHub
  Actions and uploads them as artifacts.

## What is verified

- `apo_registry_core.cpp` compiles clean against Windows (mingw-w64) headers.
- The driver, the app and the installer build on GitHub Actions (Visual Studio
  2026 toolset v145, Flutter 3.50.4). `flutter analyze` reports nothing in the
  changed code.
- `tools/apo_registry_test` passes: all four modes, mode switching, exact
  restore of original values, endpoints registered by the old build, a missing
  `FxProperties` key, and a TrustedInstaller-owned key.

## What is not verified

- Nothing was run against a real Windows audio stack. Whether a given endpoint
  loads the APO in a given mode has to be tested on the machine.

## Build

On GitHub: the "Build" workflow runs for `main`, for pull requests and for
tags, and can be started by hand from the Actions tab. The installer and the
loose files are under the run's Artifacts.

To release: push a tag such as `2.1.0-fork.1`. The workflow builds with that
version and publishes a GitHub release with the installer attached. Notes come
from `docs/release-notes/<version>.md` when that file exists. A tag with a
suffix after the version is published as a pre-release.

Locally: needs MSBuild with the C++ desktop workload and ATL, Flutter 3.47+,
and Inno Setup 6 for the installer. `make driver`, `make app`, `make installer`.
The APO project targets platform toolset `v145`. With Visual Studio 2022 add
`/p:PlatformToolset=v143` to the MSBuild command in the Makefile.

To test without building the installer, with ViPER4Windows already installed:

1. Quit the app from the tray.
2. In an elevated prompt: `sc stop Audiosrv`
3. Copy `ViPER4WindowsAPO\build\Release\ViPER4WindowsAPO.dll` and the contents
   of `ViPER4Windows\build\windows\x64\runner\Release\` over
   `C:\Program Files\ViPER4Windows\`.
4. `sc start Audiosrv`

## Test

1. Driver Status: Unregister the endpoint, then Register it (SFX + MFX).
2. Play audio. Check Streaming and `C:\ProgramData\ViPER4Windows\viper_apo.log`.
3. Still inactive: pick "LFX + GFX (legacy)" and press Apply.
4. Effect sounds doubled, or the log shows two instances for one endpoint with
   one app playing: switch to the matching "only" mode.

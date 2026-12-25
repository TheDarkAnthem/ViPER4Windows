import 'dart:io';

import 'package:viper4windows/services/file_logger.dart';

final _log = AppLogger('Diagnostics');

/// Writes a plain-text report of everything that decides whether Windows
/// loads the driver: registration, the registered endpoints' effect
/// properties, what the audio engine process has loaded, and related events.
///
/// The report goes to %APPDATA%\ViPER4Windows\diagnostics.txt and is replaced
/// on every run. It reads only; nothing on the system is changed.
class DiagnosticsService {
  static String get reportPath {
    final appData = Platform.environment['APPDATA'] ?? '';
    return '$appData\\ViPER4Windows\\diagnostics.txt';
  }

  static bool _running = false;

  /// Returns the report path, or null when the report could not be written.
  static Future<String?> write() async {
    if (_running) return reportPath;
    _running = true;
    try {
      final appData = Platform.environment['APPDATA'] ?? '';
      final dir = Directory('$appData\\ViPER4Windows');
      dir.createSync(recursive: true);
      final script = File('${dir.path}\\diagnostics.ps1');
      script.writeAsStringSync(_script);
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        script.path,
      ]);
      try {
        script.deleteSync();
      } catch (_) {}
      if (result.exitCode != 0 || !File(reportPath).existsSync()) {
        _log.error(
          'Diagnostics failed: exit ${result.exitCode} ${result.stderr}',
        );
        return null;
      }
      _log.info('Diagnostics written to $reportPath');
      return reportPath;
    } catch (e) {
      _log.error('Diagnostics failed: $e');
      return null;
    } finally {
      _running = false;
    }
  }

  static const _script = r'''
$ErrorActionPreference = "SilentlyContinue"
$out = Join-Path $env:APPDATA "ViPER4Windows\diagnostics.txt"
$clsid = "{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}"
$lines = New-Object System.Collections.Generic.List[string]
function Add($s) { $lines.Add([string]$s) }
function Section($s) { Add ""; Add "== $s" }
function Clip($s, $n) { $t = ([string]$s) -replace "\s+", " "; if ($t.Length -gt $n) { $t.Substring(0, $n) + "..." } else { $t } }

Add "ViPER4Windows diagnostics $(Get-Date -Format o)"
$cv = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
Add "Windows build $($cv.CurrentBuild).$($cv.UBR) $($cv.DisplayVersion)"

Section "Protected audio"
$a = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Audio"
Add "DisableProtectedAudioDG = $($a.DisableProtectedAudioDG)"
$sac = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy").VerifiedAndReputablePolicyState
Add "Smart App Control state = $sac   (0 off, 1 on, 2 evaluation)"

Section "COM registration"
$inproc = (Get-Item "HKLM:\SOFTWARE\Classes\CLSID\$clsid\InprocServer32").GetValue("")
Add "InprocServer32 = $inproc"
if ($inproc) {
  Add "DLL exists = $(Test-Path $inproc)"
  $fi = Get-Item $inproc
  Add "DLL size = $($fi.Length), written $($fi.LastWriteTime.ToString('o'))"
  Add "DLL signature = $((Get-AuthenticodeSignature $inproc).Status)"
}
$apo = Get-ItemProperty "HKLM:\SOFTWARE\Classes\AudioEngine\AudioProcessingObjects\$clsid"
Add "APO entry: FriendlyName=$($apo.FriendlyName) Flags=$($apo.Flags) NumAPOInterfaces=$($apo.NumAPOInterfaces) APOInterface0=$($apo.APOInterface0)"

Section "Active render endpoints and their FxProperties"
$render = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"
foreach ($ep in Get-ChildItem $render) {
  if ((Get-ItemProperty $ep.PSPath).DeviceState -ne 1) { continue }
  $p = Get-ItemProperty "$($ep.PSPath)\Properties"
  $name = $p."{b3f8fa53-0004-438e-9003-51a46e139bfc},6"
  $desc = $p."{a45c254e-df1c-4efd-8020-67d146a850e0},2"
  Add ""
  Add "[$($ep.PSChildName)] $desc ($name)"
  $fxKey = Get-Item "$($ep.PSPath)\FxProperties"
  if (-not $fxKey) { Add "  no FxProperties key"; continue }
  foreach ($n in ($fxKey.GetValueNames() | Sort-Object)) {
    $v = $fxKey.GetValue($n)
    $k = $fxKey.GetValueKind($n)
    if ($v -is [byte[]]) { $v = "<$($v.Length) bytes>" } elseif ($v -is [array]) { $v = $v -join " | " }
    $mark = ""
    if ("$v" -like "*$clsid*") { $mark = "   <== ViPER" }
    Add "  $n [$k] = $(Clip $v 200)$mark"
  }
}

Section "Saved original values"
$backups = Get-ChildItem "HKLM:\SOFTWARE\ViPER4Windows\Backup"
if (-not $backups) { Add "none" }
foreach ($b in $backups) { Add "[$($b.PSChildName)] $(($b.GetValueNames() | Sort-Object) -join ', ')" }

Section "Audio engine process"
$src = @"
using System;
using System.Runtime.InteropServices;
public static class V4WToken {
  [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int cls, out int value, int length, out int returned);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
  public static string Query(int pid) {
    IntPtr p = OpenProcess(0x1000, false, pid);
    if (p == IntPtr.Zero) return "OpenProcess failed, error " + Marshal.GetLastWin32Error();
    IntPtr t;
    if (!OpenProcessToken(p, 8, out t)) { int e = Marshal.GetLastWin32Error(); CloseHandle(p); return "OpenProcessToken failed, error " + e; }
    int v, r;
    string s = GetTokenInformation(t, 29, out v, 4, out r) ? "IsAppContainer=" + v : "IsAppContainer unknown, error " + Marshal.GetLastWin32Error();
    CloseHandle(t); CloseHandle(p);
    return s;
  }
}
"@
Add-Type -TypeDefinition $src
$procs = @(Get-Process audiodg)
if ($procs.Count -eq 0) { Add "audiodg is not running: no audio stream is open" }
foreach ($pr in $procs) {
  Add "audiodg pid $($pr.Id), started $($pr.StartTime.ToString('o'))"
  Add "  token: $([V4WToken]::Query($pr.Id))"
  try {
    $mods = @($pr.Modules | ForEach-Object { $_.ModuleName })
    Add "  modules loaded: $($mods.Count)"
    Add "  ViPER4WindowsAPO.dll loaded = $([bool]($mods -contains 'ViPER4WindowsAPO.dll'))"
    Add "  effect modules: $((@($mods | Where-Object { $_ -match 'apo|fx|dolby|nahimic|dts|sonic' }) | Sort-Object) -join ', ')"
  } catch {
    Add "  modules not readable: $($_.Exception.Message)"
  }
}

Section "Driver log"
$logDir = Join-Path $env:ProgramData "ViPER4Windows"
$log = Join-Path $logDir "viper_apo.log"
Add "folder exists = $(Test-Path $logDir)"
if (Test-Path $log) {
  Add "last lines of $log"
  Get-Content $log -Tail 40 | ForEach-Object { Add "  $_" }
} else {
  Add "viper_apo.log does not exist: the driver has not written a line"
}
if (Test-Path $logDir) { icacls $logDir | ForEach-Object { Add "  acl: $_" } }

$since = (Get-Date).AddHours(-6)
Section "Code integrity events, last 6 h, mentioning ViPER or audiodg"
$ci = Get-WinEvent -FilterHashtable @{ LogName = "Microsoft-Windows-CodeIntegrity/Operational"; StartTime = $since } -MaxEvents 500 |
  Where-Object { $_.Message -match "ViPER|audiodg" } | Select-Object -First 12
if (-not $ci) { Add "none" }
foreach ($e in $ci) { Add "$($e.TimeCreated.ToString('o')) id=$($e.Id) $(Clip $e.Message 400)" }

Section "Audio service warnings and errors, last 2 h"
$au = Get-WinEvent -FilterHashtable @{ LogName = "Microsoft-Windows-Audio/Operational"; StartTime = (Get-Date).AddHours(-2); Level = 1, 2, 3 } -MaxEvents 25
if (-not $au) { Add "none" }
foreach ($e in $au) { Add "$($e.TimeCreated.ToString('o')) id=$($e.Id) $(Clip $e.Message 300)" }

Section "audiodg crashes, last 6 h"
$cr = Get-WinEvent -FilterHashtable @{ LogName = "Application"; Id = 1000; StartTime = $since } -MaxEvents 80 |
  Where-Object { $_.Message -match "audiodg" } | Select-Object -First 5
if (-not $cr) { Add "none" }
foreach ($e in $cr) { Add "$($e.TimeCreated.ToString('o')) $(Clip $e.Message 400)" }

Set-Content -Path $out -Value $lines -Encoding UTF8
''';
}

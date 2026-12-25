import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:viper4windows/services/file_logger.dart';

/// Which FxProperties slots carry the ViPER APO on an endpoint. The values
/// are the names the native `v4w/apo_registry` channel accepts.
class ApoRegistrationMode {
  /// Modern stream + mode effect slots. Upstream default.
  static const sfxMfx = 'sfx_mfx';

  /// Modern mode effect slot only: one APO instance per endpoint.
  static const mfx = 'mfx';

  /// Legacy pre-mix + post-mix slots, for endpoints that never load an APO
  /// from the modern slots (seen on Bluetooth A2DP and NVIDIA HDMI/DP).
  static const lfxGfx = 'lfx_gfx';

  /// Legacy post-mix slot only: one APO instance per endpoint.
  static const gfx = 'gfx';

  static const all = [sfxMfx, mfx, lfxGfx, gfx];
}

class ApoEndpointInfo {
  final String id;
  final String name;
  final bool registered;

  /// One of [ApoRegistrationMode], or empty when not registered.
  final String mode;

  ApoEndpointInfo({
    required this.id,
    required this.name,
    required this.registered,
    this.mode = '',
  });
}

final _log = AppLogger('ApoReg');

class ApoRegistrationService {
  // Native channel that writes FxProperties values directly, taking ownership
  // of TrustedInstaller-owned keys when necessary. PowerShell cannot do this
  // reliably because Win11 24H2 restricts the privileges available to PS
  // children spawned from a Flutter process.
  static const _nativeChannel = MethodChannel('v4w/apo_registry');

  Future<void> ensureProtectedAudioDGDisabled() async {
    // This key is admin-writable even without take-ownership; keep PS.
    final script = r'''
$path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Audio"
$val = Get-ItemProperty -Path $path -Name "DisableProtectedAudioDG" -ErrorAction SilentlyContinue
if (-not $val -or $val.DisableProtectedAudioDG -ne 1) {
    Set-ItemProperty -Path $path -Name "DisableProtectedAudioDG" -Value 1 -Type DWord -Force
    Write-Output "FIXED"
} else {
    Write-Output "OK"
}
''';
    final result = await _runPowerShell(script);
    if (result.trim() == 'FIXED') {
      _log.info('DisableProtectedAudioDG was reset, re-applied');
    }
  }

  Future<List<ApoEndpointInfo>> listRenderEndpoints() async {
    // Read-only enumeration. PS is fine here; no ownership needed.
    final script = r'''
$renderPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"
$viperClsid = "{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}"
function HasViper($v) {
    if ($null -eq $v) { return $false }
    return (@($v) -contains $viperClsid)
}
$results = @()
foreach ($ep in Get-ChildItem $renderPath) {
    $props = Get-ItemProperty $ep.PSPath -ErrorAction SilentlyContinue
    $state = $props.DeviceState
    if ($state -ne 1) { continue }
    $propPath = "$($ep.PSPath)\Properties"
    $epProps = Get-ItemProperty $propPath -ErrorAction SilentlyContinue
    $name = $epProps.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'
    if (-not $name) { $name = $epProps.'{a45c254e-df1c-4efd-8020-67d146a850e0},2' }
    if (-not $name) { $name = "Unknown" }
    $fxPath = "$($ep.PSPath)\FxProperties"
    $registered = $false
    $mode = ""
    if (Test-Path $fxPath) {
        $fxProps = Get-ItemProperty $fxPath -ErrorAction SilentlyContinue
        $lfx = $fxProps.'{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},1'
        $gfx = $fxProps.'{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},2'
        $sfx = $fxProps.'{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5'
        $mfx = $fxProps.'{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},6'
        $compSfx = $fxProps.'{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13'
        $compMfx = $fxProps.'{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14'
        $hasLfx = HasViper $lfx
        $hasGfx = HasViper $gfx
        $hasSfx = (HasViper $sfx) -or (HasViper $compSfx)
        $hasMfx = (HasViper $mfx) -or (HasViper $compMfx)
        $registered = $hasLfx -or $hasGfx -or $hasSfx -or $hasMfx
        if ($hasLfx -and $hasGfx) { $mode = "lfx_gfx" }
        elseif ($hasGfx) { $mode = "gfx" }
        elseif ($hasSfx -and $hasMfx) { $mode = "sfx_mfx" }
        elseif ($hasMfx) { $mode = "mfx" }
        elseif ($registered) { $mode = "sfx_mfx" }
    }
    $results += @{ id = $ep.PSChildName; name = $name; registered = $registered; mode = $mode }
}
$results | ConvertTo-Json -Compress
''';
    final result = await _runPowerShell(script);
    if (result.isEmpty || result == 'null') return [];
    final decoded = jsonDecode(result);
    final list = decoded is List ? decoded : [decoded];
    return list.map((e) {
      final m = e as Map<String, dynamic>;
      return ApoEndpointInfo(
        id: m['id'] as String,
        name: m['name'] as String,
        registered: m['registered'] as bool,
        mode: (m['mode'] as String?) ?? '',
      );
    }).toList();
  }

  Future<bool> registerOnAllEndpoints() async {
    _log.info('Registering on all endpoints');
    // APO metadata keys live under HKLM\SOFTWARE\Classes - admin-writable, no
    // TrustedInstaller involvement. Keep PS for these.
    await _runPowerShell(r'''
$viperClsid = "{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}"
$viperRegPath = "HKLM:\SOFTWARE\ViPER4Windows"
New-Item -Path $viperRegPath -Force -ErrorAction SilentlyContinue | Out-Null

$apoRegPath = "HKLM:\SOFTWARE\Classes\AudioEngine\AudioProcessingObjects\$viperClsid"
New-Item -Path $apoRegPath -Force -ErrorAction SilentlyContinue | Out-Null
Set-ItemProperty -Path $apoRegPath -Name "FriendlyName" -Value "ViPER4Windows Audio Effect" -Type String -Force
Set-ItemProperty -Path $apoRegPath -Name "Copyright" -Value "ViPER4Windows" -Type String -Force
Set-ItemProperty -Path $apoRegPath -Name "MajorVersion" -Value 1 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "MinorVersion" -Value 0 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "Flags" -Value 15 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "MinInputConnections" -Value 1 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "MaxInputConnections" -Value 1 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "MinOutputConnections" -Value 1 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "MaxOutputConnections" -Value 1 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "MaxInstances" -Value 0xFFFFFFFF -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "NumAPOInterfaces" -Value 1 -Type DWord -Force
Set-ItemProperty -Path $apoRegPath -Name "APOInterface0" -Value "{FD7F2B29-24D0-4B5C-B177-592C39F9CA10}" -Type String -Force
''');

    final endpoints = await listRenderEndpoints();
    var count = 0;
    for (final ep in endpoints) {
      if (await registerOnEndpoint(ep.id)) {
        count++;
      }
    }
    await _restartAudioService();
    return count > 0;
  }

  Future<bool> registerOnEndpoint(
    String endpointId, {
    String mode = ApoRegistrationMode.sfxMfx,
  }) async {
    _log.info('Registering endpoint: $endpointId (mode=$mode)');
    try {
      final ok = await _nativeChannel.invokeMethod<bool>('registerEndpoint', {
        'endpoint_id': endpointId,
        'mode': mode,
      });
      if (ok == true) {
        await _restartAudioService();
        return true;
      }
      return false;
    } on PlatformException catch (e) {
      _log.error('registerEndpoint native failed: ${e.code} ${e.message}');
      return false;
    }
  }

  Future<bool> unregisterEndpoint(String endpointId) async {
    _log.info('Unregistering endpoint: $endpointId');
    try {
      final ok = await _nativeChannel.invokeMethod<bool>('unregisterEndpoint', {
        'endpoint_id': endpointId,
      });
      if (ok == true) {
        await _restartAudioService();
        return true;
      }
      return false;
    } on PlatformException catch (e) {
      _log.error('unregisterEndpoint native failed: ${e.code} ${e.message}');
      return false;
    }
  }

  /// Restarts the Windows audio stack so a changed registration is used
  /// without a reboot.
  ///
  /// AudioEndpointBuilder caches each endpoint's effect properties, so
  /// restarting Audiosrv alone can leave the old registration in force.
  /// Stop-Service waits for the service to stop and, with -Force, never
  /// prompts about dependent services.
  Future<void> _restartAudioService() async {
    await _runPowerShell(r'''
Stop-Service -Name Audiosrv -Force -ErrorAction SilentlyContinue
Stop-Service -Name AudioEndpointBuilder -Force -ErrorAction SilentlyContinue
Start-Service -Name AudioEndpointBuilder -ErrorAction SilentlyContinue
Start-Service -Name Audiosrv -ErrorAction SilentlyContinue
''');
  }

  /// Creates the driver's log folder and lets the audio engine write to it.
  ///
  /// The driver logs to %ProgramData%\ViPER4Windows from inside audiodg. A
  /// sandboxed audiodg can neither create that folder nor write to one with
  /// default permissions, which left no log at all.
  Future<void> ensureDriverLogFolder() async {
    await _runPowerShell(r'''
$dir = Join-Path $env:ProgramData "ViPER4Windows"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
icacls $dir /grant "*S-1-5-19:(OI)(CI)M" "*S-1-15-2-1:(OI)(CI)M" "*S-1-15-2-2:(OI)(CI)M" /C /Q | Out-Null
icacls $dir /setintegritylevel "(OI)(CI)L" /C /Q | Out-Null
''');
  }

  Future<String> _runPowerShell(String script, {List<String>? args}) async {
    final appData = Platform.environment['APPDATA'] ?? '';
    final scriptDir = '$appData\\ViPER4Windows';
    Directory(scriptDir).createSync(recursive: true);
    // Unique per-call name avoids "file not found" when concurrent callers
    // (list endpoints + DG check + register-all) share the same temp path.
    final tag = DateTime.now().microsecondsSinceEpoch;
    final scriptFile = File('$scriptDir\\apo_reg_$tag.ps1');
    scriptFile.writeAsStringSync(script);
    final psArgs = [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptFile.path,
      ...?args,
    ];
    final result = await Process.run(
      'powershell',
      psArgs,
      stdoutEncoding: const SystemEncoding(),
      stderrEncoding: const SystemEncoding(),
    );
    try {
      scriptFile.deleteSync();
    } catch (_) {}
    final stderr = (result.stderr as String).trim();
    if (stderr.isNotEmpty) {
      _log.error('PowerShell stderr: $stderr');
    }
    return (result.stdout as String).trim();
  }
}

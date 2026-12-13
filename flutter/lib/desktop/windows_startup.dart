import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../common.dart';

String? get _startupShortcut {
  final roaming = Platform.environment['APPDATA'];
  if (roaming == null) return null;
  return path.join(roaming, 'Microsoft', 'Windows', 'Start Menu', 'Programs',
      'Startup', 'A-SERVICE Remote.lnk');
}

bool get showPortableStartupOption =>
    isWindows &&
    Platform.environment['ASERVICE_GUEST'] != '1' &&
    (Platform.environment['ASERVICE_PORTABLE_PATH']?.isNotEmpty ?? false) &&
    _startupShortcut != null;

class PortableStartupOption extends StatefulWidget {
  const PortableStartupOption({super.key});

  @override
  State<PortableStartupOption> createState() => _PortableStartupOptionState();
}

class _PortableStartupOptionState extends State<PortableStartupOption> {
  bool _saving = false;

  Future<void> _setEnabled(bool enabled) async {
    final launcher = Platform.environment['ASERVICE_PORTABLE_PATH'];
    final shortcut = _startupShortcut;
    final windows = Platform.environment['SystemRoot'];
    if (launcher == null || shortcut == null || windows == null) return;
    setState(() => _saving = true);
    try {
      if (enabled) {
        final powershell = path.join(
            windows, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
        final result = await Process.run(
          powershell,
          [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            r'''
$ErrorActionPreference = 'Stop'
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($env:ASERVICE_STARTUP_LINK)
$link.TargetPath = $env:ASERVICE_PORTABLE_PATH
$link.Arguments = '--a-service-start-minimized'
$link.Description = 'Start A-SERVICE Remote minimized when signing in'
$link.Save()
''',
          ],
          environment: {'ASERVICE_STARTUP_LINK': shortcut},
        );
        if (result.exitCode != 0 || !await File(shortcut).exists()) {
          throw FileSystemException(
              'Could not create startup shortcut', shortcut);
        }
      } else {
        final file = File(shortcut);
        if (await file.exists()) await file.delete();
      }
    } catch (error) {
      debugPrint('Could not update Windows startup shortcut: $error');
      if (mounted) showToast(translate('Failed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shortcut = _startupShortcut;
    final enabled = shortcut != null && File(shortcut).existsSync();
    return CheckboxListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(translate('Start minimized when signing in to Windows')),
      value: enabled,
      onChanged: _saving ? null : (value) => _setEnabled(value == true),
    );
  }
}

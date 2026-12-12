import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

bool get canLaunchWindowsSandbox =>
    Platform.isWindows &&
    Platform.environment['ASERVICE_GUEST'] != '1' &&
    (Platform.environment['ASERVICE_PORTABLE_PATH']?.isNotEmpty ?? false);

Future<void> launchWindowsSandbox() async {
  final environment = Platform.environment;
  final portable = environment['ASERVICE_PORTABLE_PATH'];
  final windows = environment['SystemRoot'];
  if (!canLaunchWindowsSandbox || portable == null || windows == null) return;

  final sandbox = path.join(windows, 'System32', 'WindowsSandbox.exe');
  if (!await File(sandbox).exists()) {
    throw const FileSystemException(
        'Enable Windows Sandbox in Windows Features.');
  }

  final staging = await Directory.systemTemp.createTemp('A-Service-Sandbox-');
  try {
    final payload =
        await Directory(path.join(staging.path, 'Payload')).create();
    await File(portable)
        .copy(path.join(payload.path, 'A-Service_Remote_x64.exe'));
    final hostFolder = const HtmlEscape().convert(payload.path);
    final config = File(path.join(staging.path, 'A-Service.wsb'));
    await config.writeAsString(_configuration(hostFolder));
    await Process.start(sandbox, [config.path],
        mode: ProcessStartMode.detached);
  } catch (_) {
    await staging.delete(recursive: true);
    rethrow;
  }
}

String _configuration(String hostFolder) => '''
<Configuration>
  <Networking>Enable</Networking>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <MappedFolders>
    <MappedFolder>
      <HostFolder>$hostFolder</HostFolder>
      <SandboxFolder>C:\\ASERVICE</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
  </MappedFolders>
  <LogonCommand>
    <Command>cmd.exe /d /c set ASERVICE_GUEST=1&amp;&amp; copy /y C:\\ASERVICE\\A-Service_Remote_x64.exe C:\\Users\\WDAGUtilityAccount\\A-Service_Remote_x64.exe &amp;&amp; start C:\\Users\\WDAGUtilityAccount\\A-Service_Remote_x64.exe</Command>
  </LogonCommand>
</Configuration>
''';

import 'package:dartssh2/dartssh2.dart';

import 'pve_vm_monitor.dart';

/// One inexpensive Proxmox identity check per live SSH transport.
class PveVmDetection {
  static const command = pveDetectionCommand;

  static final Expando<Future<bool>> _byClient = Expando<Future<bool>>();

  static Future<bool> detect(SSHClient client) =>
      detectWith(client, (command) => runPveCommand(client, command));

  /// The runner seam also verifies that connection prewarm and detail reads
  /// await the same pending check.
  static Future<bool> detectWith(Object client, PveCommandRunner runCommand) {
    final existing = _byClient[client];
    if (existing != null) return existing;
    final pending = _probe(client, runCommand);
    _byClient[client] = pending;
    return pending;
  }

  static Future<bool> _probe(Object client, PveCommandRunner runCommand) async {
    try {
      final result = await runCommand(command);
      return result.exitCode == 0;
    } catch (_) {
      // A transport failure is not evidence that the host is not Proxmox.
      _byClient[client] = null;
      rethrow;
    }
  }
}

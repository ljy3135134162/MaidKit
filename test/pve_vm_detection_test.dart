import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:maid_kit/servers/pve_vm_detection.dart';
import 'package:maid_kit/servers/pve_vm_monitor.dart';

void main() {
  test('connection prewarm and detail share one pending detection', () async {
    final client = Object();
    final pending = Completer<PveCommandResult>();
    var calls = 0;
    Future<PveCommandResult> run(String command) {
      expect(command, pveDetectionCommand);
      calls++;
      return pending.future;
    }

    final prewarm = PveVmDetection.detectWith(client, run);
    final detail = PveVmDetection.detectWith(client, run);
    expect(calls, 1);
    pending.complete(const PveCommandResult('', 0));
    expect(await prewarm, isTrue);
    expect(await detail, isTrue);
    expect(await PveVmDetection.detectWith(client, run), isTrue);
    expect(calls, 1);
  });

  test(
    'explicit non-PVE result caches and transport failure retries',
    () async {
      final nonPve = Object();
      var calls = 0;
      Future<PveCommandResult> notPve(String command) async {
        calls++;
        return const PveCommandResult('', 1);
      }

      expect(await PveVmDetection.detectWith(nonPve, notPve), isFalse);
      expect(await PveVmDetection.detectWith(nonPve, notPve), isFalse);
      expect(calls, 1);

      final interrupted = Object();
      var attempts = 0;
      Future<PveCommandResult> flaky(String command) async {
        attempts++;
        if (attempts == 1) throw StateError('transport closed');
        return const PveCommandResult('', 0);
      }

      await expectLater(
        PveVmDetection.detectWith(interrupted, flaky),
        throwsStateError,
      );
      expect(await PveVmDetection.detectWith(interrupted, flaky), isTrue);
      expect(attempts, 2);
    },
  );
}

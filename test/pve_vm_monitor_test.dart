import 'dart:convert';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:maid_kit/servers/pve_vm_monitor.dart';

void main() {
  const resources = '''[
    {"type":"qemu","node":"lab-node","vmid":100,"name":"demo-web","status":"running","cpu":0.15,"mem":4294967296,"maxmem":8589934592,"diskread":1024,"diskwrite":2048,"netin":4096,"netout":8192},
    {"type":"qemu","node":"lab-node","vmid":102,"name":"demo-worker","status":"running","cpu":0.24,"mem":9663676416,"maxmem":8589934592,"diskread":1234,"diskwrite":5678,"netin":9000,"netout":10000},
    {"type":"qemu","node":"remote-node","vmid":104,"name":"other-node","status":"running"},
    {"type":"lxc","node":"lab-node","vmid":101,"name":"container","status":"running"}
  ]''';
  const gpu = '0, Demo GPU X, 37, 3072, 8192, 55, 120.5\n';

  test(
    'collects only local QEMU VMs and guest GPU data through fixed commands',
    () async {
      final commands = <String>[];
      var now = DateTime(2027, 1, 1);
      final monitor = PveVmMonitor(
        now: () => now,
        detectPve: () async => true,
        runCommand: (command) async {
          commands.add(command);
          if (command == 'hostname -s') {
            return const PveCommandResult('lab-node\n', 0);
          }
          if (command.startsWith('pvesh get /cluster/resources')) {
            return const PveCommandResult(resources, 0);
          }
          if (command.contains('qm config 100')) {
            return const PveCommandResult('agent: 1\n', 0);
          }
          if (command.contains('qm config 102')) {
            return const PveCommandResult(
              'agent: enabled=1\nhostpci0: 0000:01:00.0,pcie=1\nhostpci1: 0000:01:00.1,pcie=1\n',
              0,
            );
          }
          if (command.startsWith('qm guest exec 102')) {
            return PveCommandResult(
              jsonEncode({'exitcode': 0, 'exited': 1, 'out-data': gpu}),
              0,
            );
          }
          throw StateError('Unexpected command: $command');
        },
      );

      final first = (await monitor.collect())!;
      expect(first.map((vm) => vm.vmid), [100, 102]);
      expect(first[1].cpuPercent, 24);
      expect(first[1].memoryBytes, greaterThan(first[1].maxMemoryBytes!));
      expect(first[1].passthroughCount, 2);
      expect(first[1].gpus.single.name, 'Demo GPU X');
      expect(first[1].gpus.single.memoryUsedKb, 3072 * 1024);
      expect(first[1].gpus.single.powerWatts, 120.5);
      expect(
        commands.where((command) => command.contains('qm config')),
        hasLength(2),
      );
      expect(
        commands.where((command) => command.contains('qm guest exec')),
        hasLength(1),
      );
      expect(
        commands.any(
          (command) => command.contains('104') || command.contains('101'),
        ),
        isFalse,
      );
      expect(
        commands
            .where((command) => command.contains('qm config'))
            .every(
              (command) =>
                  command.contains('awk') && command.contains('pipefail'),
            ),
        isTrue,
      );

      now = now.add(const Duration(seconds: 15));
      await monitor.collect();
      expect(
        commands.where((command) => command.contains('qm config')),
        hasLength(2),
      );
    },
  );

  test('missing PVE command is probed once', () async {
    final commands = <String>[];
    final monitor = PveVmMonitor(
      runCommand: (command) async {
        commands.add(command);
        expect(command, pveDetectionCommand);
        return const PveCommandResult('', 1);
      },
    );
    expect(await monitor.collect(), isNull);
    expect(await monitor.collect(), isNull);
    expect(commands, hasLength(1));
  });

  test('VM config failure does not hide other VMs', () async {
    final monitor = PveVmMonitor(
      detectPve: () async => true,
      runCommand: (command) async {
        if (command == 'hostname -s') {
          return const PveCommandResult('lab-node\n', 0);
        }
        if (command.startsWith('pvesh')) {
          return const PveCommandResult(resources, 0);
        }
        if (command.contains('qm config 100')) {
          return const PveCommandResult('', 2);
        }
        if (command.contains('qm config 102')) {
          return const PveCommandResult(
            'agent: 0\nhostpci0: 0000:01:00.0\n',
            0,
          );
        }
        throw StateError(command);
      },
    );
    final vms = (await monitor.collect())!;
    expect(vms, hasLength(2));
    expect(vms[0].configIssueKey, 'pveVmConfigUnavailable');
    expect(vms[1].gpuIssueKey, 'pveGuestAgentUnavailable');
  });

  test(
    'ambiguous guest result does not dispatch another guest command',
    () async {
      var guestCalls = 0;
      final monitor = PveVmMonitor(
        detectPve: () async => true,
        runCommand: (command) async {
          if (command == 'hostname -s') {
            return const PveCommandResult('lab-node\n', 0);
          }
          if (command.startsWith('pvesh')) {
            return const PveCommandResult(resources, 0);
          }
          if (command.contains('qm config 100')) {
            return const PveCommandResult('', 0);
          }
          if (command.contains('qm config 102')) {
            return const PveCommandResult(
              'agent: 1\nhostpci0: 0000:01:00.0\n',
              0,
            );
          }
          if (command.startsWith('qm guest exec 102')) {
            guestCalls++;
            throw StateError('transport closed after dispatch');
          }
          throw StateError(command);
        },
      );
      expect((await monitor.collect())![1].gpuIssueKey, 'pveGpuQueryUncertain');
      expect((await monitor.collect())![1].gpuIssueKey, 'pveGpuQueryUncertain');
      expect(guestCalls, 1);
    },
  );

  test(
    'collection stops before guest command when page becomes hidden',
    () async {
      var visible = true;
      final commands = <String>[];
      final monitor = PveVmMonitor(
        canCollect: () => visible,
        detectPve: () async => true,
        runCommand: (command) async {
          commands.add(command);
          if (command == 'hostname -s') {
            return const PveCommandResult('lab-node\n', 0);
          }
          if (command.startsWith('pvesh')) {
            return const PveCommandResult(resources, 0);
          }
          if (command.contains('qm config 100')) {
            return const PveCommandResult('', 0);
          }
          if (command.contains('qm config 102')) {
            visible = false;
            return const PveCommandResult(
              'agent: 1\nhostpci0: 0000:01:00.0\n',
              0,
            );
          }
          throw StateError(command);
        },
      );
      await expectLater(
        monitor.collect(),
        throwsA(isA<PveCollectionCancelled>()),
      );
      expect(
        commands.any((command) => command.startsWith('qm guest exec')),
        isFalse,
      );
    },
  );

  test(
    'a PID-only guest result stays blocked after the detail is reopened',
    () async {
      var guestCalls = 0;
      Future<PveCommandResult> run(String command) async {
        if (command == 'hostname -s') {
          return const PveCommandResult('lab-node\n', 0);
        }
        if (command.startsWith('pvesh')) {
          return const PveCommandResult(resources, 0);
        }
        if (command.contains('qm config 100')) {
          return const PveCommandResult('', 0);
        }
        if (command.contains('qm config 102')) {
          return const PveCommandResult(
            'agent: 1\nhostpci0: 0000:01:00.0\n',
            0,
          );
        }
        if (command.startsWith('qm guest exec 102')) {
          guestCalls++;
          return const PveCommandResult('{"exited":0,"pid":1234}', 0);
        }
        throw StateError(command);
      }

      final first = PveVmMonitor(
        runCommand: run,
        serverId: 400102,
        detectPve: () async => true,
      );
      expect((await first.collect())![1].gpuIssueKey, 'pveGpuQueryUncertain');
      final reopened = PveVmMonitor(
        runCommand: run,
        serverId: 400102,
        detectPve: () async => true,
      );
      expect(
        (await reopened.collect())![1].gpuIssueKey,
        'pveGpuQueryUncertain',
      );
      expect(guestCalls, 1);
    },
  );

  test('two detail pages share one pending guest execution', () async {
    final guestStarted = Completer<void>();
    final releaseGuest = Completer<void>();
    var guestCalls = 0;
    Future<PveCommandResult> run(String command) async {
      if (command == 'hostname -s') {
        return const PveCommandResult('lab-node\n', 0);
      }
      if (command.startsWith('pvesh')) {
        return const PveCommandResult(resources, 0);
      }
      if (command.contains('qm config 100')) {
        return const PveCommandResult('', 0);
      }
      if (command.contains('qm config 102')) {
        return const PveCommandResult('agent: 1\nhostpci0: 0000:01:00.0\n', 0);
      }
      if (command.startsWith('qm guest exec 102')) {
        guestCalls++;
        guestStarted.complete();
        await releaseGuest.future;
        return PveCommandResult(
          jsonEncode({'exited': 1, 'exitcode': 0, 'out-data': gpu}),
          0,
        );
      }
      throw StateError(command);
    }

    final first = PveVmMonitor(
      runCommand: run,
      serverId: 400103,
      detectPve: () async => true,
    );
    final second = PveVmMonitor(
      runCommand: run,
      serverId: 400103,
      detectPve: () async => true,
    );
    final firstRead = first.collect();
    await guestStarted.future;
    expect((await second.collect())![1].gpuIssueKey, 'pveGpuQueryPending');
    expect(guestCalls, 1);
    releaseGuest.complete();
    expect((await firstRead)![1].gpus, hasLength(1));
  });

  test('a completed guest failure cools down before a fresh query', () async {
    var now = DateTime(2027, 1, 1);
    var guestCalls = 0;
    final monitor = PveVmMonitor(
      now: () => now,
      detectPve: () async => true,
      runCommand: (command) async {
        if (command == 'hostname -s') {
          return const PveCommandResult('lab-node\n', 0);
        }
        if (command.startsWith('pvesh')) {
          return const PveCommandResult(resources, 0);
        }
        if (command.contains('qm config 100')) {
          return const PveCommandResult('', 0);
        }
        if (command.contains('qm config 102')) {
          return const PveCommandResult(
            'agent: 1\nhostpci0: 0000:01:00.0\n',
            0,
          );
        }
        if (command.startsWith('qm guest exec 102')) {
          guestCalls++;
          return PveCommandResult(
            jsonEncode({
              'exited': 1,
              'exitcode': guestCalls == 1 ? 1 : 0,
              'out-data': guestCalls == 1 ? '' : gpu,
            }),
            0,
          );
        }
        throw StateError(command);
      },
    );
    expect((await monitor.collect())![1].gpuIssueKey, 'pveGpuUnavailable');
    now = now.add(const Duration(seconds: 30));
    await monitor.collect();
    expect(guestCalls, 1);
    now = now.add(const Duration(seconds: 31));
    expect((await monitor.collect())![1].gpus, hasLength(1));
    expect(guestCalls, 2);
  });

  test(
    'publishes local VM list before delayed configuration and GPU',
    () async {
      final delayedConfig = Completer<PveCommandResult>();
      final firstList = Completer<void>();
      final events = <List<PveVmSnapshot>>[];
      var detected = false;
      final monitor = PveVmMonitor(
        detectPve: () async => true,
        runCommand: (command) async {
          if (command == 'hostname -s') {
            return const PveCommandResult('lab-node\n', 0);
          }
          if (command.startsWith('pvesh')) {
            return const PveCommandResult(resources, 0);
          }
          if (command.contains('qm config 100')) return delayedConfig.future;
          if (command.contains('qm config 102')) {
            return const PveCommandResult(
              'agent: 1\nhostpci0: 0000:01:00.0\n',
              0,
            );
          }
          if (command.startsWith('qm guest exec 102')) {
            return PveCommandResult(
              jsonEncode({'exited': 1, 'exitcode': 0, 'out-data': gpu}),
              0,
            );
          }
          throw StateError(command);
        },
      );
      final pending = monitor.collect(
        onDetected: () => detected = true,
        onPartial: (vms) {
          events.add(vms);
          if (!firstList.isCompleted) firstList.complete();
        },
      );
      await firstList.future;
      expect(detected, isTrue);
      expect(events.single.map((vm) => vm.vmid), [100, 102]);
      expect(events.single.every((vm) => vm.detailsPending), isTrue);
      expect(events.single[1].gpus, isEmpty);
      delayedConfig.complete(const PveCommandResult('agent: 1\n', 0));
      final finalList = (await pending)!;
      expect(finalList[1].detailsPending, isFalse);
      expect(finalList[1].gpus.single.name, 'Demo GPU X');
      expect(events.length, 3);
      expect(
        events.every((vms) => vms[0].collectedAt == vms[1].collectedAt),
        isTrue,
      );
    },
  );
}

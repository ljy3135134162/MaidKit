import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:maid_kit/servers/pve_vm_guest_reader.dart';
import 'package:maid_kit/servers/pve_vm_monitor.dart';

void main() {
  PveCommandResult completed(String output) => PveCommandResult(
    jsonEncode({'exited': 1, 'exitcode': 0, 'out-data': output}),
    0,
  );

  test('fixed commands use only numeric VMID and safe columns', () {
    expect(
      () => pveVmGuestCommand(0, PveGuestKind.processes),
      throwsArgumentError,
    );
    final process = pveVmGuestCommand(102, PveGuestKind.processes);
    final service = pveVmGuestCommand(102, PveGuestKind.services);
    final docker = pveVmGuestCommand(102, PveGuestKind.docker);
    expect(process, contains('pid=,comm=,%cpu=,%mem=,rss='));
    expect(process, isNot(contains('args')));
    expect(process, contains('NR<=4096'));
    expect(service, contains(r'print $1, $3, $4'));
    expect(service, isNot(contains('Description')));
    expect(docker, contains("'{{.ID}}|{{.Names}}|{{.Status}}'"));
    expect(docker, isNot(contains('Images')));
  });

  test('process and service reads parse only bounded safe fields', () async {
    final commands = <String>[];
    final reader = PveVmGuestReader(
      serverId: 9001,
      runCommand: (command) async {
        commands.add(command);
        if (command == pveVmGuestCommand(102, PveGuestKind.processes)) {
          return completed(
            '42 nginx 12.5 0.4 4096\n43 postgres 1.2 1.0 8192\n',
          );
        }
        if (command == pveVmGuestCommand(102, PveGuestKind.services)) {
          return completed(
            'nginx.service active running\n'
            'docker.service active running\n'
            'podman.service inactive dead\n',
          );
        }
        if (command == pveVmGuestCommand(102, PveGuestKind.docker)) {
          return completed('abc123|web|Up 2 hours\n');
        }
        throw StateError('Unexpected command');
      },
    );
    final processes = (await reader.processes(102)).data!;
    expect(processes.map((row) => row.comm), ['nginx', 'postgres']);
    expect(processes.first.pid, 42);
    expect(processes.first.cpuPercent, 12.5);
    final services = (await reader.services(102)).data!;
    expect(services.first.unit, 'nginx.service');
    final containers = (await reader.containers(102)).data!;
    expect(containers.single.name, 'web');
    expect(containers.single.status, 'Up 2 hours');
    expect(
      commands,
      isNot(contains(pveVmGuestCommand(102, PveGuestKind.podman))),
    );
    expect(
      commands.where(
        (command) => command == pveVmGuestCommand(102, PveGuestKind.services),
      ),
      hasLength(1),
    );
  });

  test('inactive engines are not queried', () async {
    final commands = <String>[];
    final reader = PveVmGuestReader(
      serverId: 9002,
      runCommand: (command) async {
        commands.add(command);
        return completed(
          'docker.service inactive dead\npodman.socket active listening\n',
        );
      },
    );
    final result = await reader.containers(102);
    expect(result.data, isEmpty);
    expect(result.issueKey, 'pveNoActiveContainerEngine');
    expect(commands, [pveVmGuestCommand(102, PveGuestKind.services)]);
  });

  test('PID-only result remains blocked across reader instances', () async {
    var calls = 0;
    Future<PveCommandResult> run(String command) async {
      calls++;
      return const PveCommandResult('{"exited":0,"pid":55}', 0);
    }

    final first = PveVmGuestReader(serverId: 9003, runCommand: run);
    final second = PveVmGuestReader(serverId: 9003, runCommand: run);
    expect((await first.processes(102)).issueKey, 'pveGuestQueryUncertain');
    expect((await second.processes(102)).issueKey, 'pveGuestQueryUncertain');
    expect(calls, 1);
  });

  test('changed target stops dispatch before a second guest command', () async {
    var selected = true;
    final commands = <String>[];
    final reader = PveVmGuestReader(
      serverId: 9004,
      canRead: (_) => selected,
      runCommand: (command) async {
        commands.add(command);
        selected = false;
        return completed('docker.service active running\n');
      },
    );
    final result = await reader.containers(102);
    expect(result.issueKey, 'pveGuestUnavailable');
    expect(commands, [pveVmGuestCommand(102, PveGuestKind.services)]);
  });
}

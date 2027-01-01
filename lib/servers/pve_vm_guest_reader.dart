import 'dart:convert';

import 'pve_vm_monitor.dart';

enum PveGuestKind { processes, services, docker, podman }

const _processScript =
    "/usr/bin/ps -eo pid=,comm=,%cpu=,%mem=,rss= --sort=-%cpu | "
    "/usr/bin/awk 'NR<=4096 {print}'";
const _serviceScript =
    '/usr/bin/systemctl list-units --type=service --all --no-legend --plain --no-pager | '
    "/usr/bin/awk 'NR<=4096 {print \$1, \$3, \$4}'";
const _containerFormat = '{{.ID}}|{{.Names}}|{{.Status}}';

/// Every guest command is fixed. The only interpolated value is a validated
/// numeric VMID; names, prompts and model output never enter a guest shell.
String pveVmGuestCommand(int vmid, PveGuestKind kind) {
  if (vmid <= 0) throw ArgumentError.value(vmid, 'vmid');
  final prefix = 'qm guest exec $vmid --timeout 12 -- ';
  return switch (kind) {
    PveGuestKind.processes =>
      '$prefix/usr/bin/bash -o pipefail -c ${_shellQuote(_processScript)}',
    PveGuestKind.services =>
      '$prefix/usr/bin/bash -o pipefail -c ${_shellQuote(_serviceScript)}',
    PveGuestKind.docker =>
      '$prefix/usr/bin/docker ps --format ${_shellQuote(_containerFormat)}',
    PveGuestKind.podman =>
      '$prefix/usr/bin/podman ps --format ${_shellQuote(_containerFormat)}',
  };
}

String _shellQuote(String value) => "'${value.replaceAll("'", "'\\''")}'";

class PveGuestResult<T> {
  const PveGuestResult({this.data, this.issueKey, this.truncated = false});

  final T? data;
  final String? issueKey;
  final bool truncated;
}

class PveGuestProcess {
  const PveGuestProcess({
    required this.pid,
    required this.comm,
    required this.cpuPercent,
    required this.memoryPercent,
    required this.rssKb,
  });

  final int pid;
  final String comm;
  final double? cpuPercent;
  final double? memoryPercent;
  final int? rssKb;
}

class PveGuestService {
  const PveGuestService(this.unit, this.active, this.sub);

  final String unit;
  final String active;
  final String sub;
}

class PveGuestContainer {
  const PveGuestContainer(this.engine, this.id, this.name, this.status);

  final String engine;
  final String id;
  final String name;
  final String status;
}

/// QGA reads share a process-local guard across pages and SSH reconnects.
/// Ambiguous dispatches stay blocked until the application restarts.
class PveVmGuestReader {
  PveVmGuestReader({
    required this.serverId,
    required this.runCommand,
    this.canRead,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final int serverId;
  final PveCommandRunner runCommand;
  final bool Function(int vmid)? canRead;
  final DateTime Function() _now;

  static final Map<(int, int, PveGuestKind), _GuestAttempt> _attempts = {};

  Future<PveGuestResult<List<PveGuestProcess>>> processes(int vmid) async {
    final raw = await _read(vmid, PveGuestKind.processes);
    if (raw.output == null) return PveGuestResult(issueKey: raw.issueKey);
    final lines = raw.output!
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final parsed = <PveGuestProcess>[];
    final pattern = RegExp(
      r'^\s*(\d+)\s+(.+?)\s+([\d.]+)\s+([\d.]+)\s+(\d+)\s*$',
    );
    for (final line in lines.take(4096)) {
      final match = pattern.firstMatch(line);
      if (match == null) continue;
      final pid = int.tryParse(match.group(1)!);
      if (pid == null) continue;
      parsed.add(
        PveGuestProcess(
          pid: pid,
          comm: match.group(2)!,
          cpuPercent: double.tryParse(match.group(3)!),
          memoryPercent: double.tryParse(match.group(4)!),
          rssKb: int.tryParse(match.group(5)!),
        ),
      );
    }
    return PveGuestResult(data: parsed, truncated: lines.length >= 4096);
  }

  Future<PveGuestResult<List<PveGuestService>>> services(int vmid) async {
    final raw = await _read(vmid, PveGuestKind.services);
    if (raw.output == null) return PveGuestResult(issueKey: raw.issueKey);
    final lines = raw.output!
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final parsed = <PveGuestService>[];
    for (final line in lines.take(4096)) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length != 3 || !fields[0].endsWith('.service')) continue;
      parsed.add(PveGuestService(fields[0], fields[1], fields[2]));
    }
    return PveGuestResult(data: parsed, truncated: lines.length >= 4096);
  }

  Future<PveGuestResult<List<PveGuestContainer>>> containers(int vmid) async {
    final serviceResult = await services(vmid);
    final serviceRows = serviceResult.data;
    if (serviceRows == null) {
      return PveGuestResult(issueKey: serviceResult.issueKey);
    }
    final active = serviceRows
        .where(
          (service) => service.active == 'active' && service.sub == 'running',
        )
        .map((service) => service.unit)
        .toSet();
    final engines = <(PveGuestKind, String)>[
      if (active.contains('docker.service')) (PveGuestKind.docker, 'docker'),
      if (active.contains('podman.service')) (PveGuestKind.podman, 'podman'),
    ];
    if (engines.isEmpty) {
      return const PveGuestResult(
        data: [],
        issueKey: 'pveNoActiveContainerEngine',
      );
    }
    final result = <PveGuestContainer>[];
    String? issue;
    var truncated = serviceResult.truncated;
    for (final (kind, engine) in engines) {
      final raw = await _read(vmid, kind);
      if (raw.output == null) {
        issue ??= raw.issueKey;
        continue;
      }
      final lines = raw.output!
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .toList();
      truncated |= lines.length > 80;
      for (final line in lines.take(80)) {
        final fields = line.split('|');
        if (fields.length != 3) continue;
        result.add(PveGuestContainer(engine, fields[0], fields[1], fields[2]));
      }
    }
    return PveGuestResult(data: result, issueKey: issue, truncated: truncated);
  }

  Future<_GuestRaw> _read(int vmid, PveGuestKind kind) async {
    if (serverId <= 0 || vmid <= 0 || canRead != null && !canRead!(vmid)) {
      return const _GuestRaw(issueKey: 'pveGuestUnavailable');
    }
    final key = (serverId, vmid, kind);
    final attempt = _attempts.putIfAbsent(key, _GuestAttempt.new);
    if (attempt.inFlight) {
      return const _GuestRaw(issueKey: 'pveGuestQueryPending');
    }
    if (attempt.uncertain) {
      return const _GuestRaw(issueKey: 'pveGuestQueryUncertain');
    }
    final now = _now();
    if (attempt.cachedAt != null &&
        now.difference(attempt.cachedAt!) < const Duration(seconds: 15)) {
      return _GuestRaw(output: attempt.cachedOutput);
    }
    if (attempt.retryAfter != null && now.isBefore(attempt.retryAfter!)) {
      return const _GuestRaw(issueKey: 'pveGuestUnavailable');
    }
    attempt.inFlight = true;
    try {
      if (canRead != null && !canRead!(vmid)) {
        return const _GuestRaw(issueKey: 'pveGuestUnavailable');
      }
      final command = pveVmGuestCommand(vmid, kind);
      final result = await runCommand(command);
      if (result.exitCode != 0) {
        attempt.uncertain = true;
        return const _GuestRaw(issueKey: 'pveGuestQueryUncertain');
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(result.stdout);
      } on FormatException {
        attempt.uncertain = true;
        return const _GuestRaw(issueKey: 'pveGuestQueryUncertain');
      }
      if (decoded is! Map<String, dynamic> || decoded['exited'] != 1) {
        attempt.uncertain = true;
        return const _GuestRaw(issueKey: 'pveGuestQueryUncertain');
      }
      if (decoded['exitcode'] != 0 || decoded['out-data'] is! String) {
        attempt.retryAfter = now.add(const Duration(minutes: 1));
        return const _GuestRaw(issueKey: 'pveGuestUnavailable');
      }
      final output = decoded['out-data'] as String;
      if (utf8.encode(output).length > 512 * 1024) {
        attempt.retryAfter = now.add(const Duration(minutes: 1));
        return const _GuestRaw(issueKey: 'pveGuestOutputLimit');
      }
      attempt.cachedAt = now;
      attempt.cachedOutput = output;
      attempt.retryAfter = null;
      return _GuestRaw(output: output);
    } catch (_) {
      attempt.uncertain = true;
      return const _GuestRaw(issueKey: 'pveGuestQueryUncertain');
    } finally {
      attempt.inFlight = false;
    }
  }
}

class _GuestAttempt {
  bool inFlight = false;
  bool uncertain = false;
  DateTime? cachedAt;
  DateTime? retryAfter;
  String? cachedOutput;
}

class _GuestRaw {
  const _GuestRaw({this.output, this.issueKey});

  final String? output;
  final String? issueKey;
}

import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

import 'server_metrics_collector.dart';
import 'server_models.dart';

typedef PveCommandRunner = Future<PveCommandResult> Function(String command);

const pveDetectionCommand =
    'command -v pvesh >/dev/null 2>&1 && test -d /etc/pve/local';

class PveCommandResult {
  const PveCommandResult(this.stdout, this.exitCode);

  final String stdout;
  final int exitCode;
}

class PveVmSnapshot {
  const PveVmSnapshot({
    required this.vmid,
    required this.name,
    required this.running,
    required this.cpuPercent,
    required this.memoryBytes,
    required this.maxMemoryBytes,
    required this.diskReadBytes,
    required this.diskWriteBytes,
    required this.networkInBytes,
    required this.networkOutBytes,
    required this.passthroughCount,
    required this.guestAgentEnabled,
    required this.gpus,
    required this.collectedAt,
    this.gpuIssueKey,
    this.configIssueKey,
    this.detailsPending = false,
  });

  final int vmid;
  final String name;
  final bool running;
  final double? cpuPercent;
  final int? memoryBytes;
  final int? maxMemoryBytes;
  final int? diskReadBytes;
  final int? diskWriteBytes;
  final int? networkInBytes;
  final int? networkOutBytes;
  final int passthroughCount;
  final bool guestAgentEnabled;
  final List<ServerGpuStats> gpus;
  final DateTime collectedAt;
  final String? gpuIssueKey;
  final String? configIssueKey;
  final bool detailsPending;

  PveVmSnapshot withDetails({
    required int passthroughCount,
    required bool guestAgentEnabled,
    required List<ServerGpuStats> gpus,
    String? gpuIssueKey,
    String? configIssueKey,
  }) => PveVmSnapshot(
    vmid: vmid,
    name: name,
    running: running,
    cpuPercent: cpuPercent,
    memoryBytes: memoryBytes,
    maxMemoryBytes: maxMemoryBytes,
    diskReadBytes: diskReadBytes,
    diskWriteBytes: diskWriteBytes,
    networkInBytes: networkInBytes,
    networkOutBytes: networkOutBytes,
    passthroughCount: passthroughCount,
    guestAgentEnabled: guestAgentEnabled,
    gpus: gpus,
    collectedAt: collectedAt,
    gpuIssueKey: gpuIssueKey,
    configIssueKey: configIssueKey,
  );

  /// Keeps the new PVE resource/status fields while a previous guest reading
  /// remains visible as an explicitly pending preview.
  PveVmSnapshot withPendingPreview(PveVmSnapshot previous) => PveVmSnapshot(
    vmid: vmid,
    name: name,
    running: running,
    cpuPercent: cpuPercent,
    memoryBytes: memoryBytes,
    maxMemoryBytes: maxMemoryBytes,
    diskReadBytes: diskReadBytes,
    diskWriteBytes: diskWriteBytes,
    networkInBytes: networkInBytes,
    networkOutBytes: networkOutBytes,
    passthroughCount: previous.passthroughCount,
    guestAgentEnabled: previous.guestAgentEnabled,
    gpus: running ? previous.gpus : const [],
    collectedAt: collectedAt,
    gpuIssueKey: previous.gpuIssueKey,
    configIssueKey: previous.configIssueKey,
    detailsPending: true,
  );
}

class PveVmMonitor {
  PveVmMonitor({
    required this.runCommand,
    this.canCollect,
    this.detectPve,
    int? serverId,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       _gpuQueries = serverId == null
           ? <int, _GpuQueryState>{}
           : _sharedGpuQueries.putIfAbsent(serverId, () => {});

  // A VM query can outlive its page or SSH session. Keep its outcome for this
  // application session so reopening the detail cannot silently dispatch it
  // again after a transport failure or a result containing only a PID.
  static final Map<int, Map<int, _GpuQueryState>> _sharedGpuQueries = {};

  final PveCommandRunner runCommand;
  final bool Function()? canCollect;
  final Future<bool> Function()? detectPve;
  final DateTime Function() _now;
  final Map<int, _PveVmConfig> _configCache = {};
  final Map<int, _GpuQueryState> _gpuQueries;
  String? _node;
  bool _pveDetected = false;
  bool _unsupported = false;
  bool? _isPve;

  bool get pveDetected => _isPve == true || _pveDetected;

  Future<bool> detect() async {
    if (_isPve != null) return _isPve!;
    final result = detectPve == null
        ? (await _command(pveDetectionCommand)).exitCode == 0
        : await detectPve!();
    _isPve = result;
    _unsupported = !result;
    _pveDetected = result;
    return result;
  }

  /// Returns null when the connected host has no Proxmox command interface.
  Future<List<PveVmSnapshot>?> collect({
    void Function()? onDetected,
    void Function(List<PveVmSnapshot> vms)? onPartial,
  }) async {
    if (_unsupported) return null;
    if (!await detect()) return null;
    onDetected?.call();
    final node = _node ?? await _readNode();
    if (node == null) return null;
    _node = node;
    final result = await _command(
      'pvesh get /cluster/resources --type vm --output-format json',
    );
    if (result.exitCode == 127) {
      _unsupported = true;
      return null;
    }
    _pveDetected = true;
    if (result.exitCode != 0) {
      throw const PveMonitorException('pveMonitorUnavailable');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(result.stdout);
    } on FormatException {
      throw const PveMonitorException('pveMonitorInvalidResponse');
    }
    if (decoded is! List) {
      throw const PveMonitorException('pveMonitorInvalidResponse');
    }
    final rows =
        decoded.whereType<Map<String, dynamic>>().where((row) {
          return row['type'] == 'qemu' && row['node'] == node;
        }).toList()..sort(
          (a, b) =>
              (_integer(a['vmid']) ?? 0).compareTo(_integer(b['vmid']) ?? 0),
        );
    final collectedAt = _now();
    final vms = <PveVmSnapshot>[];
    for (final row in rows) {
      final vmid = _integer(row['vmid']);
      if (vmid == null || vmid <= 0) continue;
      final running = row['status'] == 'running';
      vms.add(
        PveVmSnapshot(
          vmid: vmid,
          name: row['name'] is String ? row['name'] as String : 'VM $vmid',
          running: running,
          cpuPercent: _number(row['cpu']) == null
              ? null
              : (_number(row['cpu'])! * 100).clamp(0, 100).toDouble(),
          memoryBytes: _integer(row['mem']),
          maxMemoryBytes: _integer(row['maxmem']),
          diskReadBytes: _integer(row['diskread']),
          diskWriteBytes: _integer(row['diskwrite']),
          networkInBytes: _integer(row['netin']),
          networkOutBytes: _integer(row['netout']),
          passthroughCount: 0,
          guestAgentEnabled: false,
          gpus: const [],
          collectedAt: collectedAt,
          detailsPending: true,
        ),
      );
    }
    onPartial?.call(List.unmodifiable(vms));
    for (var index = 0; index < vms.length; index++) {
      final vmid = vms[index].vmid;
      final running = vms[index].running;
      _PveVmConfig? config;
      try {
        config = await _readConfig(vmid, collectedAt);
      } on PveMonitorException {
        config = null;
      }
      var gpus = const <ServerGpuStats>[];
      String? issue;
      if (config != null && config.passthroughCount > 0 && running) {
        final queryState = _gpuQueries.putIfAbsent(vmid, _GpuQueryState.new);
        if (!config.guestAgentEnabled) {
          issue = 'pveGuestAgentUnavailable';
        } else if (queryState.inFlight) {
          issue = 'pveGpuQueryPending';
        } else if (queryState.uncertain) {
          issue = 'pveGpuQueryUncertain';
        } else if (queryState.retryAfter != null &&
            collectedAt.isBefore(queryState.retryAfter!)) {
          issue = 'pveGpuUnavailable';
        } else {
          (gpus, issue) = await _readGuestGpus(vmid, queryState);
        }
      }
      vms[index] = vms[index].withDetails(
        passthroughCount: config?.passthroughCount ?? 0,
        guestAgentEnabled: config?.guestAgentEnabled ?? false,
        gpus: gpus,
        gpuIssueKey: issue,
        configIssueKey: config == null ? 'pveVmConfigUnavailable' : null,
      );
      onPartial?.call(List.unmodifiable(vms));
    }
    return vms;
  }

  Future<String?> _readNode() async {
    final result = await _command('hostname -s');
    if (result.exitCode != 0) {
      _unsupported = true;
      return null;
    }
    final node = result.stdout.trim();
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9.-]*$').hasMatch(node)) {
      _unsupported = true;
      return null;
    }
    return node;
  }

  Future<_PveVmConfig> _readConfig(int vmid, DateTime now) async {
    final cached = _configCache[vmid];
    if (cached != null &&
        now.difference(cached.readAt) < const Duration(minutes: 5)) {
      return cached;
    }
    // Filter on the host so cloud-init and other private VM configuration
    // never cross the SSH channel into the application.
    final result = await _command(
      "bash -o pipefail -c 'qm config $vmid --current | awk \"/^(agent|hostpci[0-9]+):/ {print}\"'",
    );
    if (result.exitCode != 0) {
      throw const PveMonitorException('pveVmConfigUnavailable');
    }
    final config = _PveVmConfig(
      readAt: now,
      guestAgentEnabled: RegExp(
        r'^agent:\s*(?:1|enabled=1)(?:,|$)',
        multiLine: true,
      ).hasMatch(result.stdout),
      passthroughCount: RegExp(
        r'^hostpci[0-9]+:',
        multiLine: true,
      ).allMatches(result.stdout).length,
    );
    _configCache[vmid] = config;
    return config;
  }

  Future<(List<ServerGpuStats>, String?)> _readGuestGpus(
    int vmid,
    _GpuQueryState queryState,
  ) async {
    const query =
        '/usr/bin/nvidia-smi '
        '--query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw '
        '--format=csv,noheader,nounits';
    final PveCommandResult result;
    queryState.inFlight = true;
    try {
      result = await _command('qm guest exec $vmid --timeout 12 -- $query');
    } on PveCollectionCancelled {
      rethrow;
    } catch (_) {
      queryState.uncertain = true;
      return (const <ServerGpuStats>[], 'pveGpuQueryUncertain');
    } finally {
      queryState.inFlight = false;
    }
    if (result.exitCode != 0) {
      queryState.uncertain = true;
      return (const <ServerGpuStats>[], 'pveGpuQueryUncertain');
    }
    final Object? response;
    try {
      response = jsonDecode(result.stdout);
    } on FormatException {
      queryState.uncertain = true;
      return (const <ServerGpuStats>[], 'pveGpuQueryUncertain');
    }
    if (response is! Map<String, dynamic> || response['exited'] != 1) {
      queryState.uncertain = true;
      return (const <ServerGpuStats>[], 'pveGpuQueryUncertain');
    }
    if (response['exitcode'] != 0 || response['out-data'] is! String) {
      queryState.retryAfter = _now().add(const Duration(minutes: 1));
      return (const <ServerGpuStats>[], 'pveGpuUnavailable');
    }
    final gpus = parseNvidiaGpuMetricsOutput(response['out-data'] as String);
    if (gpus.isEmpty) {
      queryState.retryAfter = _now().add(const Duration(minutes: 1));
    } else {
      queryState.retryAfter = null;
    }
    return (gpus, gpus.isEmpty ? 'pveGpuUnavailable' : null);
  }

  Future<PveCommandResult> _command(String command) {
    if (canCollect != null && !canCollect!()) {
      throw const PveCollectionCancelled();
    }
    return runCommand(command);
  }
}

class PveCollectionCancelled implements Exception {
  const PveCollectionCancelled();
}

class PveMonitorException implements Exception {
  const PveMonitorException(this.messageKey);

  final String messageKey;
}

class _PveVmConfig {
  const _PveVmConfig({
    required this.readAt,
    required this.guestAgentEnabled,
    required this.passthroughCount,
  });

  final DateTime readAt;
  final bool guestAgentEnabled;
  final int passthroughCount;
}

class _GpuQueryState {
  bool inFlight = false;
  bool uncertain = false;
  DateTime? retryAfter;
}

int? _integer(Object? value) => switch (value) {
  int() => value,
  num() => value.toInt(),
  String() => int.tryParse(value),
  _ => null,
};

double? _number(Object? value) => switch (value) {
  num() => value.toDouble(),
  String() => double.tryParse(value),
  _ => null,
};

Future<PveCommandResult> runPveCommand(SSHClient client, String command) async {
  final session = await client
      .execute(command)
      .timeout(const Duration(seconds: 20));
  final stdout = utf8.decoder.bind(session.stdout).join();
  final stderr = utf8.decoder.bind(session.stderr).join();
  try {
    await session.done.timeout(const Duration(seconds: 20));
  } on TimeoutException {
    session.close();
    rethrow;
  }
  await stderr;
  return PveCommandResult(await stdout, session.exitCode ?? 1);
}

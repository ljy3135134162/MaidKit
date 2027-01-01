import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:maid_kit/data/local/app_database.dart';

import 'pve_vm_monitor.dart';

class PveVmPreview {
  const PveVmPreview({
    required this.vmid,
    required this.name,
    required this.running,
    this.cpuPercent,
    this.memoryBytes,
    this.maxMemoryBytes,
    this.gpuPercent,
  });

  final int vmid;
  final String name;
  final bool running;
  final double? cpuPercent;
  final int? memoryBytes;
  final int? maxMemoryBytes;
  final double? gpuPercent;

  factory PveVmPreview.fromSnapshot(PveVmSnapshot vm) {
    final utilization = vm.gpus
        .map((gpu) => gpu.utilizationPercent)
        .whereType<double>()
        .toList();
    return PveVmPreview(
      vmid: vm.vmid,
      name: vm.name.length > 100 ? vm.name.substring(0, 100) : vm.name,
      running: vm.running,
      cpuPercent: vm.cpuPercent,
      memoryBytes: vm.memoryBytes,
      maxMemoryBytes: vm.maxMemoryBytes,
      gpuPercent: utilization.isEmpty
          ? null
          : utilization.reduce((a, b) => a + b) / utilization.length,
    );
  }

  Map<String, Object?> toJson() => {
    'vmid': vmid,
    'name': name,
    'running': running,
    'cpuPercent': cpuPercent,
    'memoryBytes': memoryBytes,
    'maxMemoryBytes': maxMemoryBytes,
    'gpuPercent': gpuPercent,
  };

  static PveVmPreview? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final vmid = raw['vmid'];
    final name = raw['name'];
    final running = raw['running'];
    if (vmid is! int || vmid <= 0 || name is! String || running is! bool) {
      return null;
    }
    return PveVmPreview(
      vmid: vmid,
      name: name,
      running: running,
      cpuPercent: (raw['cpuPercent'] as num?)?.toDouble(),
      memoryBytes: raw['memoryBytes'] as int?,
      maxMemoryBytes: raw['maxMemoryBytes'] as int?,
      gpuPercent: (raw['gpuPercent'] as num?)?.toDouble(),
    );
  }
}

class PveVmPreviewRecord {
  const PveVmPreviewRecord(this.previews, this.savedAt);

  final List<PveVmPreview> previews;
  final DateTime savedAt;
}

/// Only persists left-rail previews in the active vault database. The
/// workspace restore feature reads id `last`, so these namespaced rows never
/// become a workspace snapshot.
class PveVmPreviewCache {
  PveVmPreviewCache(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static const maxAge = Duration(days: 7);
  static const _writeInterval = Duration(minutes: 1);
  static const _prefix = 'pve-preview:';

  final AppDatabase _db;
  final DateTime Function() _now;
  final Map<String, DateTime> _lastSaved = {};
  final Map<String, String> _lastTopology = {};
  Future<void> _writes = Future<void>.value();

  String? keyFor(Server server) {
    final fingerprint = server.hostKeyFingerprint;
    if (fingerprint == null || fingerprint.trim().isEmpty) return null;
    final identity =
        '${server.hostKeyAlgorithm ?? ''}\n$fingerprint\n'
        '${server.host}\n${server.port}';
    final digest = sha256.convert(utf8.encode(identity));
    return '$_prefix${server.id}:$digest';
  }

  Future<PveVmPreviewRecord?> load(Server server) async {
    final key = keyFor(server);
    if (key == null) return null;
    await _writes;
    final row = await (_db.select(
      _db.workspaceSnapshots,
    )..where((table) => table.id.equals(key))).getSingleOrNull();
    if (row == null) return null;
    final age = _now().difference(row.updatedAt);
    if (age.isNegative || age > maxAge) return null;
    try {
      final raw = jsonDecode(row.payload);
      if (raw is! Map<String, dynamic> || raw['version'] != 1) return null;
      final previews = raw['previews'];
      if (previews is! List || previews.length > 500) return null;
      final parsed = previews.map(PveVmPreview.fromJson).toList();
      if (parsed.any((preview) => preview == null)) return null;
      return PveVmPreviewRecord(parsed.cast<PveVmPreview>(), row.updatedAt);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(Server server, List<PveVmSnapshot> vms) async {
    final key = keyFor(server);
    if (key == null || vms.any((vm) => vm.detailsPending)) return;
    final now = _now();
    final previews = vms.take(500).map(PveVmPreview.fromSnapshot).toList();
    final topology = previews
        .map((vm) => '${vm.vmid}/${vm.name}/${vm.running}')
        .join('|');
    final last = _lastSaved[key];
    if (last != null &&
        now.difference(last) < _writeInterval &&
        _lastTopology[key] == topology) {
      return;
    }
    final payload = jsonEncode({
      'version': 1,
      'previews': [for (final vm in previews) vm.toJson()],
    });
    final operation = _writes.then((_) async {
      await _db
          .into(_db.workspaceSnapshots)
          .insertOnConflictUpdate(
            WorkspaceSnapshotsCompanion.insert(
              id: key,
              payload: payload,
              updatedAt: now,
            ),
          );
      _lastSaved[key] = now;
      _lastTopology[key] = topology;
    });
    _writes = operation.catchError((Object _) {});
    await operation;
  }

  Future<void> clearServer(int serverId) async {
    final operation = _writes.then((_) async {
      await (_db.delete(
        _db.workspaceSnapshots,
      )..where((table) => table.id.like('$_prefix$serverId:%'))).go();
      _lastSaved.removeWhere((key, _) => key.startsWith('$_prefix$serverId:'));
      _lastTopology.removeWhere(
        (key, _) => key.startsWith('$_prefix$serverId:'),
      );
    });
    _writes = operation.catchError((Object _) {});
    await operation;
  }
}

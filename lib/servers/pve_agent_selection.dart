import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'pve_vm_monitor.dart';

/// The VM currently selected in a PVE detail page. The assistant only reads
/// snapshots published by that page and never starts a PVE command itself.
class PveAgentSelection {
  const PveAgentSelection({
    required this.serverId,
    required this.vmid,
    required this.snapshot,
    this.sourceTabId,
    this.sourcePaneId,
  });

  final int serverId;
  final int vmid;
  final PveVmSnapshot? snapshot;
  final String? sourceTabId;
  final String? sourcePaneId;

  bool get hasFreshSnapshot {
    final value = snapshot;
    if (value == null) return false;
    final age = DateTime.now().difference(value.collectedAt);
    return value.vmid == vmid &&
        !age.isNegative &&
        age < const Duration(seconds: 60);
  }

  String get readOnlyContext {
    final value = snapshot;
    if (value == null || !hasFreshSnapshot) {
      throw StateError('VM monitoring snapshot is unavailable');
    }
    return jsonEncode({
      'hostServerId': serverId,
      'vmid': vmid,
      'vmName': value.name,
      'collectedAt': value.collectedAt.toIso8601String(),
      'running': value.running,
      'cpuPercent': value.cpuPercent,
      'memoryBytes': value.memoryBytes,
      'maxMemoryBytes': value.maxMemoryBytes,
      'diskReadBytes': value.diskReadBytes,
      'diskWriteBytes': value.diskWriteBytes,
      'networkInBytes': value.networkInBytes,
      'networkOutBytes': value.networkOutBytes,
      'passthroughCount': value.passthroughCount,
      'guestAgentEnabled': value.guestAgentEnabled,
      'gpuIssue': value.gpuIssueKey,
      'configIssue': value.configIssueKey,
      'gpus': [
        for (final gpu in value.gpus)
          {
            'index': gpu.index,
            'name': gpu.name,
            'utilizationPercent': gpu.utilizationPercent,
            'memoryUsedKb': gpu.memoryUsedKb,
            'memoryTotalKb': gpu.memoryTotalKb,
            'temperatureC': gpu.temperatureC,
            'powerWatts': gpu.powerWatts,
          },
      ],
    });
  }
}

typedef PveSelectionSource = (String?, String?, int);

class PveAgentSelections {
  const PveAgentSelections(this.bySource);

  final Map<PveSelectionSource, PveAgentSelection> bySource;

  PveAgentSelection? forSource(String? tabId, String? paneId) {
    for (final entry in bySource.entries) {
      if (entry.key.$1 == tabId && entry.key.$2 == paneId) {
        return entry.value;
      }
    }
    return null;
  }

  PveAgentSelection? forVm(int? serverId, int? vmid) {
    PveAgentSelection? fallback;
    for (final selection in bySource.values) {
      if (selection.serverId == serverId && selection.vmid == vmid) {
        if (selection.hasFreshSnapshot) return selection;
        fallback = selection;
      }
    }
    return fallback;
  }
}

final pveAgentSelectionProvider =
    NotifierProvider<PveAgentSelectionNotifier, PveAgentSelections>(
      PveAgentSelectionNotifier.new,
    );

class PveAgentSelectionNotifier extends Notifier<PveAgentSelections> {
  @override
  PveAgentSelections build() => const PveAgentSelections({});

  void setSelection(
    int serverId,
    int vmid,
    PveVmSnapshot snapshot, {
    String? sourceTabId,
    String? sourcePaneId,
  }) {
    if (serverId <= 0 || vmid <= 0 || snapshot.vmid != vmid) return;
    final selection = PveAgentSelection(
      serverId: serverId,
      vmid: vmid,
      snapshot: snapshot,
      sourceTabId: sourceTabId,
      sourcePaneId: sourcePaneId,
    );
    final next = Map<PveSelectionSource, PveAgentSelection>.of(
      state.bySource,
    )..removeWhere((key, _) => key.$1 == sourceTabId && key.$2 == sourcePaneId);
    next[(sourceTabId, sourcePaneId, serverId)] = selection;
    state = PveAgentSelections(next);
  }

  void updateSnapshot(
    int serverId,
    int vmid,
    PveVmSnapshot snapshot, {
    String? sourceTabId,
    String? sourcePaneId,
  }) {
    if (snapshot.vmid != vmid) return;
    final next = Map<PveSelectionSource, PveAgentSelection>.of(state.bySource);
    for (final entry in state.bySource.entries) {
      final old = entry.value;
      if (old.serverId == serverId &&
          old.vmid == vmid &&
          (sourceTabId == null || old.sourceTabId == sourceTabId) &&
          (sourcePaneId == null || old.sourcePaneId == sourcePaneId)) {
        next[entry.key] = PveAgentSelection(
          serverId: serverId,
          vmid: vmid,
          snapshot: snapshot,
          sourceTabId: old.sourceTabId,
          sourcePaneId: old.sourcePaneId,
        );
      }
    }
    state = PveAgentSelections(next);
  }

  void markUnavailable(
    int serverId,
    int vmid, {
    String? sourceTabId,
    String? sourcePaneId,
  }) {
    final next = Map<PveSelectionSource, PveAgentSelection>.of(state.bySource);
    for (final entry in state.bySource.entries) {
      final old = entry.value;
      if (old.serverId == serverId &&
          old.vmid == vmid &&
          (sourceTabId == null || old.sourceTabId == sourceTabId) &&
          (sourcePaneId == null || old.sourcePaneId == sourcePaneId)) {
        next[entry.key] = PveAgentSelection(
          serverId: serverId,
          vmid: vmid,
          snapshot: null,
          sourceTabId: old.sourceTabId,
          sourcePaneId: old.sourcePaneId,
        );
      }
    }
    state = PveAgentSelections(next);
  }

  void clearSelection(
    int serverId, {
    String? sourceTabId,
    String? sourcePaneId,
  }) {
    final next = Map<PveSelectionSource, PveAgentSelection>.of(state.bySource);
    next.removeWhere(
      (key, value) =>
          value.serverId == serverId &&
          (sourceTabId == null || key.$1 == sourceTabId) &&
          (sourcePaneId == null || key.$2 == sourcePaneId),
    );
    state = PveAgentSelections(next);
  }
}

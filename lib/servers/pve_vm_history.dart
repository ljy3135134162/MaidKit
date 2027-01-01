import 'pve_vm_monitor.dart';

/// Recent PVE resource samples, retained per VM while the detail stays open.
class PveVmHistory {
  static const maxSamples = 60;
  static const maxRateInterval = Duration(seconds: 90);

  final Map<int, List<PveVmTrendSample>> _samples = {};
  final Map<int, PveVmSnapshot> _previous = {};

  List<PveVmTrendSample> forVm(int vmid) =>
      List.unmodifiable(_samples[vmid] ?? const <PveVmTrendSample>[]);

  void record(List<PveVmSnapshot>? vms) {
    if (vms == null) {
      for (final vmid in _samples.keys) {
        _addGap(vmid);
      }
      return;
    }
    final currentIds = vms.map((vm) => vm.vmid).toSet();
    for (final vmid in _samples.keys) {
      if (!currentIds.contains(vmid)) _addGap(vmid);
    }
    for (final vm in vms) {
      _recordVm(vm);
    }
  }

  void _recordVm(PveVmSnapshot vm) {
    final list = _samples.putIfAbsent(vm.vmid, () => []);
    final latest = list.isEmpty ? null : list.last;
    if (latest != null && vm.collectedAt.isAtSameMomentAs(latest.at)) {
      if (latest.snapshot?.detailsPending == false && vm.detailsPending) return;
      list[list.length - 1] = PveVmTrendSample(
        at: latest.at,
        snapshot: vm,
        diskReadBps: latest.diskReadBps,
        diskWriteBps: latest.diskWriteBps,
        networkInBps: latest.networkInBps,
        networkOutBps: latest.networkOutBps,
      );
      _previous[vm.vmid] = vm;
      return;
    }
    if (latest != null && vm.collectedAt.isBefore(latest.at)) return;
    final previous = _previous[vm.vmid];
    final elapsed = previous == null
        ? null
        : vm.collectedAt.difference(previous.collectedAt);
    final countersReset = previous != null && _counterWentBack(previous, vm);
    final gap =
        previous != null &&
        (elapsed == null ||
            elapsed <= Duration.zero ||
            elapsed > maxRateInterval ||
            countersReset ||
            previous.running != vm.running);
    if (gap) _addGap(vm.vmid);
    final seconds = gap || previous == null
        ? null
        : elapsed!.inMicroseconds / 1000000;
    list.add(
      PveVmTrendSample(
        at: vm.collectedAt,
        snapshot: vm,
        diskReadBps: _rate(previous?.diskReadBytes, vm.diskReadBytes, seconds),
        diskWriteBps: _rate(
          previous?.diskWriteBytes,
          vm.diskWriteBytes,
          seconds,
        ),
        networkInBps: _rate(
          previous?.networkInBytes,
          vm.networkInBytes,
          seconds,
        ),
        networkOutBps: _rate(
          previous?.networkOutBytes,
          vm.networkOutBytes,
          seconds,
        ),
      ),
    );
    _previous[vm.vmid] = vm;
    _trim(list);
  }

  void _addGap(int vmid) {
    final list = _samples[vmid];
    _previous.remove(vmid);
    if (list == null || list.isEmpty || list.last.snapshot == null) return;
    list.add(
      PveVmTrendSample(at: list.last.at.add(const Duration(microseconds: 1))),
    );
    _trim(list);
  }

  void _trim(List<PveVmTrendSample> list) {
    while (list.length > maxSamples) {
      list.removeAt(0);
    }
  }
}

class PveVmTrendSample {
  const PveVmTrendSample({
    required this.at,
    this.snapshot,
    this.diskReadBps,
    this.diskWriteBps,
    this.networkInBps,
    this.networkOutBps,
  });

  final DateTime at;
  final PveVmSnapshot? snapshot;
  final double? diskReadBps;
  final double? diskWriteBps;
  final double? networkInBps;
  final double? networkOutBps;

  double? get cpuPercent => snapshot?.cpuPercent;

  double? get memoryPercent {
    final used = snapshot?.memoryBytes;
    final total = snapshot?.maxMemoryBytes;
    if (used == null || total == null || total <= 0) return null;
    return (used / total * 100).clamp(0.0, 100.0).toDouble();
  }
}

bool _counterWentBack(PveVmSnapshot before, PveVmSnapshot after) {
  bool decreased(int? old, int? current) =>
      old != null && current != null && current < old;
  return decreased(before.diskReadBytes, after.diskReadBytes) ||
      decreased(before.diskWriteBytes, after.diskWriteBytes) ||
      decreased(before.networkInBytes, after.networkInBytes) ||
      decreased(before.networkOutBytes, after.networkOutBytes);
}

double? _rate(int? old, int? current, double? seconds) {
  if (old == null ||
      current == null ||
      seconds == null ||
      seconds <= 0 ||
      current < old) {
    return null;
  }
  return (current - old) / seconds;
}

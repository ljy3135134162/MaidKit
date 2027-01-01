import 'package:flutter_test/flutter_test.dart';
import 'package:maid_kit/servers/pve_vm_history.dart';
import 'package:maid_kit/servers/pve_vm_monitor.dart';
import 'package:maid_kit/servers/server_models.dart';

void main() {
  PveVmSnapshot snapshot(
    int vmid,
    DateTime at, {
    int? diskRead,
    int? diskWrite,
    int? networkIn,
    int? networkOut,
    double? cpu = 25,
    bool running = true,
  }) => PveVmSnapshot(
    vmid: vmid,
    name: 'VM $vmid',
    running: running,
    cpuPercent: cpu,
    memoryBytes: 512,
    maxMemoryBytes: 1024,
    diskReadBytes: diskRead,
    diskWriteBytes: diskWrite,
    networkInBytes: networkIn,
    networkOutBytes: networkOut,
    passthroughCount: 0,
    guestAgentEnabled: false,
    gpus: const [],
    collectedAt: at,
  );

  test('rates use elapsed seconds and never invent an initial zero', () {
    final at = DateTime(2027, 1, 1);
    final history = PveVmHistory();
    history.record([
      snapshot(
        102,
        at,
        diskRead: 100,
        diskWrite: 200,
        networkIn: 300,
        networkOut: 400,
      ),
    ]);
    expect(history.forVm(102).single.diskReadBps, isNull);
    history.record([
      snapshot(
        102,
        at.add(const Duration(seconds: 15)),
        diskRead: 160,
        diskWrite: 245,
        networkIn: 330,
        networkOut: 490,
      ),
    ]);
    final latest = history.forVm(102).last;
    expect(latest.diskReadBps, 4);
    expect(latest.diskWriteBps, 3);
    expect(latest.networkInBps, 2);
    expect(latest.networkOutBps, 6);
    expect(latest.cpuPercent, 25);
    expect(latest.memoryPercent, 50);
    history.record([
      snapshot(102, at.add(const Duration(seconds: 15)), diskRead: 999),
    ]);
    expect(history.forVm(102), hasLength(2));
  });

  test('long gaps, missing VM, and counter reset split the trend', () {
    final at = DateTime(2027, 1, 1);
    final history = PveVmHistory();
    history.record([
      snapshot(
        102,
        at,
        diskRead: 100,
        diskWrite: 100,
        networkIn: 100,
        networkOut: 100,
      ),
    ]);
    history.record([
      snapshot(
        103,
        at.add(const Duration(seconds: 15)),
        diskRead: 10,
        diskWrite: 10,
        networkIn: 10,
        networkOut: 10,
      ),
    ]);
    expect(history.forVm(102).last.snapshot, isNull);
    history.record([
      snapshot(
        102,
        at.add(const Duration(seconds: 30)),
        diskRead: 150,
        diskWrite: 150,
        networkIn: 150,
        networkOut: 150,
      ),
    ]);
    expect(history.forVm(102).last.diskReadBps, isNull);
    expect(history.forVm(103).last.snapshot, isNull);

    history.record([
      snapshot(
        102,
        at.add(const Duration(seconds: 45)),
        diskRead: 200,
        diskWrite: 200,
        networkIn: 200,
        networkOut: 200,
      ),
    ]);
    expect(history.forVm(102).last.diskReadBps, closeTo(50 / 15, 0.001));
    history.record([
      snapshot(
        102,
        at.add(const Duration(seconds: 60)),
        diskRead: 1,
        diskWrite: 1,
        networkIn: 1,
        networkOut: 1,
      ),
    ]);
    expect(history.forVm(102).last.diskReadBps, isNull);
    expect(history.forVm(102)[history.forVm(102).length - 2].snapshot, isNull);
    history.record([
      snapshot(
        102,
        at.add(const Duration(seconds: 160)),
        diskRead: 100,
        diskWrite: 100,
        networkIn: 100,
        networkOut: 100,
      ),
    ]);
    expect(history.forVm(102).last.diskReadBps, isNull);
  });

  test('each VM keeps its own bounded history', () {
    final at = DateTime(2027, 1, 1);
    final history = PveVmHistory();
    for (var i = 0; i < 70; i++) {
      history.record([
        snapshot(102, at.add(Duration(seconds: i * 15)), diskRead: i),
        snapshot(103, at.add(Duration(seconds: i * 15)), diskRead: i * 2),
      ]);
    }
    expect(history.forVm(102), hasLength(PveVmHistory.maxSamples));
    expect(history.forVm(103), hasLength(PveVmHistory.maxSamples));
    expect(history.forVm(102).last.snapshot!.vmid, 102);
    expect(history.forVm(103).last.snapshot!.vmid, 103);
  });

  test('same-timestamp enrichment keeps one sample and its rate', () {
    final at = DateTime(2027, 1, 1);
    final history = PveVmHistory();
    history.record([snapshot(102, at, diskRead: 100)]);
    final next = snapshot(
      102,
      at.add(const Duration(seconds: 15)),
      diskRead: 250,
    );
    final partial = PveVmSnapshot(
      vmid: next.vmid,
      name: next.name,
      running: next.running,
      cpuPercent: next.cpuPercent,
      memoryBytes: next.memoryBytes,
      maxMemoryBytes: next.maxMemoryBytes,
      diskReadBytes: next.diskReadBytes,
      diskWriteBytes: next.diskWriteBytes,
      networkInBytes: next.networkInBytes,
      networkOutBytes: next.networkOutBytes,
      passthroughCount: 0,
      guestAgentEnabled: false,
      gpus: const [],
      collectedAt: next.collectedAt,
      detailsPending: true,
    );
    history.record([partial]);
    history.record([
      partial.withDetails(
        passthroughCount: 1,
        guestAgentEnabled: true,
        gpus: const [
          ServerGpuStats(index: 0, name: 'RTX 3060', utilizationPercent: 42),
        ],
      ),
    ]);
    expect(history.forVm(102), hasLength(2));
    expect(history.forVm(102).last.diskReadBps, 10);
    expect(
      history.forVm(102).last.snapshot!.gpus.single.utilizationPercent,
      42,
    );
  });
}

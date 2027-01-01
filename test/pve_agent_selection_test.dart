import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:maid_kit/servers/pve_agent_selection.dart';
import 'package:maid_kit/servers/pve_vm_monitor.dart';

PveVmSnapshot snapshot(int vmid) => PveVmSnapshot(
  vmid: vmid,
  name: 'VM $vmid',
  running: true,
  cpuPercent: 12,
  memoryBytes: 1024,
  maxMemoryBytes: 4096,
  diskReadBytes: 0,
  diskWriteBytes: 0,
  networkInBytes: 0,
  networkOutBytes: 0,
  passthroughCount: 1,
  guestAgentEnabled: true,
  gpus: const [],
  collectedAt: DateTime.now(),
);

void main() {
  test('each detail source retains its own read-only VM selection', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final selection = container.read(pveAgentSelectionProvider.notifier);
    selection.setSelection(
      7,
      102,
      snapshot(102),
      sourceTabId: 'a',
      sourcePaneId: 'p',
    );
    selection.setSelection(
      7,
      103,
      snapshot(103),
      sourceTabId: 'b',
      sourcePaneId: 'p',
    );

    expect(
      container.read(pveAgentSelectionProvider).forSource('a', 'p')?.vmid,
      102,
    );
    expect(
      container.read(pveAgentSelectionProvider).forSource('b', 'p')?.vmid,
      103,
    );
    selection.markUnavailable(7, 102, sourceTabId: 'a', sourcePaneId: 'p');
    expect(
      container
          .read(pveAgentSelectionProvider)
          .forSource('a', 'p')
          ?.hasFreshSnapshot,
      false,
    );
    expect(
      container
          .read(pveAgentSelectionProvider)
          .forSource('b', 'p')
          ?.hasFreshSnapshot,
      true,
    );

    selection.clearSelection(7, sourceTabId: 'b', sourcePaneId: 'p');
    expect(
      container.read(pveAgentSelectionProvider).forSource('a', 'p')?.vmid,
      102,
    );
    expect(
      container.read(pveAgentSelectionProvider).forSource('b', 'p'),
      isNull,
    );
  });
}

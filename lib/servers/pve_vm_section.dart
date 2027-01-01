import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'pve_vm_monitor.dart';
import 'pve_vm_preview_cache.dart';
import 'pve_vm_history.dart';
import 'pve_vm_guest_reader.dart';
import 'pve_vm_inspector.dart';

/// The production host/VM switch used by the server detail page.
class PveVmWorkspace extends StatefulWidget {
  const PveVmWorkspace({
    super.key,
    required this.hostOverview,
    required this.hostMain,
    required this.onSelectionChanged,
    this.initialSelectedVmid,
    this.vms,
    this.errorKey,
    this.guestReader,
    this.loading = false,
    this.cachedPreviews,
    this.cachedUpdateFailed = false,
  });

  final Widget hostOverview;
  final Widget hostMain;
  final List<PveVmSnapshot>? vms;
  final String? errorKey;
  final PveVmGuestReader? guestReader;
  final bool loading;
  final PveVmPreviewRecord? cachedPreviews;
  final bool cachedUpdateFailed;
  final ValueChanged<PveVmSnapshot?> onSelectionChanged;
  final int? initialSelectedVmid;

  @override
  State<PveVmWorkspace> createState() => _PveVmWorkspaceState();
}

class _PveVmWorkspaceState extends State<PveVmWorkspace> {
  int? _selectedVmid;
  final _detailKey = GlobalKey();
  final _history = PveVmHistory();
  final Map<int, PveVmTab> _tabsByVm = {};

  @override
  void initState() {
    super.initState();
    _selectedVmid = widget.initialSelectedVmid;
    _history.record(widget.vms);
  }

  @override
  void didUpdateWidget(covariant PveVmWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    _history.record(widget.vms);
  }

  void _select(PveVmSnapshot? vm) {
    setState(() => _selectedVmid = vm?.vmid);
    widget.onSelectionChanged(vm);
    if (vm != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final detail = _detailKey.currentContext;
        if (detail != null) {
          Scrollable.ensureVisible(
            detail,
            duration: const Duration(milliseconds: 200),
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final vms = widget.vms;
    final selected = vms?.where((vm) => vm.vmid == _selectedVmid).firstOrNull;
    final vmList =
        vms != null ||
            widget.errorKey != null ||
            widget.loading ||
            widget.cachedPreviews != null
        ? PveVmSection(
            vms: vms ?? const [],
            selectedVmid: _selectedVmid,
            errorKey: widget.errorKey,
            loading: widget.loading,
            cachedPreviews: vms == null ? widget.cachedPreviews : null,
            cachedUpdateFailed: widget.cachedUpdateFailed,
            onSelect: _select,
          )
        : null;
    final vmDetail = _selectedVmid == null
        ? null
        : Material(
            key: _detailKey,
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: selected == null
                  ? PveVmUnavailable(
                      vmid: _selectedVmid!,
                      onBack: () => _select(null),
                    )
                  : PveVmDetail(
                      vm: selected,
                      history: _history.forVm(selected.vmid),
                      guestReader: widget.guestReader,
                      initialTab: _tabsByVm[selected.vmid] ?? PveVmTab.activity,
                      onTabChanged: (tab) => _tabsByVm[selected.vmid] = tab,
                      onBack: () => _select(null),
                    ),
            ),
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 900) {
          return SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  widget.hostOverview,
                  if (vmList != null) ...[const SizedBox(height: 16), vmList],
                  const SizedBox(height: 16),
                  if (vmDetail != null)
                    vmDetail
                  else ...[
                    SizedBox(height: 560, child: widget.hostMain),
                  ],
                ],
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 360,
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  children: [
                    widget.hostOverview,
                    if (vmList != null) ...[const SizedBox(height: 16), vmList],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: vmDetail != null
                      ? SingleChildScrollView(child: vmDetail)
                      : Column(children: [Expanded(child: widget.hostMain)]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Host navigation and one compact status card per local QEMU VM.
class PveVmSection extends StatelessWidget {
  const PveVmSection({
    super.key,
    required this.vms,
    required this.selectedVmid,
    required this.onSelect,
    this.errorKey,
    this.loading = false,
    this.cachedPreviews,
    this.cachedUpdateFailed = false,
  });

  final List<PveVmSnapshot> vms;
  final int? selectedVmid;
  final ValueChanged<PveVmSnapshot?> onSelect;
  final String? errorKey;
  final bool loading;
  final PveVmPreviewRecord? cachedPreviews;
  final bool cachedUpdateFailed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            'pveVirtualMachines'.tr(),
            style: theme.textTheme.titleSmall,
          ),
        ),
        Material(
          key: const ValueKey('pve-host-card'),
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          child: ListTile(
            selected: selectedVmid == null,
            leading: const Icon(Symbols.dns),
            title: Text('pveHost'.tr()),
            onTap: () => onSelect(null),
          ),
        ),
        if (loading) ...[
          const SizedBox(height: 8),
          Text('pveVmListLoading'.tr()),
          const SizedBox(height: 6),
          const LinearProgressIndicator(key: ValueKey('pve-vm-loading')),
        ],
        if (cachedPreviews case final cached?) ...[
          const SizedBox(height: 8),
          Text(
            (cachedUpdateFailed ? 'pveCachedFailed' : 'pveCachedUpdating').tr(
              args: [_previewTime(cached.savedAt)],
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        if (errorKey != null) ...[
          const SizedBox(height: 8),
          Text(errorKey!.tr(), style: TextStyle(color: scheme.error)),
        ],
        if (vms.isEmpty &&
            cachedPreviews == null &&
            errorKey == null &&
            !loading) ...[
          const SizedBox(height: 8),
          Text('pveNoVirtualMachines'.tr()),
        ],
        if (vms.isEmpty && cachedPreviews?.previews.isEmpty == true) ...[
          const SizedBox(height: 8),
          Text('pveNoVirtualMachines'.tr()),
        ],
        for (final vm in vms) ...[
          const SizedBox(height: 8),
          _PveVmCard(
            key: ValueKey('pve-vm-card-${vm.vmid}'),
            preview: PveVmPreview.fromSnapshot(vm),
            live: vm,
            selected: selectedVmid == vm.vmid,
            onTap: () => onSelect(vm),
          ),
        ],
        if (vms.isEmpty && cachedPreviews != null)
          for (final preview in cachedPreviews!.previews) ...[
            const SizedBox(height: 8),
            _PveVmCard(
              key: ValueKey('pve-vm-cached-card-${preview.vmid}'),
              preview: preview,
              selected: false,
            ),
          ],
      ],
    );
  }
}

class _PveVmCard extends StatelessWidget {
  const _PveVmCard({
    super.key,
    required this.preview,
    this.live,
    required this.selected,
    this.onTap,
  });

  final PveVmPreview preview;
  final PveVmSnapshot? live;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final memory = preview.memoryBytes;
    final capacity = preview.maxMemoryBytes;
    final memoryFraction = memory == null || capacity == null || capacity <= 0
        ? null
        : (memory / capacity).clamp(0.0, 1.0).toDouble();
    final gpuPercent = preview.gpuPercent;
    return Material(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.35)
          : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        key: ValueKey(
          live == null
              ? 'pve-vm-cached-${preview.vmid}'
              : 'pve-vm-${preview.vmid}',
        ),
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Symbols.computer,
                    size: 20,
                    color: preview.running
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          preview.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          'VM ${preview.vmid}',
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: preview.running
                          ? scheme.primaryContainer
                          : scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: preview.running
                                ? scheme.primary
                                : scheme.outline,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          preview.running
                              ? 'pveRunning'.tr()
                              : 'pveStopped'.tr(),
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _VmGauge(
                icon: Symbols.memory,
                label: 'CPU',
                value: preview.cpuPercent == null
                    ? '—'
                    : '${preview.cpuPercent!.toStringAsFixed(0)}%',
                progress: preview.cpuPercent == null
                    ? null
                    : (preview.cpuPercent! / 100).clamp(0.0, 1.0).toDouble(),
                color: scheme.primary,
              ),
              const SizedBox(height: 8),
              _VmGauge(
                icon: Symbols.developer_board,
                label: 'detailMemory'.tr(),
                value:
                    '${_previewBytes(memory)} / ${_previewBytes(capacity)} · ${_memoryPercent(memory, capacity)}',
                progress: memoryFraction,
                color: scheme.tertiary,
              ),
              if (gpuPercent != null) ...[
                const SizedBox(height: 8),
                _VmGauge(
                  icon: Symbols.memory,
                  label: live?.detailsPending == true
                      ? 'pveLastGpu'.tr()
                      : 'detailGpu'.tr(),
                  value: '${gpuPercent.toStringAsFixed(0)}%',
                  progress: (gpuPercent / 100).clamp(0.0, 1.0).toDouble(),
                  color: scheme.primary,
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                height: 16,
                child: live?.detailsPending == true
                    ? Text(
                        'pveVmDetailsLoading'.tr(),
                        style: theme.textTheme.labelSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VmGauge extends StatelessWidget {
  const _VmGauge({
    required this.icon,
    required this.label,
    required this.value,
    required this.progress,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final double? progress;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Icon(
            icon,
            size: 15,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 44,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
      if (progress != null) ...[
        const SizedBox(height: 4),
        LinearProgressIndicator(value: progress, minHeight: 4, color: color),
      ],
    ],
  );
}

String _previewBytes(int? bytes) {
  if (bytes == null || bytes < 0) return '—';
  if (bytes < 1024) return '$bytes B';
  const units = ['KiB', 'MiB', 'GiB', 'TiB'];
  var value = bytes.toDouble();
  var index = -1;
  do {
    value /= 1024;
    index++;
  } while (value >= 1024 && index < units.length - 1);
  return '${value.toStringAsFixed(1)} ${units[index]}';
}

String _previewTime(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

class PveVmDetail extends StatelessWidget {
  const PveVmDetail({
    super.key,
    required this.vm,
    required this.history,
    required this.onBack,
    this.onTabChanged,
    this.guestReader,
    this.initialTab = PveVmTab.activity,
  });

  final PveVmSnapshot vm;
  final List<PveVmTrendSample> history;
  final VoidCallback onBack;
  final PveVmGuestReader? guestReader;
  final PveVmTab initialTab;
  final ValueChanged<PveVmTab>? onTabChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onBack,
            icon: const Icon(Symbols.arrow_back),
            label: Text('pveHost'.tr()),
          ),
        ),
        Text(vm.name, style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'VM ${vm.vmid} · ${vm.running ? 'pveRunning'.tr() : 'pveStopped'.tr()}',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Text('pveMetricsSource'.tr(), style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        SizedBox(
          height: 600,
          child: PveVmInspector(
            key: ValueKey('pve-inspector-${vm.vmid}'),
            vm: vm,
            history: history,
            reader: guestReader,
            initialTab: initialTab,
            onTabChanged: onTabChanged ?? (_) {},
          ),
        ),
        if (vm.configIssueKey != null) ...[
          const SizedBox(height: 12),
          Text(vm.configIssueKey!.tr(), style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}

class PveVmUnavailable extends StatelessWidget {
  const PveVmUnavailable({super.key, required this.vmid, required this.onBack});

  final int vmid;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextButton.icon(
        onPressed: onBack,
        icon: const Icon(Symbols.arrow_back),
        label: Text('pveHost'.tr()),
      ),
      const SizedBox(height: 12),
      Text('VM $vmid', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text('pveVmUnavailable'.tr()),
    ],
  );
}

String _memoryPercent(int? memoryBytes, int? maxMemoryBytes) {
  if (memoryBytes == null || maxMemoryBytes == null || maxMemoryBytes == 0) {
    return '—';
  }
  return '${(memoryBytes / maxMemoryBytes * 100).toStringAsFixed(0)}%';
}

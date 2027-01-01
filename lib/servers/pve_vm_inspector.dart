import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'pve_vm_charts.dart';
import 'pve_vm_guest_reader.dart';
import 'pve_vm_history.dart';
import 'pve_vm_monitor.dart';
import 'server_gpu_section.dart';
import 'server_inspector_tab_button.dart';
import 'server_models.dart';

enum PveVmTab {
  activity,
  processes,
  runtimes,
  services,
  web,
  databases,
  containers,
}

/// The seven read-only VM pages. Remote reads only start for the visible page.
class PveVmInspector extends StatefulWidget {
  const PveVmInspector({
    super.key,
    required this.vm,
    required this.history,
    required this.onTabChanged,
    this.initialTab = PveVmTab.activity,
    this.reader,
  });

  final PveVmSnapshot vm;
  final List<PveVmTrendSample> history;
  final PveVmGuestReader? reader;
  final PveVmTab initialTab;
  final ValueChanged<PveVmTab> onTabChanged;

  @override
  State<PveVmInspector> createState() => _PveVmInspectorState();
}

class _PveVmInspectorState extends State<PveVmInspector> {
  late PveVmTab _activeTab;
  var _generation = 0;
  PveGuestResult<List<PveGuestProcess>>? _processes;
  PveGuestResult<List<PveGuestService>>? _services;
  PveGuestResult<List<PveGuestContainer>>? _containers;
  PveVmTab? _loadingTab;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    if (_activeTab != PveVmTab.activity) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load(_activeTab));
    }
  }

  @override
  void didUpdateWidget(covariant PveVmInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vm.vmid != widget.vm.vmid) {
      _generation++;
      _processes = null;
      _services = null;
      _containers = null;
      _loadingTab = null;
      _activeTab = widget.initialTab;
    }
    if (_activeTab != PveVmTab.activity &&
        (oldWidget.vm.collectedAt != widget.vm.collectedAt ||
            oldWidget.vm.detailsPending && !widget.vm.detailsPending)) {
      unawaited(_load(_activeTab));
    }
  }

  void _select(PveVmTab tab) {
    if (tab == _activeTab) return;
    setState(() => _activeTab = tab);
    widget.onTabChanged(tab);
    if (tab != PveVmTab.activity) unawaited(_load(tab));
  }

  Future<void> _load(PveVmTab tab) async {
    final reader = widget.reader;
    if (reader == null ||
        _loadingTab == tab ||
        !widget.vm.running ||
        widget.vm.detailsPending ||
        !widget.vm.guestAgentEnabled) {
      return;
    }
    final vmid = widget.vm.vmid;
    final generation = _generation;
    if (mounted) setState(() => _loadingTab = tab);
    try {
      switch (tab) {
        case PveVmTab.activity:
          break;
        case PveVmTab.processes || PveVmTab.runtimes:
          final result = await reader.processes(vmid);
          if (mounted && widget.vm.vmid == vmid && _generation == generation) {
            setState(() => _processes = result);
          }
        case PveVmTab.services:
          final result = await reader.services(vmid);
          if (mounted && widget.vm.vmid == vmid && _generation == generation) {
            setState(() => _services = result);
          }
        case PveVmTab.web || PveVmTab.databases:
          final processes = await reader.processes(vmid);
          final services = await reader.services(vmid);
          if (mounted && widget.vm.vmid == vmid && _generation == generation) {
            setState(() {
              _processes = processes;
              _services = services;
            });
          }
        case PveVmTab.containers:
          final result = await reader.containers(vmid);
          if (mounted && widget.vm.vmid == vmid && _generation == generation) {
            setState(() => _containers = result);
          }
      }
    } finally {
      if (mounted &&
          widget.vm.vmid == vmid &&
          _generation == generation &&
          _loadingTab == tab) {
        setState(() => _loadingTab = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: scheme.surfaceContainerHigh,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tab in PveVmTab.values)
                  ServerInspectorTabButton(
                    key: ValueKey('pve-tab-${tab.name}'),
                    icon: _icon(tab),
                    label: _label(tab),
                    selected: tab == _activeTab,
                    onPressed: () => _select(tab),
                  ),
              ],
            ),
          ),
        ),
        if (_loadingTab == _activeTab) const LinearProgressIndicator(),
        Expanded(child: _page()),
      ],
    );
  }

  Widget _page() {
    if (_activeTab == PveVmTab.activity) {
      final vm = widget.vm;
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          PveVmCharts(vm: vm, history: widget.history),
          if (vm.detailsPending) ...[
            const SizedBox(height: 16),
            Text('pveVmDetailsLoading'.tr()),
          ] else if (vm.passthroughCount > 0) ...[
            const SizedBox(height: 16),
            Text('pvePassthroughCount'.tr(args: ['${vm.passthroughCount}'])),
            if (vm.gpus.isNotEmpty) ...[
              const SizedBox(height: 12),
              ServerGpuSection(
                key: ValueKey('pve-activity-gpu-${vm.vmid}'),
                stats: ServerStats(
                  collectorId: 'pve-qga-${vm.vmid}',
                  updatedAt: vm.collectedAt,
                  gpus: vm.gpus,
                ),
                history: [
                  for (final sample in widget.history)
                    ServerStats(
                      collectorId: 'pve-qga-${vm.vmid}',
                      updatedAt: sample.at,
                      gpus: sample.snapshot?.gpus ?? const [],
                    ),
                ],
              ),
            ] else if (vm.gpuIssueKey != null) ...[
              const SizedBox(height: 12),
              Text(vm.gpuIssueKey!.tr()),
            ],
          ],
        ],
      );
    }
    if (!widget.vm.running) return _message('pveStopped'.tr());
    if (widget.vm.detailsPending) return _message('pveGuestLoading'.tr());
    if (!widget.vm.guestAgentEnabled) {
      return _message('pveGuestAgentUnavailable'.tr());
    }
    if (widget.reader == null) return _message('pveGuestUnavailable'.tr());
    return switch (_activeTab) {
      PveVmTab.processes => _processPage(),
      PveVmTab.runtimes => _runtimePage(),
      PveVmTab.services => _servicePage(),
      PveVmTab.web => _matchedPage(web: true),
      PveVmTab.databases => _matchedPage(web: false),
      PveVmTab.containers => _containerPage(),
      PveVmTab.activity => const SizedBox.shrink(),
    };
  }

  Widget _processPage() {
    final result = _processes;
    if (result == null) return _message('pveGuestLoading'.tr());
    if (result.data == null) {
      return _message((result.issueKey ?? 'pveGuestUnavailable').tr());
    }
    final rows = result.data!.take(100).toList();
    return _rows(
      scope: 'pveProcessScope'.tr(),
      entries: [
        for (final process in rows)
          ListTile(
            dense: true,
            title: Text(process.comm),
            subtitle: Text(
              'PID ${process.pid} · CPU ${_percent(process.cpuPercent)} · '
              '${'detailMemory'.tr()} ${_percent(process.memoryPercent)} · '
              'RSS ${_rss(process.rssKb)}',
            ),
          ),
      ],
    );
  }

  Widget _runtimePage() {
    final result = _processes;
    if (result == null) return _message('pveGuestLoading'.tr());
    if (result.data == null) {
      return _message((result.issueKey ?? 'pveGuestUnavailable').tr());
    }
    final counts = <String, int>{};
    for (final process in result.data!) {
      final name = process.comm.toLowerCase();
      if (_runtimeName(name)) {
        counts.update(name, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return _rows(
      scope: 'pveRuntimeScope'.tr(),
      entries: [
        for (final entry in counts.entries)
          ListTile(
            dense: true,
            title: Text(entry.key),
            trailing: Text('${entry.value}'),
          ),
      ],
    );
  }

  Widget _servicePage() {
    final result = _services;
    if (result == null) return _message('pveGuestLoading'.tr());
    if (result.data == null) {
      return _message((result.issueKey ?? 'pveGuestUnavailable').tr());
    }
    return _rows(
      scope: 'pveServiceScope'.tr(),
      entries: [
        for (final service in result.data!.take(200))
          ListTile(
            dense: true,
            title: Text(service.unit),
            subtitle: Text('${service.active} · ${service.sub}'),
          ),
      ],
    );
  }

  Widget _matchedPage({required bool web}) {
    final processes = _processes;
    final services = _services;
    if (processes == null || services == null) {
      return _message('pveGuestLoading'.tr());
    }
    if (processes.data == null && services.data == null) {
      return _message(
        (processes.issueKey ?? services.issueKey ?? 'pveGuestUnavailable').tr(),
      );
    }
    final processMatches =
        processes.data
            ?.where((row) => web ? _webName(row.comm) : _databaseName(row.comm))
            .toList() ??
        [];
    final serviceMatches =
        services.data
            ?.where((row) => web ? _webName(row.unit) : _databaseName(row.unit))
            .toList() ??
        [];
    return _rows(
      scope: (web ? 'pveWebScope' : 'pveDatabaseScope').tr(),
      issue: processes.data == null
          ? processes.issueKey
          : services.data == null
          ? services.issueKey
          : null,
      entries: [
        for (final service in serviceMatches)
          ListTile(
            dense: true,
            title: Text(service.unit),
            subtitle: Text(
              '${'pveServiceObserved'.tr()} · '
              '${service.active} · ${service.sub}',
            ),
          ),
        for (final process in processMatches)
          ListTile(
            dense: true,
            title: Text(process.comm),
            subtitle: Text('PID ${process.pid} · ${'pveProcessObserved'.tr()}'),
          ),
      ],
    );
  }

  Widget _containerPage() {
    final result = _containers;
    if (result == null) return _message('pveGuestLoading'.tr());
    if (result.data == null) {
      return _message((result.issueKey ?? 'pveGuestUnavailable').tr());
    }
    return _rows(
      scope: 'pveContainerScope'.tr(),
      issue: result.issueKey,
      entries: [
        for (final container in result.data!)
          ListTile(
            dense: true,
            title: Text(container.name),
            subtitle: Text(
              '${container.engine} · ${container.id} · ${container.status}',
            ),
          ),
      ],
    );
  }

  Widget _rows({
    required String scope,
    required List<Widget> entries,
    String? issue,
  }) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(scope, style: const TextStyle(fontSize: 12)),
        if (issue != null) ...[const SizedBox(height: 8), Text(issue.tr())],
        const SizedBox(height: 8),
        if (entries.isEmpty) Text('pveNoMatchingGuestData'.tr()),
        ...entries,
      ],
    );
  }

  Widget _message(String text) => Center(child: Text(text));
}

IconData _icon(PveVmTab tab) => switch (tab) {
  PveVmTab.activity => Symbols.monitoring,
  PveVmTab.processes => Symbols.terminal,
  PveVmTab.runtimes => Symbols.code_blocks,
  PveVmTab.services => Symbols.settings_applications,
  PveVmTab.web => Symbols.language,
  PveVmTab.databases => Symbols.database,
  PveVmTab.containers => Symbols.deployed_code,
};

String _label(PveVmTab tab) => switch (tab) {
  PveVmTab.activity => 'detailActivity'.tr(),
  PveVmTab.processes => 'detailProcesses'.tr(),
  PveVmTab.runtimes => 'detailRuntimes'.tr(),
  PveVmTab.services => 'detailServices'.tr(),
  PveVmTab.web => 'detailWebServers'.tr(),
  PveVmTab.databases => 'detailDatabases'.tr(),
  PveVmTab.containers => 'detailContainers'.tr(),
};

bool _runtimeName(String name) =>
    RegExp(r'^(java|python[0-9.]*|node|dotnet|ruby|php|go)$').hasMatch(name);

bool _webName(String name) =>
    RegExp(r'(nginx|apache2|httpd|caddy|traefik|haproxy|lighttpd)')
        .hasMatch(name.toLowerCase());

bool _databaseName(String name) =>
    RegExp(r'(postgres|mysql|mariadb|redis|mongod|clickhouse|influxd)')
        .hasMatch(name.toLowerCase());

String _percent(double? value) =>
    value == null ? '—' : '${value.toStringAsFixed(1)}%';

String _rss(int? kb) =>
    kb == null ? '—' : '${(kb / 1024).toStringAsFixed(0)} MiB';

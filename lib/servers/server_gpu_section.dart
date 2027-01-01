import 'package:easy_localization/easy_localization.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'server_models.dart';

/// Live GPU readings from the detail page's existing metrics feed.
class ServerGpuSection extends StatefulWidget {
  const ServerGpuSection({super.key, required this.stats, this.history});

  final ServerStats stats;
  final List<ServerStats>? history;

  @override
  State<ServerGpuSection> createState() => _ServerGpuSectionState();
}

class _ServerGpuSectionState extends State<ServerGpuSection> {
  static const _historyLimit = 60;
  final Map<int, List<_GpuSample>> _history = {};
  final Map<int, String> _names = {};
  DateTime? _lastUpdate;

  @override
  void initState() {
    super.initState();
    _record(widget.stats);
  }

  @override
  void didUpdateWidget(covariant ServerGpuSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _record(widget.stats);
  }

  void _record(ServerStats stats) {
    if (_lastUpdate == stats.updatedAt) return;
    _lastUpdate = stats.updatedAt;
    final indices = stats.gpus.map((gpu) => gpu.index).toSet();
    _history.removeWhere((index, _) => !indices.contains(index));
    _names.removeWhere((index, _) => !indices.contains(index));
    for (final gpu in stats.gpus) {
      if (_names[gpu.index] != gpu.name) {
        _history[gpu.index] = [];
      }
      _names[gpu.index] = gpu.name;
      final samples = _history.putIfAbsent(gpu.index, () => []);
      samples.add(_GpuSample(gpu.utilizationPercent, _memoryPercent(gpu)));
      if (samples.length > _historyLimit) samples.removeAt(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('detailGpu'.tr(), style: textTheme.titleSmall),
        const SizedBox(height: 8),
        for (final gpu in widget.stats.gpus) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${gpu.index} · ${gpu.name}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                  const SizedBox(height: 10),
                  _GpuReading(
                    label: 'detailGpuUtilization'.tr(),
                    value: _percent(gpu.utilizationPercent),
                    progress: gpu.utilizationPercent == null
                        ? null
                        : (gpu.utilizationPercent! / 100).clamp(0.0, 1.0),
                    color: scheme.primary,
                  ),
                  const SizedBox(height: 8),
                  _GpuReading(
                    label: 'detailGpuMemory'.tr(),
                    value: gpu.memoryUsedKb == null || gpu.memoryTotalKb == null
                        ? '—'
                        : '${_formatKb(gpu.memoryUsedKb!)} / ${_formatKb(gpu.memoryTotalKb!)}',
                    progress: _memoryPercent(gpu) == null
                        ? null
                        : _memoryPercent(gpu)! / 100,
                    color: scheme.tertiary,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${'detailGpuTemperature'.tr()}  ${gpu.temperatureC == null ? '—' : '${gpu.temperatureC!.toStringAsFixed(0)} °C'}',
                          style: textTheme.bodySmall,
                        ),
                      ),
                      if (gpu.powerWatts != null)
                        Text(
                          '${'detailGpuPower'.tr()}  ${gpu.powerWatts!.toStringAsFixed(1)} W',
                          style: textTheme.bodySmall,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 72,
                    child: _GpuHistoryChart(
                      samples: widget.history == null
                          ? _history[gpu.index] ?? const []
                          : [
                              for (final snapshot in widget.history!)
                                _sampleFor(snapshot, gpu),
                            ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _ChartLegend(
                        label: 'detailGpuUtilization'.tr(),
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 12),
                      _ChartLegend(
                        label: 'detailGpuMemory'.tr(),
                        color: scheme.tertiary,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  _GpuSample _sampleFor(ServerStats snapshot, ServerGpuStats gpu) {
    final match = snapshot.gpus
        .where(
          (candidate) =>
              candidate.index == gpu.index && candidate.name == gpu.name,
        )
        .firstOrNull;
    return _GpuSample(
      match?.utilizationPercent,
      match == null ? null : _memoryPercent(match),
    );
  }
}

class _GpuReading extends StatelessWidget {
  const _GpuReading({
    required this.label,
    required this.value,
    required this.progress,
    required this.color,
  });
  final String label;
  final String value;
  final double? progress;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Text(value, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      if (progress != null) ...[
        const SizedBox(height: 4),
        LinearProgressIndicator(value: progress, minHeight: 4, color: color),
      ],
    ],
  );
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 8, height: 3, color: color),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

class _GpuHistoryChart extends StatelessWidget {
  const _GpuHistoryChart({required this.samples});
  final List<_GpuSample> samples;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (samples.length < 2 ||
        samples.every(
          (sample) => sample.utilization == null && sample.memory == null,
        )) {
      return Center(
        child: Text(
          'activityCollectingSamples'.tr(),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }
    List<List<FlSpot>> segments(double? Function(_GpuSample) metric) {
      final result = <List<FlSpot>>[];
      var current = <FlSpot>[];
      for (var i = 0; i < samples.length; i++) {
        final value = metric(samples[i]);
        if (value == null) {
          if (current.isNotEmpty) result.add(current);
          current = <FlSpot>[];
          continue;
        }
        current.add(FlSpot(i.toDouble(), value.clamp(0.0, 100.0)));
      }
      if (current.isNotEmpty) result.add(current);
      return result;
    }

    final bars =
        [
              (segments((sample) => sample.utilization), scheme.primary),
              (segments((sample) => sample.memory), scheme.tertiary),
            ]
            .expand(
              (entry) => entry.$1.map(
                (part) => LineChartBarData(
                  spots: part,
                  color: entry.$2,
                  barWidth: 2,
                  isCurved: false,
                  dotData: FlDotData(show: part.length == 1),
                ),
              ),
            )
            .toList();
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (samples.length - 1).toDouble(),
        minY: 0,
        maxY: 100,
        gridData: const FlGridData(show: false),
        titlesData: const FlTitlesData(show: false),
        borderData: FlBorderData(show: false),
        lineTouchData: const LineTouchData(enabled: false),
        lineBarsData: bars,
      ),
    );
  }
}

class _GpuSample {
  const _GpuSample(this.utilization, this.memory);
  final double? utilization;
  final double? memory;
}

double? _memoryPercent(ServerGpuStats gpu) {
  final used = gpu.memoryUsedKb;
  final total = gpu.memoryTotalKb;
  if (used == null || total == null || total <= 0) return null;
  return (used / total * 100).clamp(0.0, 100.0);
}

String _percent(double? value) =>
    value == null ? '—' : '${value.toStringAsFixed(0)}%';

String _formatKb(int value) {
  const kbPerGb = 1024 * 1024;
  return value >= kbPerGb
      ? '${(value / kbPerGb).toStringAsFixed(1)} GB'
      : '${(value / 1024).toStringAsFixed(0)} MB';
}

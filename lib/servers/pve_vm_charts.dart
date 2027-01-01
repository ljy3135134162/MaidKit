import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'pve_vm_history.dart';
import 'pve_vm_monitor.dart';

/// CPU, memory, disk and network trends from the existing PVE refresh samples.
class PveVmCharts extends StatelessWidget {
  const PveVmCharts({super.key, required this.vm, required this.history});

  final PveVmSnapshot vm;
  final List<PveVmTrendSample> history;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final latest = history.isEmpty ? null : history.last;
    final rx = scheme.brightness == Brightness.dark
        ? const Color(0xFF2DD4BF)
        : const Color(0xFF0F766E);
    final tx = scheme.brightness == Brightness.dark
        ? const Color(0xFFFBBF24)
        : const Color(0xFFD97706);
    return Column(
      children: [
        _ChartCard(
          title: 'detailCpu'.tr(),
          reading: vm.cpuPercent == null
              ? '—'
              : '${vm.cpuPercent!.toStringAsFixed(1)}%',
          color: scheme.primary,
          child: _TrendChart(
            history: history,
            percent: true,
            series: [
              _Series('CPU', scheme.primary, (sample) => sample.cpuPercent),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _ChartCard(
          title: 'detailMemory'.tr(),
          reading:
              '${_bytes(vm.memoryBytes)} / ${_bytes(vm.maxMemoryBytes)}'
              ' · ${_memoryPercent(vm)}',
          color: scheme.tertiary,
          child: _TrendChart(
            history: history,
            percent: true,
            series: [
              _Series(
                'detailMemory'.tr(),
                scheme.tertiary,
                (sample) => sample.memoryPercent,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _ChartCard(
          title: 'pveDiskRate'.tr(),
          reading:
              '${'pveRead'.tr()} ${_rate(latest?.diskReadBps)} · '
              '${'pveWrite'.tr()} ${_rate(latest?.diskWriteBps)}',
          color: rx,
          legend: _legend('pveRead'.tr(), rx, 'pveWrite'.tr(), tx),
          child: _TrendChart(
            history: history,
            percent: false,
            series: [
              _Series('pveRead'.tr(), rx, (sample) => sample.diskReadBps),
              _Series('pveWrite'.tr(), tx, (sample) => sample.diskWriteBps),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _ChartCard(
          title: 'pveNetworkRate'.tr(),
          reading:
              '${'pveReceive'.tr()} ${_rate(latest?.networkInBps)} · '
              '${'pveSend'.tr()} ${_rate(latest?.networkOutBps)}',
          color: rx,
          legend: _legend('pveReceive'.tr(), rx, 'pveSend'.tr(), tx),
          child: _TrendChart(
            history: history,
            percent: false,
            series: [
              _Series('pveReceive'.tr(), rx, (sample) => sample.networkInBps),
              _Series('pveSend'.tr(), tx, (sample) => sample.networkOutBps),
            ],
          ),
        ),
      ],
    );
  }

  Widget _legend(
    String first,
    Color firstColor,
    String second,
    Color secondColor,
  ) => Row(
    children: [
      _LegendDot(label: first, color: firstColor),
      const SizedBox(width: 12),
      _LegendDot(label: second, color: secondColor),
    ],
  );
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.title,
    required this.reading,
    required this.color,
    required this.child,
    this.legend,
  });

  final String title;
  final String reading;
  final Color color;
  final Widget child;
  final Widget? legend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.cardTheme.color ?? scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(title, style: theme.textTheme.titleSmall),
                const Spacer(),
                Flexible(
                  child: Text(
                    reading,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(height: 120, child: child),
            if (legend != null) ...[const SizedBox(height: 6), legend!],
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

class _Series {
  const _Series(this.label, this.color, this.valueOf);

  final String label;
  final Color color;
  final double? Function(PveVmTrendSample) valueOf;
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({
    required this.history,
    required this.series,
    required this.percent,
  });

  final List<PveVmTrendSample> history;
  final List<_Series> series;
  final bool percent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (history.isEmpty) return _waiting(context);
    final start = history.first.at;
    final bars = <LineChartBarData>[];
    var highest = 0.0;
    for (final metric in series) {
      var segment = <FlSpot>[];
      void flush() {
        if (segment.isEmpty) return;
        bars.add(
          LineChartBarData(
            spots: segment,
            isCurved: false,
            color: metric.color,
            barWidth: 2,
            isStrokeCapRound: true,
            dotData: FlDotData(show: segment.length == 1),
            belowBarData: BarAreaData(
              show: segment.length > 1 && series.length == 1,
              color: metric.color.withValues(alpha: 0.10),
            ),
          ),
        );
        segment = <FlSpot>[];
      }

      for (final sample in history) {
        final value = metric.valueOf(sample);
        if (value == null || !value.isFinite || value < 0) {
          flush();
          continue;
        }
        final chartValue = percent ? value.clamp(0.0, 100.0).toDouble() : value;
        highest = math.max(highest, chartValue);
        segment.add(
          FlSpot(sample.at.difference(start).inMilliseconds / 1000, chartValue),
        );
      }
      flush();
    }
    if (bars.isEmpty) return _waiting(context);
    final durationSeconds = math.max(
      1.0,
      history.last.at.difference(start).inMilliseconds / 1000,
    );
    final maxY = percent ? 100.0 : math.max(1.0, highest * 1.15);
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: durationSeconds,
        minY: 0,
        maxY: maxY,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: maxY / 4,
          getDrawingHorizontalLine: (_) => FlLine(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
            strokeWidth: 1,
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 22,
              interval: durationSeconds / 2,
              getTitlesWidget: (value, _) {
                final when = start
                    .add(Duration(milliseconds: (value * 1000).round()))
                    .toLocal();
                return Text(
                  '${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(fontSize: 10),
                );
              },
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: percent ? 38 : 60,
              interval: maxY / 2,
              getTitlesWidget: (value, meta) => Text(
                percent ? '${value.toInt()}%' : _rate(value),
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurfaceVariant, fontSize: 10),
              ),
            ),
          ),
        ),
        borderData: FlBorderData(show: false),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => scheme.inverseSurface,
            getTooltipItems: (touched) => touched.map((spot) {
              final label =
                  series
                      .where((metric) => metric.color == spot.bar.color)
                      .firstOrNull
                      ?.label ??
                  '';
              final reading = percent
                  ? '${spot.y.toStringAsFixed(1)}%'
                  : _rate(spot.y);
              return LineTooltipItem(
                '$label $reading',
                TextStyle(color: scheme.onInverseSurface, fontSize: 12),
              );
            }).toList(),
          ),
        ),
        lineBarsData: bars,
      ),
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _waiting(BuildContext context) => Center(
    child: Text(
      'activityCollectingSamples'.tr(),
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}

String _memoryPercent(PveVmSnapshot vm) {
  final used = vm.memoryBytes;
  final total = vm.maxMemoryBytes;
  if (used == null || total == null || total <= 0) return '—';
  return '${(used / total * 100).toStringAsFixed(0)}%';
}

String _rate(double? bytesPerSecond) {
  if (bytesPerSecond == null ||
      !bytesPerSecond.isFinite ||
      bytesPerSecond < 0) {
    return '—';
  }
  if (bytesPerSecond < 1024) return '${bytesPerSecond.toStringAsFixed(0)} B/s';
  const units = ['KiB/s', 'MiB/s', 'GiB/s', 'TiB/s'];
  var value = bytesPerSecond;
  var unit = 0;
  do {
    value /= 1024;
    if (value >= 1024 && unit < units.length - 1) unit++;
  } while (value >= 1024 && unit < units.length - 1);
  return '${value.toStringAsFixed(1)} ${units[unit]}';
}

String _bytes(int? value) {
  if (value == null || value < 0) return '—';
  if (value < 1024) return '$value B';
  const units = ['KiB', 'MiB', 'GiB', 'TiB'];
  var amount = value.toDouble();
  var index = -1;
  do {
    amount /= 1024;
    index++;
  } while (amount >= 1024 && index < units.length - 1);
  return '${amount.toStringAsFixed(1)} ${units[index]}';
}

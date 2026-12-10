import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Interactive elevation profile. [onSelect] receives the distance (km) the user touched — the map
/// screen uses it to move the camera along the route. [markerKm] draws the current position.
class ElevationChart extends StatelessWidget {
  const ElevationChart({
    super.key,
    required this.profile,
    this.onSelect,
    this.markerKm,
    this.height = 140,
    this.compact = false,
  });

  final List<(double km, double alt)> profile;
  final ValueChanged<double>? onSelect;
  final double? markerKm;
  final double height;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (profile.length < 2) return SizedBox(height: height);
    final theme = Theme.of(context);
    final minAlt = profile.map((e) => e.$2).reduce((a, b) => a < b ? a : b);
    final maxAlt = profile.map((e) => e.$2).reduce((a, b) => a > b ? a : b);
    final pad = ((maxAlt - minAlt) * 0.15).clamp(30, 400).toDouble();
    final labelStyle = theme.textTheme.labelSmall;
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 16, 0),
        child: LineChart(
          LineChartData(
            minX: profile.first.$1,
            maxX: profile.last.$1,
            minY: (minAlt - pad).floorToDouble(),
            maxY: (maxAlt + pad).ceilToDouble(),
            gridData: FlGridData(
              drawVerticalLine: false,
              getDrawingHorizontalLine: (_) =>
                  FlLine(color: theme.dividerColor.withValues(alpha: 0.3), strokeWidth: 1),
            ),
            borderData: FlBorderData(show: false),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(),
              rightTitles: const AxisTitles(),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: !compact,
                  reservedSize: 44,
                  getTitlesWidget: (v, meta) => SideTitleWidget(
                    meta: meta,
                    child: Text('${v.round()}', style: labelStyle),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 22,
                  getTitlesWidget: (v, meta) => SideTitleWidget(
                    meta: meta,
                    child: Text('${v.toStringAsFixed(v < 10 ? 1 : 0)} km', style: labelStyle),
                  ),
                ),
              ),
            ),
            extraLinesData: ExtraLinesData(verticalLines: [
              if (markerKm != null)
                VerticalLine(x: markerKm!.clamp(profile.first.$1, profile.last.$1), color: StkColors.success, strokeWidth: 2),
            ]),
            lineTouchData: LineTouchData(
              handleBuiltInTouches: true,
              touchCallback: (event, response) {
                final spots = response?.lineBarSpots;
                if (onSelect == null || spots == null || spots.isEmpty) return;
                if (event is FlTapUpEvent || event is FlPanUpdateEvent || event is FlLongPressMoveUpdate) {
                  onSelect!(spots.first.x);
                }
              },
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => StkColors.dark.withValues(alpha: 0.85),
                getTooltipItems: (spots) => [
                  for (final s in spots)
                    LineTooltipItem(
                      '${s.y.round()} m\n${s.x.toStringAsFixed(2)} km',
                      const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                ],
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: [for (final p in profile) FlSpot(p.$1, p.$2)],
                isCurved: true,
                curveSmoothness: 0.2,
                color: StkColors.secondary,
                barWidth: 3,
                dotData: const FlDotData(show: false),
                belowBarData: BarAreaData(
                  show: true,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [StkColors.secondary.withValues(alpha: 0.45), StkColors.secondary.withValues(alpha: 0.02)],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

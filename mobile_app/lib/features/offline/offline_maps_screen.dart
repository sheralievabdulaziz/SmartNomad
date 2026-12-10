import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../data/models/route.dart';
import '../../services/offline_map_manager.dart';
import '../../state/providers.dart';
import '../../widgets/common.dart';

/// Download Offline Map: buffer 2/3/5 km, zoom 11–14, DEM terrain (+ optional imagery), JSON
/// package; progress in MB / %, pause / resume / delete.
class OfflineMapsScreen extends ConsumerWidget {
  const OfflineMapsScreen({super.key, this.highlightRouteId});
  final int? highlightRouteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final routes = ref.watch(routesProvider).value?.routes ?? const <TrekRoute>[];
    final online = ref.watch(isOnlineProvider);
    final sorted = [...routes]..sort((a, b) => (a.id == highlightRouteId ? 0 : 1).compareTo(b.id == highlightRouteId ? 0 : 1));
    return Scaffold(
      appBar: AppBar(title: Text(l.offlineTitle)),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        if (!online) InfoBanner(text: l.offlineNeedsNetwork, color: StkColors.warning, icon: Icons.wifi_off),
        Padding(padding: const EdgeInsets.all(16), child: Text(l.offlineIncludes)),
        FutureBuilder<int>(
          future: ref.read(tileCacheProvider).sizeBytes(),
          builder: (_, s) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l.offlineStorageUsed(((s.data ?? 0) / 1e6).toStringAsFixed(1)),
                style: Theme.of(context).textTheme.labelMedium),
          ),
        ),
        for (final r in sorted) _PackCard(route: r, online: online),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l.mapAttribution, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
        ),
      ]),
    );
  }
}

class _PackCard extends ConsumerStatefulWidget {
  const _PackCard({required this.route, required this.online});
  final TrekRoute route;
  final bool online;

  @override
  ConsumerState<_PackCard> createState() => _PackCardState();
}

class _PackCardState extends ConsumerState<_PackCard> {
  double? _buffer;
  bool? _imagery;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lang = context.contentLang;
    final mgr = ref.watch(offlineManagerProvider);
    final s = mgr.stateFor(widget.route.id);
    final buffer = _buffer ?? s.bufferKm;
    final imagery = _imagery ?? s.includeImagery;
    final est = OfflineMapManager.estimate(widget.route, buffer, imagery);
    final busy = s.status == PackStatus.downloading;
    final (statusText, statusColor) = switch (s.status) {
      PackStatus.none => (l.offlineStatusNone, Colors.grey),
      PackStatus.downloading => (l.offlineStatusDownloading, StkColors.accent),
      PackStatus.paused => (l.offlineStatusPaused, StkColors.warning),
      PackStatus.ready => (l.offlineStatusReady, StkColors.success),
      PackStatus.failed => (l.offlineStatusFailed(s.error ?? ''), StkColors.emergency),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(widget.route.name(lang), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            ),
            Chip(
              label: Text(statusText, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              backgroundColor: statusColor,
              visualDensity: VisualDensity.compact,
            ),
          ]),
          const SizedBox(height: 6),
          Text(l.offlineBuffer(buffer.toStringAsFixed(0))),
          SegmentedButton<double>(
            segments: [
              for (final km in AppConfig.offlineBufferOptionsKm) ButtonSegment(value: km, label: Text('${km.toStringAsFixed(0)} km')),
            ],
            selected: {buffer},
            onSelectionChanged: busy ? null : (v) => setState(() => _buffer = v.first),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: imagery,
            onChanged: busy ? null : (v) => setState(() => _imagery = v),
            title: Text(l.offlineIncludeImagery),
            subtitle: Text(l.offlineImageryNote, style: Theme.of(context).textTheme.bodySmall),
          ),
          Text('${l.offlineZoom('${AppConfig.offlineMinZoom}', '${AppConfig.offlineMaxZoom}')} · '
              '${l.offlineEstimated(est.megabytes.toStringAsFixed(1), est.tiles)}'),
          if (s.status != PackStatus.none && s.totalTiles > 0) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: s.progress, minHeight: 8, borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 4),
            Text('${(s.progress * 100).toStringAsFixed(0)} % · ${l.offlineProgress(s.doneTiles, s.totalTiles, s.megabytes.toStringAsFixed(1))}'),
          ],
          const SizedBox(height: 10),
          Row(children: [
            if (busy)
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => mgr.pause(widget.route.id),
                  icon: const Icon(Icons.pause),
                  label: Text(l.offlinePause),
                ),
              )
            else
              Expanded(
                child: FilledButton.icon(
                  onPressed: widget.online
                      ? () => mgr.download(widget.route, bufferKm: buffer, includeImagery: imagery)
                      : null,
                  icon: Icon(s.status == PackStatus.paused ? Icons.play_arrow : Icons.download),
                  label: Text(s.status == PackStatus.paused ? l.offlineResume : l.offlineDownload),
                ),
              ),
            if (s.status != PackStatus.none) ...[
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: l.commonDelete,
                onPressed: () => mgr.delete(widget.route.id),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ]),
        ]),
      ),
    );
  }
}

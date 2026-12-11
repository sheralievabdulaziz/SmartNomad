import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// Map colours for people (big person icons) — checkpoints are small white numbered circles.
class PeopleColors {
  static const me = Color(0xFF2563EB);
  static const hiker = Color(0xFF7C3AED);
  static const overdue = Color(0xFFF59E0B);
  static const sos = StkColors.emergency;

  static Color of(String status) => switch (status) {
        'sos' => sos,
        'overdue' => overdue,
        'me' => me,
        _ => hiker,
      };
}

/// Another person shown on the map (route hiker or opt-in nearby hiker).
@immutable
class MapPerson {
  const MapPerson({
    required this.tripId,
    required this.name,
    required this.lat,
    required this.lon,
    this.status = 'active',
    this.subtitle = '',
    this.groupSize = 1,
    this.telegramUri,
    this.sameRoute = true,
  });

  final int tripId;
  final String name;
  final double lat;
  final double lon;

  /// 'active' | 'overdue' | 'sos'
  final String status;
  final String subtitle;
  final int groupSize;
  final Uri? telegramUri;
  final bool sameRoute;
}

String hikerStatusText(AppLocalizations l, String status) => switch (status) {
      'sos' => l.hikerStatusSos,
      'overdue' => l.hikerStatusOverdue,
      _ => l.hikerStatusActive,
    };

/// "12 s ago" / "3 min ago" for the last position ping.
String pingAgoText(AppLocalizations l, int seconds) =>
    seconds < 90 ? l.hikerPingSeconds(seconds) : l.hikerPingMinutes((seconds / 60).round());

/// Round person icon (same look as on the map) for lists and the legend.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.status, this.size = 40});
  final String status;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: PeopleColors.of(status),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: size / 14),
          boxShadow: [
            if (status == 'sos') BoxShadow(color: PeopleColors.sos.withValues(alpha: 0.55), blurRadius: size / 4, spreadRadius: size / 10),
          ],
        ),
        child: Icon(Icons.hiking, color: Colors.white, size: size * 0.6),
      );
}

/// Compact legend: You / Other hiker / SOS alarm / Checkpoint.
class MapLegend extends StatelessWidget {
  const MapLegend({super.key, required this.you, required this.hiker, required this.sos, required this.checkpoint});
  final String you;
  final String hiker;
  final String sos;
  final String checkpoint;

  @override
  Widget build(BuildContext context) {
    Widget row(Widget icon, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 18, child: Center(child: icon)),
            const SizedBox(width: 6),
            Text(text, style: const TextStyle(color: Colors.white, fontSize: 11)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      row(const PersonAvatar(status: 'me', size: 16), you),
      row(const PersonAvatar(status: 'active', size: 16), hiker),
      row(const PersonAvatar(status: 'sos', size: 16), sos),
      row(
        Container(
          width: 12,
          height: 12,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: StkColors.primary, width: 1.5)),
          child: const Text('1', style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900, color: StkColors.primary, height: 1)),
        ),
        checkpoint,
      ),
    ]);
  }
}

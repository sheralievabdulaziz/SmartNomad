import 'dart:convert';

/// Local trip state. Created on-device first (works offline), registered on the server via the
/// action queue (`createTrip`), after which [serverId] / [shareToken] are filled in.
class LocalTrip {
  const LocalTrip({
    required this.localId,
    required this.routeId,
    required this.routeName,
    required this.groupSize,
    required this.startTime,
    required this.expectedReturn,
    this.status = 'planned',
    this.serverId,
    this.shareToken,
    this.shareUrl,
    this.notes,
    this.actualStart,
    this.returnedAt,
    this.serverStatus,
    this.alertLevel = 0,
  });

  final String localId;
  final int routeId;
  final Map<String, dynamic> routeName;
  final int groupSize;
  final DateTime startTime;
  final DateTime expectedReturn;

  /// planned | active | returned | cancelled
  final String status;
  final int? serverId;
  final String? shareToken;
  final String? shareUrl;
  final String? notes;
  final DateTime? actualStart;
  final DateTime? returnedAt;

  /// Last status reported by the server (draft, active, overdue_user, …).
  final String? serverStatus;
  final int alertLevel;

  bool get isActive => status == 'active';
  bool get isPlanned => status == 'planned';
  bool get isOpen => status == 'planned' || status == 'active';
  bool get isRegistered => serverId != null;

  Duration timeLeft(DateTime now) => expectedReturn.difference(now);

  LocalTrip copyWith({
    String? status,
    int? serverId,
    String? shareToken,
    String? shareUrl,
    DateTime? expectedReturn,
    DateTime? actualStart,
    DateTime? returnedAt,
    String? serverStatus,
    int? alertLevel,
  }) =>
      LocalTrip(
        localId: localId,
        routeId: routeId,
        routeName: routeName,
        groupSize: groupSize,
        startTime: startTime,
        expectedReturn: expectedReturn ?? this.expectedReturn,
        status: status ?? this.status,
        serverId: serverId ?? this.serverId,
        shareToken: shareToken ?? this.shareToken,
        shareUrl: shareUrl ?? this.shareUrl,
        notes: notes,
        actualStart: actualStart ?? this.actualStart,
        returnedAt: returnedAt ?? this.returnedAt,
        serverStatus: serverStatus ?? this.serverStatus,
        alertLevel: alertLevel ?? this.alertLevel,
      );

  Map<String, dynamic> toJson() => {
        'localId': localId,
        'routeId': routeId,
        'routeName': routeName,
        'groupSize': groupSize,
        'startTime': startTime.toUtc().toIso8601String(),
        'expectedReturn': expectedReturn.toUtc().toIso8601String(),
        'status': status,
        'serverId': serverId,
        'shareToken': shareToken,
        'shareUrl': shareUrl,
        'notes': notes,
        'actualStart': actualStart?.toUtc().toIso8601String(),
        'returnedAt': returnedAt?.toUtc().toIso8601String(),
        'serverStatus': serverStatus,
        'alertLevel': alertLevel,
      };

  factory LocalTrip.fromJson(Map<String, dynamic> j) => LocalTrip(
        localId: j['localId'] as String,
        routeId: (j['routeId'] as num).toInt(),
        routeName: (j['routeName'] as Map?)?.cast<String, dynamic>() ?? const {},
        groupSize: (j['groupSize'] as num?)?.toInt() ?? 1,
        startTime: DateTime.parse(j['startTime'] as String),
        expectedReturn: DateTime.parse(j['expectedReturn'] as String),
        status: j['status'] as String? ?? 'planned',
        serverId: (j['serverId'] as num?)?.toInt(),
        shareToken: j['shareToken'] as String?,
        shareUrl: j['shareUrl'] as String?,
        notes: j['notes'] as String?,
        actualStart: DateTime.tryParse(j['actualStart'] as String? ?? ''),
        returnedAt: DateTime.tryParse(j['returnedAt'] as String? ?? ''),
        serverStatus: j['serverStatus'] as String?,
        alertLevel: (j['alertLevel'] as num?)?.toInt() ?? 0,
      );

  String encode() => jsonEncode(toJson());
}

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
    this.clientToken,
    this.emergencyTelegramChatId,
    this.telegramUsername,
    this.shareNearby = false,
    this.contactLinked = false,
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

  /// Share token generated on the phone (sent as `client_share_token`), so SMS and the Telegram invite
  /// can reference the trip before it reaches the server.
  final String? clientToken;
  final String? emergencyTelegramChatId;
  final String? telegramUsername;
  final bool shareNearby;

  /// A relative opened the `watch_` invite or a chat id was entered (as reported by the server).
  final bool contactLinked;

  /// Token used in `Trip: <token>` of the SOS SMS and in the Telegram invite link.
  String get token => shareToken ?? clientToken ?? localId.substring(0, 8);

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
    bool? contactLinked,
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
        clientToken: clientToken,
        emergencyTelegramChatId: emergencyTelegramChatId,
        telegramUsername: telegramUsername,
        shareNearby: shareNearby,
        contactLinked: contactLinked ?? this.contactLinked,
      );

  /// Replace the trip's emergency Telegram / nearby settings (empty string clears a value).
  LocalTrip withContacts({String? chatId, String? username, bool? shareNearby}) {
    String? pick(String? v, String? old) => v == null ? old : (v.trim().isEmpty ? null : v.trim());
    final newChat = pick(chatId, emergencyTelegramChatId);
    return LocalTrip(
      localId: localId,
      routeId: routeId,
      routeName: routeName,
      groupSize: groupSize,
      startTime: startTime,
      expectedReturn: expectedReturn,
      status: status,
      serverId: serverId,
      shareToken: shareToken,
      shareUrl: shareUrl,
      notes: notes,
      actualStart: actualStart,
      returnedAt: returnedAt,
      serverStatus: serverStatus,
      alertLevel: alertLevel,
      clientToken: clientToken,
      emergencyTelegramChatId: newChat,
      telegramUsername: pick(username, telegramUsername),
      shareNearby: shareNearby ?? this.shareNearby,
      contactLinked: chatId == null ? contactLinked : newChat != null,
    );
  }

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
        'clientToken': clientToken,
        'emergencyTelegramChatId': emergencyTelegramChatId,
        'telegramUsername': telegramUsername,
        'shareNearby': shareNearby,
        'contactLinked': contactLinked,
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
        clientToken: j['clientToken'] as String?,
        emergencyTelegramChatId: j['emergencyTelegramChatId'] as String?,
        telegramUsername: j['telegramUsername'] as String?,
        shareNearby: j['shareNearby'] as bool? ?? false,
        contactLinked: j['contactLinked'] as bool? ?? false,
      );

  String encode() => jsonEncode(toJson());
}

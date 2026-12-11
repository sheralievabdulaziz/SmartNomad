import 'dart:convert';

/// Everything collected during onboarding. Stored locally first (works fully offline) and synced
/// to `POST /api/auth/register` / `PATCH /api/auth/me` when a connection is available.
class UserProfile {
  const UserProfile({
    this.name = '',
    this.phone = '',
    this.country = '',
    this.age,
    this.experience = 'beginner',
    this.fitness = 'medium',
    this.daysInKg = 0,
    this.hasTent = false,
    this.hasFirstAid = false,
    this.hasWarmClothes = false,
    this.hasPowerBank = false,
    this.contactName = '',
    this.contactPhone = '',
    this.bloodType = '',
    this.allergies = '',
    this.conditions = '',
    this.medications = '',
    this.pledgeAcceptedAt,
    this.serverUserId,
    this.telegramContactLinked = false,
    this.telegramSelfLinked = false,
    this.telegramSelfUsername = '',
    this.telegramContactUsername = '',
  });

  final String name;
  final String phone;
  final String country;
  final int? age;
  final String experience; // beginner | intermediate | experienced
  final String fitness; // low | medium | high
  final int daysInKg;
  final bool hasTent;
  final bool hasFirstAid;
  final bool hasWarmClothes;
  final bool hasPowerBank;
  final String contactName;
  final String contactPhone;
  final String bloodType;
  final String allergies;
  final String conditions;
  final String medications;
  final DateTime? pledgeAcceptedAt;
  final int? serverUserId;
  final bool telegramContactLinked;
  final bool telegramSelfLinked;

  /// @usernames reported by the server for the linked chats ('' when unknown).
  final String telegramSelfUsername;
  final String telegramContactUsername;

  bool get isComplete => name.trim().isNotEmpty && phone.trim().isNotEmpty;
  bool get pledgeAccepted => pledgeAcceptedAt != null;

  /// Free-text medical card for the rescue dashboard (null when empty).
  String? get medicalInfo {
    final parts = <String>[
      if (age != null) 'Age: $age',
      if (bloodType.trim().isNotEmpty) 'Blood type: ${bloodType.trim()}',
      if (allergies.trim().isNotEmpty) 'Allergies: ${allergies.trim()}',
      if (conditions.trim().isNotEmpty) 'Conditions: ${conditions.trim()}',
      if (medications.trim().isNotEmpty) 'Medications: ${medications.trim()}',
    ];
    return parts.isEmpty ? null : parts.join('; ');
  }

  /// Profile fields understood by `/api/ai/chat` and `/api/routes/recommend`.
  Map<String, dynamic> toAiProfile() => {
        'experience_level': experience,
        'fitness_level': fitness,
        'days_in_kyrgyzstan': daysInKg,
        'previous_altitude_experience': experience == 'experienced',
        'has_camping_gear': hasTent,
      };

  /// Body for `POST /api/auth/register` (password added by the caller).
  Map<String, dynamic> toRegisterJson(String language) => {
        'name': name.trim(),
        'phone': phone.trim(),
        if (country.trim().isNotEmpty) 'country': country.trim(),
        'language': language,
        ...toAiProfile(),
        if (contactName.trim().isNotEmpty) 'emergency_contact_name': contactName.trim(),
        if (contactPhone.trim().isNotEmpty) 'emergency_contact_phone': contactPhone.trim(),
        'medical_info': medicalInfo,
        'pledge_accepted': pledgeAccepted,
      };

  UserProfile copyWith({
    String? name,
    String? phone,
    String? country,
    int? age,
    bool clearAge = false,
    String? experience,
    String? fitness,
    int? daysInKg,
    bool? hasTent,
    bool? hasFirstAid,
    bool? hasWarmClothes,
    bool? hasPowerBank,
    String? contactName,
    String? contactPhone,
    String? bloodType,
    String? allergies,
    String? conditions,
    String? medications,
    DateTime? pledgeAcceptedAt,
    int? serverUserId,
    bool? telegramContactLinked,
    bool? telegramSelfLinked,
    String? telegramSelfUsername,
    String? telegramContactUsername,
  }) =>
      UserProfile(
        name: name ?? this.name,
        phone: phone ?? this.phone,
        country: country ?? this.country,
        age: clearAge ? null : (age ?? this.age),
        experience: experience ?? this.experience,
        fitness: fitness ?? this.fitness,
        daysInKg: daysInKg ?? this.daysInKg,
        hasTent: hasTent ?? this.hasTent,
        hasFirstAid: hasFirstAid ?? this.hasFirstAid,
        hasWarmClothes: hasWarmClothes ?? this.hasWarmClothes,
        hasPowerBank: hasPowerBank ?? this.hasPowerBank,
        contactName: contactName ?? this.contactName,
        contactPhone: contactPhone ?? this.contactPhone,
        bloodType: bloodType ?? this.bloodType,
        allergies: allergies ?? this.allergies,
        conditions: conditions ?? this.conditions,
        medications: medications ?? this.medications,
        pledgeAcceptedAt: pledgeAcceptedAt ?? this.pledgeAcceptedAt,
        serverUserId: serverUserId ?? this.serverUserId,
        telegramContactLinked: telegramContactLinked ?? this.telegramContactLinked,
        telegramSelfLinked: telegramSelfLinked ?? this.telegramSelfLinked,
        telegramSelfUsername: telegramSelfUsername ?? this.telegramSelfUsername,
        telegramContactUsername: telegramContactUsername ?? this.telegramContactUsername,
      );

  /// Non-sensitive part (SharedPreferences). Medical fields are stored in secure storage.
  Map<String, dynamic> toJson() => {
        'name': name,
        'phone': phone,
        'country': country,
        'age': age,
        'experience': experience,
        'fitness': fitness,
        'daysInKg': daysInKg,
        'hasTent': hasTent,
        'hasFirstAid': hasFirstAid,
        'hasWarmClothes': hasWarmClothes,
        'hasPowerBank': hasPowerBank,
        'contactName': contactName,
        'contactPhone': contactPhone,
        'pledgeAcceptedAt': pledgeAcceptedAt?.toUtc().toIso8601String(),
        'serverUserId': serverUserId,
        'telegramContactLinked': telegramContactLinked,
        'telegramSelfLinked': telegramSelfLinked,
        'telegramSelfUsername': telegramSelfUsername,
        'telegramContactUsername': telegramContactUsername,
      };

  Map<String, String> medicalJson() =>
      {'bloodType': bloodType, 'allergies': allergies, 'conditions': conditions, 'medications': medications};

  factory UserProfile.fromJson(Map<String, dynamic> j, [Map<String, dynamic> medical = const {}]) => UserProfile(
        name: j['name'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        country: j['country'] as String? ?? '',
        age: (j['age'] as num?)?.toInt(),
        experience: j['experience'] as String? ?? 'beginner',
        fitness: j['fitness'] as String? ?? 'medium',
        daysInKg: (j['daysInKg'] as num?)?.toInt() ?? 0,
        hasTent: j['hasTent'] == true,
        hasFirstAid: j['hasFirstAid'] == true,
        hasWarmClothes: j['hasWarmClothes'] == true,
        hasPowerBank: j['hasPowerBank'] == true,
        contactName: j['contactName'] as String? ?? '',
        contactPhone: j['contactPhone'] as String? ?? '',
        bloodType: medical['bloodType'] as String? ?? '',
        allergies: medical['allergies'] as String? ?? '',
        conditions: medical['conditions'] as String? ?? '',
        medications: medical['medications'] as String? ?? '',
        pledgeAcceptedAt: DateTime.tryParse(j['pledgeAcceptedAt'] as String? ?? ''),
        serverUserId: (j['serverUserId'] as num?)?.toInt(),
        telegramContactLinked: j['telegramContactLinked'] == true,
        telegramSelfLinked: j['telegramSelfLinked'] == true,
        telegramSelfUsername: j['telegramSelfUsername'] as String? ?? '',
        telegramContactUsername: j['telegramContactUsername'] as String? ?? '',
      );

  String encode() => jsonEncode(toJson());
}

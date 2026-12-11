/// "Emergency phrasebook" on the translator screen: built into the app, works with no internet.
class EmergencyPhrase {
  const EmergencyPhrase(this.id, this.ky, this.ru, this.en, this.icon);
  final String id;
  final String ky;
  final String ru;
  final String en;

  /// Material icon code point name used by the grid (kept as a string so tests stay simple).
  final String icon;

  String text(String lang) => switch (lang) {
        'ky' => ky,
        'ru' => ru,
        _ => en,
      };
}

const kEmergencyPhrases = <EmergencyPhrase>[
  EmergencyPhrase('help', 'Жардам керек', 'Мне нужна помощь', 'I need help', 'sos'),
  EmergencyPhrase('village', 'Жакынкы айыл кайда?', 'Где ближайший посёлок?', 'Where is the nearest village?', 'home'),
  EmergencyPhrase('injured', 'Адам жаракат алды', 'Человек травмирован', 'A person is injured', 'medical'),
  EmergencyPhrase('water_food', 'Суу жана тамак керек', 'Нужна вода и еда', 'We need water and food', 'water'),
  EmergencyPhrase('lost', 'Жолдон адашып калдым', 'Потерял тропу', 'I lost the trail', 'lost'),
  EmergencyPhrase('rescue', 'Куткаруучуларды чакыргыла', 'Вызовите спасателей', 'Call the rescuers', 'rescue'),
];

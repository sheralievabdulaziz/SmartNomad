/// Built-in "MChS offline base": short safety answers in ky / ru / en for the AI chat when there is no
/// internet (or the server cannot be reached). Matching is by keywords in any of the three languages;
/// the most specific topic wins (topics are checked in order: injuries first, then "help / lost").
class OfflineTopic {
  const OfflineTopic(this.id, this.keywords, this.ky, this.ru, this.en);
  final String id;
  final List<String> keywords;
  final String ky;
  final String ru;
  final String en;

  String text(String lang) => switch (lang) {
        'ky' => ky,
        'en' => en,
        _ => ru,
      };
}

const kOfflineTopics = <OfflineTopic>[
  OfflineTopic(
    'bleeding',
    ['кров', 'рана', 'порез', 'bleed', 'blood', 'wound', ' cut', ' кан ', 'кан агы', 'жаракат'],
    '🩸 1. Жараатты таза кездеме менен катуу басып туруңуз — 10 мүнөт койо бербеңиз.\n'
        '2. Колду же бутту жүрөктөн бийик көтөрүңүз.\n'
        '3. Кан токтобосо — жарааттан жогору жгут (убактысын жазыңыз), SOS + 112.\n'
        '4. Жараатты таза суу менен жууп, стерилдүү таңуу коюңуз.',
    '🩸 1. Сильно прижмите рану чистой тканью — не отпускайте 10 минут.\n'
        '2. Поднимите руку или ногу выше уровня сердца.\n'
        '3. Кровь не останавливается — жгут выше раны (запишите время), SOS + 112.\n'
        '4. Промойте рану чистой водой и наложите стерильную повязку.',
    '🩸 1. Press hard on the wound with a clean cloth — do not release for 10 minutes.\n'
        '2. Raise the arm or leg above heart level.\n'
        '3. Bleeding does not stop — tourniquet above the wound (note the time), SOS + 112.\n'
        '4. Rinse the wound with clean water and apply a sterile dressing.',
  ),
  OfflineTopic(
    'fracture',
    ['перелом', 'вывих', 'растяж', 'сломал', 'подвернул', 'fractur', 'broken', 'sprain', 'ankle', 'сынык', 'сынды', 'буралып'],
    '🦴 1. Жабыркаган жерди кыймылдатпаңыз.\n'
        '2. Шина коюңуз: таяк же треккинг таякчасы + бинт, эки муунду кармасын.\n'
        '3. Сууктан коргоңуз, ооруну басуучу дары бериңиз.\n'
        '4. Өзү баса албаса — SOS + 112, жалгыз калтырбаңыз.',
    '🦴 1. Не двигайте повреждённое место.\n'
        '2. Наложите шину: палка или треккинговая палка + бинт, фиксируя два сустава.\n'
        '3. Защитите от холода, дайте обезболивающее.\n'
        '4. Идти сам не может — SOS + 112, не оставляйте одного.',
    '🦴 1. Do not move the injured limb.\n'
        '2. Splint it: a stick or trekking pole + bandage, fixing the joints above and below.\n'
        '3. Keep the person warm, give a painkiller.\n'
        '4. Cannot walk — SOS + 112, do not leave them alone.',
  ),
  OfflineTopic(
    'cold',
    ['переохлаж', 'замерз', 'холод', 'обмороз', 'hypotherm', 'cold', 'frost', 'freez', 'үшү', 'суук', 'тоңду'],
    '🥶 1. Шамалдан жашыныңыз, нымдуу кийимди кургак кийимге алмаштырыңыз.\n'
        '2. Уктоочу баштыкка, жылуу ичимдик (спирт эмес) жана таттуу тамак бериңиз.\n'
        '3. Үшүгөн жерди ушалабаңыз, жылуу (ысык эмес) суу менен жылытыңыз.\n'
        '4. Калтыроо токтоп, адам уйкусурап калса — бул коркунучтуу: SOS + 112.',
    '🥶 1. Укройтесь от ветра, смените мокрую одежду на сухую.\n'
        '2. Спальник, тёплое питьё (не алкоголь) и сладкая еда.\n'
        '3. Обмороженное место не растирайте, согревайте тёплой (не горячей) водой.\n'
        '4. Дрожь прекратилась, человек засыпает — это опасно: SOS + 112.',
    '🥶 1. Get out of the wind, change wet clothes for dry ones.\n'
        '2. Sleeping bag, warm drinks (no alcohol) and sugary food.\n'
        '3. Do not rub frostbitten skin; rewarm it in warm (not hot) water.\n'
        '4. Shivering stopped and the person is drowsy — dangerous: SOS + 112.',
  ),
  OfflineTopic(
    'altitude',
    ['горн', 'высот', 'altitude', 'ams', 'тоо оору', 'бийиктик', 'головная боль', 'тошн', 'headache', 'баш оору'],
    '⛰ Тоо оорусу: баш оору, жүрөк айлануу, алсыздык, уйкусуздук.\n'
        '1. Бийиктикке чыкпаңыз, эс алыңыз, көп суу ичиңиз.\n'
        '2. Абалы оорлосо — дароо 300–500 м төмөн түшүңүз.\n'
        '3. Чалыркоо, жөтөл, демигүү — шашылыш түшүү жана SOS + 112.\n'
        '4. 3000 мден жогору күнүнө 300–500 мден ашык көтөрүлбөңүз.',
    '⛰ Горная болезнь: головная боль, тошнота, слабость, бессонница.\n'
        '1. Не поднимайтесь выше, отдохните, пейте больше воды.\n'
        '2. Стало хуже — сразу спуститесь на 300–500 м.\n'
        '3. Шаткая походка, кашель, одышка в покое — срочный спуск и SOS + 112.\n'
        '4. Выше 3000 м набирайте не больше 300–500 м в день.',
    '⛰ Altitude sickness: headache, nausea, weakness, poor sleep.\n'
        '1. Do not go higher, rest, drink plenty of water.\n'
        '2. Getting worse — descend 300–500 m right away.\n'
        '3. Unsteady walk, cough, breathless at rest — descend urgently, SOS + 112.\n'
        '4. Above 3000 m gain no more than 300–500 m of sleeping altitude a day.',
  ),
  OfflineTopic(
    'heat',
    ['солнеч', 'тепловой', 'перегрев', 'жара', 'ожог', 'heat', 'sunburn', 'sunstroke', 'күн өт', 'ысык', 'күйүк'],
    '☀️ 1. Көлөкөгө алып барыңыз, кийимин бошотуңуз.\n'
        '2. Муздак суу менен нымдап, желпиңиз; аз-аздан суу ичириңиз.\n'
        '3. Баш кийим, 50+ күн кремин, кара көз айнек колдонуңуз — тоодо күн күчтүү.\n'
        '4. Эс-учун жоготсо — SOS + 112.',
    '☀️ 1. Уведите в тень, ослабьте одежду.\n'
        '2. Смачивайте прохладной водой, обмахивайте; пить понемногу.\n'
        '3. Головной убор, крем SPF 50+, тёмные очки — в горах солнце сильнее.\n'
        '4. Спутанность сознания или обморок — SOS + 112.',
    '☀️ 1. Move to shade, loosen clothing.\n'
        '2. Cool with water and fan; small sips of water.\n'
        '3. Hat, SPF 50+ and sunglasses — mountain sun is stronger.\n'
        '4. Confusion or fainting — SOS + 112.',
  ),
  OfflineTopic(
    'emergency',
    ['sos', 'help', 'emergency', 'lost', 'помог', 'спас', 'заблуд', 'потерял', 'жардам', 'куткар', 'адаш', 'тез жардам'],
    '🚨 1. Колдонмодогу SOS баскычын басыңыз жана 112ге чалыңыз (ӨКМ).\n'
        '2. Адашсаңыз — токтоңуз, ордуңуздан жылбаңыз, жылуу кийиниңиз.\n'
        '3. Байланыш жок болсо — бийигирээк ачык жерге чыгыңыз, SMS SOS жөнөтүңүз.\n'
        '4. Түнкүсүн жолго чыкпаңыз. Жарык, ышкырык, ачык түстүү кийим менен белги бериңиз.',
    '🚨 1. Нажмите SOS в приложении и позвоните 112 (МЧС).\n'
        '2. Если заблудились — остановитесь, оставайтесь на месте, утеплитесь.\n'
        '3. Нет связи — поднимитесь на открытое место повыше, отправьте SMS SOS.\n'
        '4. Не идите в темноте. Подавайте сигналы фонарём, свистком, яркой одеждой.',
    '🚨 1. Press SOS in the app and call 112 (MChS rescue).\n'
        '2. If lost — stop, stay where you are, put on warm layers.\n'
        '3. No signal — climb to a higher open spot and send the SOS SMS.\n'
        '4. Do not walk in the dark. Signal with a torch, whistle or bright clothing.',
  ),
  OfflineTopic(
    'storm',
    ['гроз', 'молни', 'погод', 'дожд', 'снег', 'туман', 'storm', 'lightning', 'thunder', 'weather', 'rain', 'snow', 'fog',
        'чагылган', 'күн күркүр', 'аба ырайы', 'жамгыр', ' кар '],
    '⛈ 1. Кырдан, чокудан жана жалгыз бактардан алыс болуңуз, төмөн түшүңүз.\n'
        '2. Чагылганда — темир буюмдарды (таякча) алыс коюңуз, рюкзакка чөгөлөп отуруңуз.\n'
        '3. Туман же кар — белгиленген жолдо калыңыз, болбосо токтоп күтүңүз.\n'
        '4. Тоодо аба ырайы тез өзгөрөт: эртең менен эрте чыгып, түштөн кийин кайтыңыз.',
    '⛈ 1. Уйдите с гребня, вершины и от одиночных деревьев, спускайтесь ниже.\n'
        '2. Гроза — металлические вещи (палки) в сторону, присядьте на рюкзак.\n'
        '3. Туман или снег — держитесь размеченной тропы, иначе остановитесь и переждите.\n'
        '4. Погода в горах меняется быстро: выходите рано утром, возвращайтесь после обеда.',
    '⛈ 1. Leave ridges, summits and lone trees; get lower.\n'
        '2. Lightning — put metal (poles) away, crouch on your backpack.\n'
        '3. Fog or snow — stay on the marked trail, otherwise stop and wait.\n'
        '4. Mountain weather changes fast: start early, turn back in the early afternoon.',
  ),
  OfflineTopic(
    'river',
    ['река', 'брод', 'переправ', 'river', 'ford', 'cross', 'дарыя', 'суу кеч', 'өзөн', ' сай '],
    '🌊 1. Тез агымдуу же тизеден терең сууну кечпеңиз.\n'
        '2. Эртең менен эрте кечиңиз — түштөн кийин мөңгү суусу көбөйөт.\n'
        '3. Рюкзактын белин чечиңиз, таякча менен, агымга бет алып кечиңиз.\n'
        '4. Шек болсо — кайтыңыз. Суу каптаса: аркаңыз менен, буттарыңыз алдыда.',
    '🌊 1. Не переходите быструю реку или воду выше колена.\n'
        '2. Переходите рано утром — после обеда ледниковой воды больше.\n'
        '3. Расстегните пояс рюкзака, идите с палками, лицом против течения.\n'
        '4. Сомневаетесь — возвращайтесь. Сбило с ног: на спину, ногами вперёд.',
    '🌊 1. Do not cross fast water or water above the knee.\n'
        '2. Cross early in the morning — glacier rivers rise in the afternoon.\n'
        '3. Unbuckle the hip belt, use poles, face upstream.\n'
        '4. In doubt — turn back. Swept away: on your back, feet first.',
  ),
  OfflineTopic(
    'water',
    ['вода', 'пить', 'жажд', 'water', 'drink', 'thirst', 'суу ич', 'суусад', 'ичүүчү суу'],
    '💧 1. Күнүнө 2–3 л ичиңиз, бийиктикте көбүрөөк.\n'
        '2. Булак суусун да кайнатыңыз же таблетка/фильтр колдонуңуз.\n'
        '3. Малдар жайылган жерден төмөн суу алууга этият болуңуз.\n'
        '4. Суусуздануу белгилери: баш оору, кочкул заара — токтоп суу ичиңиз.',
    '💧 1. Пейте 2–3 л в день, на высоте больше.\n'
        '2. Даже родниковую воду кипятите или используйте таблетки/фильтр.\n'
        '3. Осторожно с водой ниже пастбищ и стоянок скота.\n'
        '4. Признаки обезвоживания: головная боль, тёмная моча — остановитесь и попейте.',
    '💧 1. Drink 2–3 l a day, more at altitude.\n'
        '2. Boil, filter or treat even spring water.\n'
        '3. Be careful with water below pastures and livestock.\n'
        '4. Signs of dehydration: headache, dark urine — stop and drink.',
  ),
  OfflineTopic(
    'packing',
    ['снаряж', 'взять', 'собра', 'рюкзак', 'одежд', 'pack', 'gear', 'bring', 'equipment', 'жабдык', 'алып', 'кийим'],
    '🎒 Негизги жабдык: жылуу катмарлар + жамгыр күрмө, баш кийим, кол кап,\n'
        'треккинг бут кийими, фонарь + запас батарея, power bank, аптечка,\n'
        '2 л суу, тамак (+1 күндүк запас), карта офлайн, ышкырык, күн кремин.\n'
        'Маршрутту жана кайтуу убактысын жакындарыңызга айтыңыз.',
    '🎒 Основное снаряжение: тёплые слои + дождевик, шапка, перчатки,\n'
        'треккинговая обувь, фонарь + батарейки, power bank, аптечка,\n'
        '2 л воды, еда (+ запас на 1 день), офлайн-карта, свисток, крем от солнца.\n'
        'Сообщите близким маршрут и время возвращения.',
    '🎒 Essentials: warm layers + rain jacket, hat, gloves,\n'
        'hiking boots, headlamp + spare batteries, power bank, first-aid kit,\n'
        '2 l of water, food (+1 spare day), offline map, whistle, sunscreen.\n'
        'Tell someone your route and return time.',
  ),
  OfflineTopic(
    'animals',
    ['собак', 'змея', 'змей', 'медвед', 'укус', 'клещ', 'dog', 'snake', 'bear', 'bite', 'tick', ' ит ', ' иттер', 'жылан', 'аюу', 'чакты'],
    '🐕 Чабандардын иттери: токтоңуз, чуркабаңыз, ээсин чакырыңыз, таякча менен коргонуңуз.\n'
        'Жылан чакса: тынч болуңуз, кол-бутту кыймылдатпаңыз, жгут салбаңыз — SOS + 112.\n'
        'Кене: пинцет менен айландырып алыңыз, жерин дезинфекциялаңыз.\n'
        'Аюуну көрсөңүз — акырын артка чегиниңиз, качпаңыз.',
    '🐕 Пастушьи собаки: остановитесь, не бегите, зовите хозяина, прикройтесь палками.\n'
        'Укус змеи: покой, не двигайте конечностью, без жгута — SOS + 112.\n'
        'Клещ: выкрутите пинцетом, обработайте место укуса.\n'
        'Увидели медведя — медленно отходите, не убегайте.',
    '🐕 Shepherd dogs: stop, do not run, call the owner, keep poles between you.\n'
        'Snake bite: keep calm and still, no tourniquet — SOS + 112.\n'
        'Tick: twist it out with tweezers, disinfect the spot.\n'
        'Bear: back away slowly, never run.',
  ),
];

const kOfflineDefault = OfflineTopic(
  'default',
  [],
  '📴 Интернет жок — МЧСтин офлайн базасы иштеп жатат. Сураңыз: кан агуу, сынык, суук тийүү, тоо оорусу,\n'
      'чагылган, дарыядан өтүү, суу, жабдык, жаныбарлар. Коркунучта — SOS баскычы жана 112.',
  '📴 Нет интернета — работает офлайн-база МЧС. Спросите про: кровотечение, перелом, переохлаждение,\n'
      'горную болезнь, грозу, переправу через реку, воду, снаряжение, животных. В опасности — кнопка SOS и 112.',
  '📴 No internet — the offline MChS base is answering. Ask about: bleeding, fractures, hypothermia,\n'
      'altitude sickness, storms, river crossings, water, gear, animals. In danger — the SOS button and 112.',
);

/// The best offline topic for [text] (falls back to [kOfflineDefault]).
OfflineTopic offlineTopic(String text) {
  final t = ' ${text.toLowerCase()} ';
  for (final topic in kOfflineTopics) {
    if (topic.keywords.any(t.contains)) return topic;
  }
  return kOfflineDefault;
}

OfflineTopic offlineTopicById(String id) =>
    kOfflineTopics.firstWhere((t) => t.id == id, orElse: () => kOfflineDefault);

# MileniAmp — Spec-Driven Development (SDD)

**Версія специфікації:** 1.0  
**Продукт:** MileniAmp  
**Цільовий реліз:** 0.1.0, локальний MVP  
**Дата:** 24.12.2026  
**Мова документа:** українська  
**Статус:** специфікація для реалізації; не вихідний код готового застосунку.

## 1. Мета і правила використання специфікації

Створити легкий нативний аудіоплеєр для macOS із функціональністю класичного Winamp 2.x: компактні незалежні панелі, відтворення локальних аудіофайлів, плейлист, десятисмуговий EQ, spectrum, змінні теми та імпорт дозволених WSZ.

Продукт має незалежну візуальну ідентичність: власні іконки, графіка, компонування та кольори. Не включати захищені ресурси Winamp, чужі скіни чи точну візуальну копію без підтверджених прав. Форматна сумісність не є дозволом на повторне поширення таких ресурсів.

SDD означає Spec-Driven Development: **специфікація → план → задачі → реалізація → тести → перевірка вимог**. Цей документ містить усі ці рівні й є єдиним джерелом істини для MVP. Якщо команда використовуватиме окремі spec.md, plan.md, tasks.md, constitution.md, вони мають бути похідними від відповідних розділів, а не суперечити їм.

Базове дослідження: retro-player-macos-architecture-uk.md, створене 24.12.2026. Ця специфікація уточнює і звужує його до MVP. За суперечності щодо MVP пріоритет має цей документ. Дата джерел не означає, що всі API вже перевірено практично.

## 2. Constitution: незмінні інженерні принципи

C-01. **Native first.** Swift 6, AppKit, AVFAudio/Core Audio, Accelerate, Foundation. Не використовувати Electron, Qt, браузерний frontend або сторонній аудіорушій у baseline MVP.

C-02. **KISS / YAGNI.** Не створювати універсальну плагінну систему, власні кодеки, SQLite чи синхронізацію до потреби; один застосунок, один SPM package за необхідності. Просте рішення, яке проходить acceptance tests, пріоритетне.

C-03. **SOLID / DRY з обґрунтуванням.** Відокремити PlayerDomain, AudioBackend, UI, імпорт та persistence. Не вводити абстракцію лише для абстракції.

C-04. **Test-first для домену.** Спочатку перевірюваний контракт і тести queue, state machine, parsing; інтеграційні тести AVAudioEngine та UI після цього.

C-05. **Єдине джерело стану.** Play/pause/stop/seek з усіх вікон, меню та системних команд проходять той самий coordinator. UI не керує AVAudioNode напряму.

C-06. **Real-time безпека.** Audio render/tap не блокується на I/O, UI, logging, await чи allocation під кожен callback. Renderer не може затримувати звук.

C-07. **Локальність і приватність.** Немає telemetry, accounts, analytics, автозавантаження ресурсів або мережевого доступу за замовчуванням.

C-08. **Ліцензії.** Власний код — запропоновано MIT. Допустимі залежності baseline: системні Apple API та ZIPFoundation (MIT), зафіксована перевірена версія. Інші — лише через ADR і license review. Не використовувати чужий proprietary UI та захищені assets без підтверджених прав.

C-09. **У кожної вимоги є ID і acceptance criteria.** Кожна задача посилається на вимоги; статус DONE лише після потрібних перевірок. Не заявляти виконані тести без запуску.

C-10. **Безпечні зміни.** Малі ревізії, незалежні коміти, regression tests, без масового рефакторингу поза задачею. Не видаляти дані користувача без явної дії.

C-11. **Buildable increments.** Після кожного вертикального етапу macOS application має збиратися і запускатися, навіть якщо частина feature flags ще вимкнена.

C-12. **Доступність і помилки.** Кожен інтерактивний елемент має зрозумілий опис, keyboard path, контрольований error і тест. Не ігнорувати помилки I/O і permission.

## 3. Межі продукту

### 3.1 Цільова платформа

| Параметр | Значення |
|---|---|
| OS | macOS 14+ (пропозиція; перевірити deployment target) |
| CPU | Apple Silicon arm64; Universal не обов'язково |
| Toolchain | Swift 6 language mode, сумісний Xcode; зафіксувати версію в T-001 |
| UI | AppKit, native menu bar |
| Audio | AVAudioEngine, AVAudioPlayerNode, AVAudioFile, AVAudioUnitEQ |
| DSP | Accelerate/vDSP |
| Theme archive | ZIPFoundation після pin і license review |
| State | Codable JSON у Application Support |
| Мова UI | Українська й англійська; системна locale, fallback en |
| Мережа | Відсутня у MVP |
| Дистрибуція | Локальна .app, GitHub Release/DMG після signing review |

### 3.2 Релізи

| Можливість | MVP 0.1.0 | Наступний реліз |
|---|---|---|
| Play/pause/stop/seek/next/previous | MUST | |
| MP3, PCM WAV/AIFF, AAC/M4A, ALAC | MUST після device tests | |
| FLAC | MUST випробувати; оголосити підтримку після успішних тестів | Сторонній decoder за потреби |
| Volume/balance/repeat/shuffle | MUST | |
| Playlist drag/drop, reorder, M3U/M3U8, PLS | MUST | |
| Окремі player/EQ/playlist windows, docking | MUST | |
| Власна тема, індивідуальний масштаб панелей і пресети 1×–4× | MUST | Розширені теми |
| Імпорт дозволених WSZ з мінімальним підмножинним профілем | MUST | Розширена сумісність |
| 10-band EQ, preamp, presets | MUST | EQF import |
| Spectrum і waveform | MUST | Metal visualizer |
| Now Playing/media keys | SHOULD, public API only | Додаткові маршрути |
| Persistence / security-scoped bookmarks | MUST | |
| Gapless / ReplayGain | NOT MVP | Beta |
| Internet radio, HLS, CUE, media library | NOT MVP | Beta / 1.0 |
| SFBAudioEngine, projectM, MilkDrop | NOT MVP | окремий spike/license review |
| Win32 plugin DLL, DRM, відео, сценарії Winamp Modern | OUT | Не заплановано |

MUST — критерій випуску; SHOULD — реалізувати або явно задокументувати blocker; NOT MVP — не реалізовувати у 0.1.0 без зміни специфікації.

### 3.3 Персони

- P-01: власник локальної музичної колекції, хоче швидко слухати файли без облікового запису.
- P-02: прихильник ретро-аудіоплеєрів, хоче незалежні компактні панелі, EQ та теми.
- P-03: користувач macOS із NAS або зовнішнім диском, хоче зберігати чергу без дублювання медіафайлів.

## 4. Spec: user stories, вимоги і критерії приймання

### 4.1 Player transport

**US-01:** Як користувач, я хочу відкривати та слухати локальний файл, керувати позицією і гучністю.

| ID | Вимога | Критерій приймання |
|---|---|---|
| FR-001 | Open File через NSOpenPanel, Finder open documents | Валідний доступний файл створює entry та готовий стан, явний Open-and-Play запускає |
| FR-002 | Play / pause / resume | Pause зберігає позицію; resume продовжує; нема дублювання schedule |
| FR-003 | Stop | Зупиняє output, позиція 0; stale callback не запускає трек |
| FR-004 | Seek | Clamp у [0,duration]; paused лишається paused; playing відновлюється |
| FR-005 | Next/previous | Детермінована queue policy, без out-of-bounds |
| FR-006 | Volume 0…1, balance -1…1 | Значення clamp, finite validation; volume 0 приглушує, не pause |
| FR-007 | Repeat off/one/all та shuffle | Кожен entry один раз за shuffle cycle, repeat згідно правил |
| FR-008 | Display current title, elapsed/remaining time, duration, state | Невідоме значення показано як —, не вигадується bitrate/duration. Повний плеєр і мініплеєр використовують назву з тега Title, за його відсутності показують ім’я файлу. Альбом розташований над назвою в мініплеєрі, має відтінок альбому з плейлиста та вміщується в наявну висоту. |
| FR-009 | Unsupported, corrupt, missing або denied file | Локалізована помилка, app не падає, черга не губиться |
| FR-010 | Output change / sleep-wake | Recovery або зрозуміла помилка; не autoplay після stop |
| FR-011 | MP3, WAV/AIFF, AAC/M4A, ALAC, FLAC test matrix | Документовано supported/unsupported за фактичним запуском; базові формати мають пройти |

**AC-01:** Given пауза на 10 с, When користувач натискає Play, Then звук відновлюється з відповідної позиції, а не з 0.

**AC-02:** Given трек A завантажується, When користувач відкриває B та C, Then completion A/B не змінює C.

**AC-03:** Given трек A грає, When Stop, Then стан stopped, позиція 0, output silent; наступний Play відтворює A з початку.

**AC-04:** Given paused, When seek, Then позиція оновлюється після seek, без автоматичного відтворення.

### 4.2 Playlist

**US-02:** Як користувач, я хочу створити й організувати чергу з файлів і папок.

| ID | Вимога | Критерій приймання |
|---|---|---|
| FR-012 | Add files/folders/drag-drop | Batch append, cancellation, заборона symlink recursion |
| FR-013 | Reorder, multiselection, remove, clear | Стабільний QueueEntryID; clear не видаляє аудіофайли |
| FR-014 | Double-click entry | Вибраний track відкривається і грає |
| FR-015 | Import M3U/M3U8/PLS | Relative paths відносно плейлиста; missing entries з diagnostics |
| FR-016 | Export M3U8 та PLS | Round-trip зберігає порядок, дублікати й доступні локальні paths |
| FR-017 | Playlist indicators | Count, current marker, known duration sum із ознакою неповноти. Рядок показує наявні поля виконавця, альбому й назви різними відтінками в одному тексті. За відсутності тегів показується лише назва треку. Підказка з доступними текстовими й числовими тегами з’являється через 8 секунд наведення. Суміжні блоки перемикають відтінок фону на межі папки або відомого альбому. |
| FR-018 | Save/restore queue | Після relaunch черга зберігається; не autoplay |

**AC-05:** Given два записи з одним URL, When видалено один QueueEntryID, Then другий лишається.

**AC-06:** Given трек B грає, When B переміщено в іншу позицію, Then звук не перезапускається і cursor має той самий ID.

**AC-07:** Given UTF-8 playlist з відносним шляхом і відсутнім файлом, When import, Then валідний запис додано, відсутній позначено як unavailable, відсутній доступ не ігнорується.

### 4.3 Equalizer

**US-03:** Як користувач, я хочу змінювати тембр і зберігати пресети.

| ID | Вимога | Критерій приймання |
|---|---|---|
| FR-019 | 10 gain bands | Кожен band регулюється незалежно, dB видно |
| FR-020 | Preamp і bypass | Bypass зберігає налаштування; preamp finite/clamped |
| FR-021 | Presets: Flat, власний save/load/delete | Flat: усі gains/preamp 0; custom round-trip |
| FR-022 | Урахування sample rate | Смуга біля/вище Nyquist не створює invalid filter |
| FR-023 | Peak/clipping indication | Overload indicator не змінює звук автоматично; не заявляти bit-perfect |

**AC-08:** Given preset з підсиленням, When EQ Off → On, Then усі налаштування відновлені без перезапуску треку.

**AC-09:** Given некоректне gain значення NaN/Infinity, When apply preset, Then відмова або нормалізація за задокументованим правилом; graph не падає.

### 4.4 AppKit UI та вікна

**US-04:** Як користувач, я хочу компактні незалежні панелі з ретро-естетикою та зручним керуванням.

| ID | Вимога | Критерій приймання |
|---|---|---|
| FR-024 | Player, Playlist, Equalizer — незалежні AppKit windows | View menu відкриває/приховує другорядні панелі. Типове розташування — Player, Equalizer, Playlist вертикально впритул зі спільним лівим краєм. Якщо стос не вміщується на дисплеї, панелі залишаються в доступній області. Закриття Player завершує застосунок через звичайний шлях Quit зі збереженням сеансу. |
| FR-025 | Власна візуальна тема | Оригінальні іконки, кольори, компонування. У заголовку плеєра Liquid Glass іконка MileniAmp зліва, статус треку справа. Авторство задокументовано. |
| FR-026 | Перетягування і snapping | Snap у межах 8 pt, detach після 12 pt. У Liquid Glass панелі вирівнюються по краю під час перетягування. Стики зберігаються після масштабування й повторного запуску. Переміщення плеєра переносить усі відкриті панелі зі збереженням їхніх відносних позицій |
| FR-027 | Зміна розміру панелей | Нижній правий кут масштабує статичні панелі пропорційно. Плейлист зі змінним макетом розтягується по ширині й висоті, з Option масштабується пропорційно. Liquid Glass використовує типовий масштаб 70% від макета 660×289 pt і шрифт назв треків 17 pt у макеті. Кутовий індикатор найнижчої відкритої панелі задає єдиний масштаб усіх відкритих панелей. Права межа плейлиста змінює лише ширину, нижня лише висоту. Ці розміри зберігаються окремо від масштабу. Курсор відповідає напрямку зміни розміру. Масштаб і розміри зберігаються, а вміст і hit-testing відповідають frame. |
| FR-028 | Multi-monitor | Під час перетягування між дисплеями Liquid Glass використовує спільні координати робочого столу, зберігає стики й підлаштовує групу під доступну область після відпускання миші. Група повертається в доступну область після від’єднання дисплея. |
| FR-029 | Native menus і shortcuts | File/Open, Playback, View, Window, Quit; commands через router |
| FR-030 | Accessibility | VoiceOver labels/value, keyboard focus, AX identifiers для UI tests |
| FR-031 | Закриття і згортання панелей | Плейлист та еквалайзер можна закрити і відкрити повторно. Згортання плеєра ховає відкриті другорядні панелі. Відновлення плеєра з Dock повертає лише панелі, відкриті до згортання. Відтворення продовжується. Компактний мініплеєр Liquid Glass має плаваючий рівень і тимчасово ховає повний плеєр і його панелі. Повернення до повного режиму відновлює лише відкриті на момент перемикання панелі. Dock відкриває поточний режим. |

**AC-10:** Given плейлист і EQ snapped, When користувач переміщує групу, Then відносні позиції не змінюються; жодне вікно не рухається двічі через цикл.

**AC-11:** Given зовнішній монітор 1× і Retina, When перемістити вікно, Then масштабування controls залишається коректним, а кнопки доступними.

### 4.5 Теми і WSZ

**US-05:** Як користувач, я хочу локально імпортувати сумісну тему, якою маю право користуватися.

| ID | Вимога | Критерій приймання |
|---|---|---|
| FR-032 | Native theme manifest | Власна default theme доступна навіть без зовнішнього архіву |
| FR-033 | Import WSZ / WAL | Локальний ZIP/WSZ/WAL з обмеженою валідацією архіву. Для WAL підтримуються статичні макети плеєра, плейлиста й еквалайзера за ADR 006. |
| FR-034 | Supported subset | Перевірені color/palette та дозволені растрові ресурси прив'язуються до незалежних theme tokens; unsupported assets позначені |
| FR-035 | Diagnostics | Звіт про missing, corrupt, unsafe, unsupported resources. Успішний WAL не відкриває діалог; штатні підстановки видно в менеджері скінів, деталі доступні за запитом. |
| FR-036 | Atomic switch | Після успішної валідації theme змінюється без restart; після failed import поточна збережена |
| FR-037 | Remove theme / fallback | Видаляється тільки локальний кеш теми; user source не видаляється |
| FR-038 | Asset provenance | Default themes тільки власні або дозволені; не завантажувати чужі теми |

Профіль WSZ-MVP: ZIP (без encryption), case-insensitive canonical filenames, один рівень спільного root directory, валідні BMP/TXT допустимих семантичних категорій, PLEDIT.TXT/VISCOLOR.TXT як джерела окремих параметрів. Непідтримані ANI/CUR, REGION або специфічні legacy UI layout/state resources не виконувати; повідомляти diagnostics. Це мінімальний імпортер сумісних ресурсів, не повна візуальна реконструкція чужих тем.

**AC-12:** Given самостійно створений валідний fixture WSZ, When import, Then theme доступна, дозволені ресурси застосовані й playback не переривається.

**AC-13:** Given ZIP із ../ або символічним посиланням, When import, Then reject без записів поза staging/cache та без зміни активної теми.

**AC-14:** Given corrupt bitmap у required asset, When import, Then відмова або явно задокументований native fallback; app не зависає.

### 4.6 Spectrum та waveform

**US-06:** Як користувач, я хочу бачити реакцію плеєра на аудіо без затримок відтворення.

| ID | Вимога | Критерій приймання |
|---|---|---|
| FR-039 | Spectrum 30 FPS target | FFT із PCM tap, bounded buffer, normalized dB |
| FR-040 | Waveform/oscilloscope mode | Візуалізація поточного PCM snapshot |
| FR-041 | Pause, stop, seek | Decay/flush без старих PCM після seek |
| FR-042 | Hidden analyzer | Worker вимикається, tap/consumer звільняють ресурси |
| FR-043 | Backpressure | Дозволено drop visual frame, не блокувати audio callback |

### 4.7 Persistence та інтеграція

| ID | Вимога | Критерій приймання |
|---|---|---|
| FR-044 | State JSON schema v1 | Atomic write, known defaults, corrupt state → recovery |
| FR-045 | Persistent file access | Security-scoped bookmarks; stale bookmark → repair/error |
| FR-046 | Restore windows/theme/EQ/volume | Після launch відновлено settings, playback не autoplay |
| FR-047 | Now Playing/media keys (SHOULD) | Public API; якщо не працює на target OS, задокументувати |
| FR-048 | NAS/external volumes | Unavailable track, no destructive cleanup; retry на явну дію |
| FR-049 | Localization uk/en | Усі видимі app labels/errors localized; fallback en |
| FR-050 | Privacy | No telemetry, external network, microphone/Screen Recording permissions |

## 5. Plan: технічна архітектура

### 5.1 Компоненти

```mermaid
flowchart TD
  GUI[AppKit windows and menus] --> Router[PlayerCommandRouter]
  Router --> Session[PlayerSession actor]
  Session --> Queue[QueueState]
  Session --> Backend[AudioBackend]
  Backend --> AV[AVFAudio implementation]
  AV --> Tap[Bounded PCM buffer]
  Tap --> Analyzer[vDSP analyzer]
  Analyzer --> GUI
  Session --> Storage[StateStore]
  Router --> Themes[ThemeCoordinator]
  Themes --> Import[Bounded WSZ importer]
  Themes --> GUI
  Router --> System[SystemIntegration]
```

| Target/каталог | Відповідальність | Межа залежностей |
|---|---|---|
| PlayerDomain | Entities, queue policy, machine state, commands | Foundation only |
| AudioKit | AudioBackend port, AVFAudio implementation, DSP | PlayerDomain |
| PlaylistKit | Playlist parsers/export, file enumeration | PlayerDomain, Foundation |
| ThemeKit | Manifest, archive and validation | Foundation, ZIPFoundation, image decoding |
| App | AppKit windows, router, composition root, native renderer | Core targets |
| StorageKit | JSON, bookmark manager | Domain/Foundation |
| VisualizationKit | PCM consumer, vDSP | AudioKit primitives |
| SystemIntegration | Media commands/Finder integration | Public commands, snapshot |

Для MVP допустимо об'єднати дрібні targets у RetroCore, але зберегти відповідальності в окремих каталогах. Не будувати модулі для ще не реалізованих функцій.

### 5.2 Контракти (проектні, не готовий API implementation)

```swift
import Foundation

struct TrackID: Hashable, Codable, Sendable {
    let rawValue: UUID
}

struct QueueEntryID: Hashable, Codable, Sendable {
    let rawValue: UUID
}

struct Track: Codable, Sendable {
    let id: TrackID
    let sourceURL: URL
    var title: String?
    var duration: TimeInterval?
}

struct QueueEntry: Codable, Sendable {
    let id: QueueEntryID
    let track: Track
}

enum PlaybackPhase: String, Sendable, Codable {
    case idle, loading, ready, playing, paused, seeking, stopped, failed
}

enum RepeatMode: String, Sendable, Codable {
    case off, one, all
}

enum PlayerIntent: String, Sendable {
    case play, pause, stop
}

struct PlaybackSnapshot: Sendable {
    let generation: UInt64
    let phase: PlaybackPhase
    let entryID: QueueEntryID?
    let position: TimeInterval
    let duration: TimeInterval?
    let volume: Float
    let balance: Float
    let message: String?
}

enum PlayerCommand: Sendable {
    case open(QueueEntryID, autoplay: Bool)
    case play, pause, stop, next, previous
    case seek(TimeInterval)
    case setVolume(Float)
    case setBalance(Float)
    case setRepeat(RepeatMode)
    case setShuffle(Bool)
}

enum BackendEvent: Sendable {
    case ended(generation: UInt64)
    case failed(generation: UInt64, message: String)
}

protocol AudioBackend: Sendable {
    func load(_ track: Track, generation: UInt64) async throws
    func play() async throws
    func pause() async
    func stop() async
    func seek(to seconds: TimeInterval, generation: UInt64) async throws
    func setVolume(_ gain: Float) async
    func setBalance(_ pan: Float) async
    func events() async -> AsyncStream<BackendEvent>
}
```

Контракти уточнюються після T-002. Не дублювати state між views. Якщо backend async operation завершується після зміни generation, вона не має права змінити session state або залишити output попереднього треку. Скасування операції має також нейтралізувати побічні ефекти backend. Явно визначити generation для кожного schedule. AVAudio graph — serial owner; UI на MainActor. Snapshot updates не частіше 15–30 Гц, analyzer окремо.

### 5.3 State transition

| From | Command/event | To | Побічні ефекти |
|---|---|---|---|
| idle/stopped | open entry | loading | generation +1, cancel prior |
| loading | load success | ready/playing | залежно від intent |
| loading | pause | loading | intent pause; після load ready/paused |
| ready/paused | play | playing | schedule/resume |
| playing | pause | paused | position freeze |
| playing/paused/ready | seek | seeking | generation +1, anchor update |
| seeking | seek success | playing/paused/ready | restore latest intent |
| playing | ended active generation | loading/stopped | repeat/next policy |
| any | stop | stopped | generation +1, cancel, reset position |
| any | backend failure active generation | failed | stop output, report |
| any | stale event | unchanged | ignore |

Команда Stop має пріоритет над pending load/seek. Seek до кінця paused не autoplay. На кінці cue у repeat off — stopped, останній current entry збережено і position 0. Repeat one застосовувати до automatic EOF, manual Next і Previous переходять за чергою. Previous при position >3.0 s — на початок поточного; інакше попередній entry. Якщо немає попереднього — поточний на початок. Якщо manual Next і немає next у repeat off — stop. Shuffle history визначає previous. Після mutation queue актуалізувати shuffle plan за IDs.

### 5.4 Політика видалення

- Remove inactive entry: graph не змінюється.
- Remove active entry: поточний Track лишається як detached playback до end/next/stop. Зберегти successor ID або зафіксувати, що його немає; якщо successor видалений — переобчислити до доступного first following entry. Не зберігати dangling current ID у persistent state.
- Clear queue: stop, reset queue/cursor; файли на диску не видаляти.
- Reorder: cursor ID стабільний.
- Missing file: зберегти запис; explicit play викликає контрольовану помилку; EOF може спробувати наступний доступний запис із bounded attempts (≤ size queue), без нескінченного повтору.

### 5.5 Audio pipeline

```text
authorized URL -> AVAudioFile -> AVAudioPlayerNode
 -> AVAudioUnitEQ(10 bands/preamp)
 -> AVAudioMixerNode(gain/pan) -> mainMixerNode -> system output
                                  |
                                  +-> tap -> bounded SPSC PCM -> analyzer
```

- Start/stop/rebuild graph на одному serial owner.
- AVAudioFile читає локальний файл; не декодувати весь запис у RAM.
- scheduleSegment або chunked PCM. Position через frame anchor/render time; frame math і overflow checked.
- End completion має означати завершення відтворення, а не лише передачу буфера. Перевірити у PoC.
- Seek/clamp: duration known and finite, seek frame calculation по file sample rate; не використовувати wall clock як джерело істини.
- EQ candidate frequencies 60,170,310,600,1000,3000,6000,12000,14000,16000 Hz, підтвердити технічним тестом; gain -12…+12 dB, preamp -12…+12 dB; filter bandwidth initial 1 octave. Не обіцяти ідентичну АЧХ Winamp.
- Volume UI linear 0…1; pan -1…+1 (stereo поведінка перевіряється; mono output може обмежувати balance). Не обіцяти bit-perfect.
- FFT N=2048, Hann, 48 kHz дає 23.44 Hz/bin; вести normalization, log aggregation, floor -80 dB як initial value. 30 FPS target; drop old frames.
- Якщо output configuration changes: snapshot intent/position, rebuild, restore лише latest intent. Якщо не вдалося — failed.

### 5.6 UI design contract

Оригінальна тема: graphite/charcoal base, cool-blue accents і теплий amber для active playback, власні glyphs, readable native typography. Запропонована композиція відрізняється від Winamp: transport controls в окремому нижньому toolbar, великий текст current track над ним, spectrum у правій зоні компактної панелі, EQ та playlist мають інші пропорції й власний chrome. Ці рішення — default, можна уточнити після UX PoC.

- Main panel: current track, elapsed mode, slider seek, playback status, transport, volume/balance, EQ/playlist toggles, shuffle/repeat, analyzer toggle. Доступні всі команди через меню.
- Playlist panel: table (NSTableView рекомендовано), headers за потреби, multi-selection, keyboard, footer з count/duration, Add/Remove/Clear/Import/Export.
- EQ panel: 10 вертикальних sliders з Hz/dB, preamp, enable, presets; показати min/max та current gain.
- Settings: theme import/remove, scale, language, always-on-top opt-in.
- Мінімальні розміри визначити PoC з найбільшими uk/en labels; resize playlist, не відтворювати сторонні proprietary geometry. Не зменшувати accessibility targets заради декоративної точності.
- Keyboard: Space play/pause якщо не text entry; Cmd+O Open, Cmd+Q Quit; решта shortcut mapping документується в menu й перевіряється на колізії.
- Player close: запропоновано hide UI або стандартне window close без автоматичного quit; з menu Quit зупинити граф. Поведінку перевірити native lifecycle.
- AX IDs: player.playPause, player.stop, player.next, player.previous, player.seek, player.volume, player.balance, player.title, playlist.table, playlist.add, playlist.remove, playlist.clear, eq.enabled, eq.preamp, eq.band.0…9, themes.import, themes.remove. Не використовувати translated labels як основні селектори.

### 5.7 Архівний імпортер

Pipeline: selected URL → validate signature/directory → bounded entry read → canonical name validation → image/text validation → staged theme model → report → atomic commit.

**Hard limits (MVP defaults):**
- compressed archive 32 MiB;
- 256 entries;
- per-entry uncompressed 16 MiB;
- total uncompressed 64 MiB;
- each decoded image ≤4096×4096 pixels, total decoded images ≤16 million pixels;
- maximum TXT 64 KiB, line ≤4096 bytes;
- nesting: лише root або один спільний root folder.

Перевіряти actual bytes/CRC, bounds і multiplication overflow до allocation. Reject encrypted archive, absolute path, '..', Windows drive, NUL, symlink, duplicate normalized name, malformed headers. Не виконувати TXT, scripts, DLL, CUR/ANI. Не розпаковувати на довільні paths. Cache з приватним staging і atomic rename. Required/optional ресурсні категорії визначити під час T-010; profile mapping має застосовуватися до власної UI-схеми, не відтворювати protected default skin. Незнайомі ресурси warning/skipped, не executable.

### 5.8 Playlist parser

- M3U8 UTF-8; M3U BOM/UTF-8, explicit encoding fallback Windows-1251/1252 при помилці. LF/CRLF. EXTINF optional.
- PLS INI-like: NumberOfEntries, FileN, TitleN, LengthN; bounded indices, case-insensitive keys. Unknown duration -1 → nil.
- Limit import 10 000 entries, file 4 MiB, line 16 KiB. Якщо перевищено — відмова/explicit partial result за документованим правилом.
- Relative path from playlist dir; no automatic network access; unsupported UNC/Windows drive/URL → unavailable with diagnostic.
- Export M3U8 UTF-8 і PLS UTF-8; metadata strings не можуть створювати нові records через newline.
- Folder import: async cancellable, no symlink loops, allowed extension candidate list; actual decode validation під час play.
- Немає зміни source files.

### 5.9 Persistence contract

Application Support / RetroAmp:
- state-v1.json
- Themes/
- tmp/ (staging, очищується при launch після перевірки)

JSON versioned: schemaVersion, volume, balance, repeat, shuffle, queue entries with UUID/URL/bookmark, selectedEntryID, lastPosition, eq preset, themeID, window positions, scale, locale. Не зберігати credentials, artwork великого розміру чи PCM. Atomic write, debounce 300–500 ms для settings; queue mutation/quit flush. Restore paused/stopped only. Corrupt backup не видаляти мовчки; defaults + user-visible status.

Sandbox: user-selected read-only; persistent bookmarks, start/stop balanced; stale/deleted URL → explicit reauthorization. Не підтверджувати доступ лише за старим path. Якщо entitlement mode змінюється, зафіксувати ADR і перевірити релонч.

## 6. Нефункціональні вимоги

| ID | Вимога | Критерій / середовище |
|---|---|---|
| NFR-001 | Cold launch | p95 ≤1 с на M5 Pro, 30 Release runs; target, перегляд після PoC |
| NFR-002 | Seek latency | p95 ≤150 ms на локальному PCM/MP3, 100 операцій; метод і test fixture documented |
| NFR-003 | Memory | ≤150 MiB steady-state, 1000 entries без artwork cache; Instruments |
| NFR-004 | CPU | Idle ≤1%, playback ≤5% одного ядра без analyzer; вимірювати 60 s/10 min |
| NFR-005 | Analyzer | 30 FPS target, bounded buffer, no audio dropout |
| NFR-006 | Stability | 60 хв local playback/stress, 0 crashes і помітних audio interruptions |
| NFR-007 | Large playlist | 10 000 entries імпортуються без main-thread I/O freeze; cancellable |
| NFR-008 | Security | 0 записів поза staging/cache, malformed input не crash |
| NFR-009 | Concurrency | Swift 6 strict concurrency; no unjustified unchecked Sendable; RT checks |
| NFR-010 | Accessibility | Keyboard transport, VoiceOver readable controls, native focus |
| NFR-011 | Privacy | No network/telemetry, least privilege |
| NFR-012 | Maintainability | Domain line coverage ≥85%; core tests reproducible; no warnings target |
| NFR-013 | Compatibility | arm64 native, target macOS and current development Mac documented |
| NFR-014 | Licensing | Pinned dependencies, notices, asset provenance, no unapproved resources |

Performance thresholds — цілі, не результати тестування. Якщо конкретна метрика не досягнута, issue + виміряний результат + рішення про зміну scope. Не вигадувати метрики, не підміняти фактичні тести моками.

## 7. Репозиторій

```text
RetroAmp/
├── AGENTS.md
├── README.md
├── LICENSE
├── THIRD_PARTY_NOTICES.md
├── MileniAmp.xcodeproj/
├── App/
│   ├── AppDelegate.swift
│   ├── CompositionRoot.swift
│   ├── PlayerCommandRouter.swift
│   ├── Windows/
│   ├── Views/
│   ├── Coordinators/
│   ├── SystemIntegration/
│   ├── Resources/
│   │   ├── OriginalTheme/
│   │   ├── Assets.xcassets/
│   │   ├── uk.lproj/
│   │   └── en.lproj/
│   ├── Info.plist
│   └── RetroAmp.entitlements
├── Packages/RetroCore/
│   ├── Package.swift
│   ├── Sources/
│   │   ├── PlayerDomain/
│   │   ├── AudioKit/
│   │   ├── PlaylistKit/
│   │   ├── ThemeKit/
│   │   ├── StorageKit/
│   │   └── VisualizationKit/
│   └── Tests/
├── Tests/
│   ├── Integration/
│   ├── UITests/
│   │   ├── Screens/
│   │   ├── Flows/
│   │   └── Assertions/
│   ├── Fixtures/
│   │   ├── Playlists/
│   │   ├── OriginalThemes/
│   │   ├── InvalidArchives/
│   │   └── README.md
│   └── Performance/
├── Docs/
│   ├── SDD.md
│   ├── IMPLEMENTATION_STATUS.md
│   ├── COMPATIBILITY.md
│   ├── LICENSING.md
│   ├── ASSET_PROVENANCE.md
│   └── ADR/
├── Scripts/
│   ├── test.sh
│   └── build.sh
└── .github/workflows/ci.yml
```

Наявні source files створювати лише за відповідною задачею. Не генерувати порожні placeholder targets. Для запуску Xcode project має містити shared scheme MileniAmp.

## 8. Tasks: порядок реалізації

Кожна задача — незалежна зміна з вимогами, тестами та результатом, що перевіряється. Оцінки — оптимістичні години з AI, уточнюються після T-002; не SLA. Якщо команда рухається повільніше, не знижувати acceptance criteria.

| ID | Задача | Depends | Requirements | Години |
|---|---|---|---|---:|
| T-001 | Bootstrap Xcode App, SPM, shared scheme, docs, CI, license | — | NFR-009,013,014, C-01..12 | 1–2 |
| T-002 | AVFAudio PoC: decode, schedule, position і output change; local fixtures | T-001 | FR-001..011 | 1–2 |
| T-003 | Domain queue/state machine, fake backend, tests | T-001 | FR-002..007,012..018 | 2–3 |
| T-004 | Реальний backend + router: local playback, generation, errors | T-002,T-003 | FR-001..011 | 2–4 |
| T-005 | Оригінальний main window, controls, File menu/localization | T-004 | FR-008,024,025,029,030,049 | 2–4 |
| T-006 | Playlist panel + commands, reorder/remove/drag-drop | T-003,T-005 | FR-012..014,017,024,031 | 2–3 |
| T-007 | M3U/M3U8/PLS parsers/export and fixtures | T-003 | FR-015,016 | 1–2 |
| T-008 | EQ backend + UI + presets | T-004,T-005 | FR-019..023,024 | 2–4 |
| T-009 | Docking, scale, display changes, accessibility | T-005,T-006,T-008 | FR-026..031 | 2–4 |
| T-010 | WSZ safe reader, theme manifest/diagnostics, native defaults | T-001,T-005 | FR-032..035,038,NFR-008 | 2–4 |
| T-011 | Theme application, switch/cache/remove, invalid fixtures | T-010,T-009 | FR-034..038 | 2–4 |
| T-012 | FFT and waveform, bounded PCM, UI | T-004,T-005 | FR-039..043 | 2–4 |
| T-013 | JSON/bookmarks/state restore, NAS handling | T-003,T-009,T-011 | FR-018,044..046,048 | 2–4 |
| T-014 | System media keys/Now Playing PoC, permission/localization | T-004,T-005,T-013 | FR-047,049,050 | 1–2 |
| T-015 | Regression, performance, format matrix, license and release candidate | T-001..014 | All MUST + NFR | 4–8 |
| **Разом** | **MVP, AI-assisted optimistic estimate** | | | **28–54** |

Це 28–54 ефективних годин за уточненим обсягом (не гарантована тривалість; нова оцінка дещо ширша за попередні 25–48 год через explicit regression, persistence і security). Якщо вузький PoC не проходить, оцінити заново, а не приховувати роботи.

### 8.1 Вертикальні контрольні точки

- M0 (T-001..002): app launch + дозволений local audio PoC; документовано codec matrix і API pitfalls.
- M1 (T-003..005): usable player transport, fake/backend tests, власний main window.
- M2 (T-006..009): playlist/EQ/docking, незалежні native panels.
- M3 (T-010..012): тема, WSZ subset, analyzer, malformed fixture rejection.
- M4 (T-013..015): persistence/system integration, regression/compatibility/лицензії, build artifact 0.1.0.

### 8.2 Definition of Done для кожної задачі

1. Read linked requirements and acceptance criteria.
2. Add/update tests; для UI/dsp — відповідний test plan.
3. Implement smallest coherent change, no unrelated refactoring.
4. Build and run impacted tests; якщо середовище не macOS, позначити BLOCKED і записати точну команду для Mac.
5. Verify edge cases, error handling, privacy/license requirements.
6. Update IMPLEMENTATION_STATUS.md з task status, tests run, actual result, blockers.
7. Commit logical change (якщо repository доступний та authorized). Не позначати DONE, якщо тест або build не запускалися.

Статуси: TODO, IN_PROGRESS, VERIFY_REQUIRED, BLOCKED, DONE. Відсутнє macOS середовище не блокує написання domain code/tests, але блокує заяву про успішний macOS build.

## 9. Test specification

### 9.1 Шари

- Unit: Swift Testing або XCTest; pure domain, shuffle, parsers, archive limits, layout geometry, persistence schema.
- Integration: XCTest на реальному AVAudioEngine (including manual rendering where appropriate), archive I/O, bookmarks, output changes.
- XCUITest: Screens (accessibility identifiers), Flows (domain actions), Assertions (expected states), Builders (valid/invalid fixtures). Не прив'язувати selectors до координат чи перекладених підписів.
- Performance: Instruments, os_signpost, Release, Mac model/OS and fixture fingerprint.
- Manual: real media keys, VoiceOver, mixed DPI, sleep, NAS, external output; дати точні дії і observed result.

### 9.2 Traceability matrix

| Test ID | Назва | Requirements |
|---|---|---|
| UT-001 | state transitions matrix | FR-002..007 |
| UT-002 | stale generation ignored on stop/seek/open | FR-002..005,009 |
| UT-003 | queue IDs duplicates/reorder/delete | FR-012..014 |
| UT-004 | repeat/shuffle cycle deterministic | FR-005,007 |
| UT-005 | invalid finite gain/seek clamp | FR-004,006,019..022 |
| UT-006 | M3U BOM/encoding/relative/missing | FR-015,016 |
| UT-007 | PLS indices and malformed injection | FR-015,016 |
| UT-008 | archive entry/path/pixel bounds | FR-033..035,NFR-008 |
| UT-009 | native/legacy theme manifest and fallback | FR-032..038 |
| UT-010 | docking graph, cycles and visible frame | FR-026..028 |
| UT-011 | persistence schema/reset/atomic update | FR-018,044,046 |
| IT-001 | real local MP3/WAV/AAC/ALAC/FLAC decode | FR-001..011 |
| IT-002 | seek while playing/paused; EOF behavior | FR-002..005 |
| IT-003 | device change and stop race | FR-010 |
| IT-004 | EQ bypass, response and clipping UI signal | FR-019..023 |
| IT-005 | safe archive import/invalid rejection | FR-032..038 |
| IT-006 | analyzer drop frames under load | FR-039..043 |
| IT-007 | bookmarks stale/denied and restore | FR-044..048 |
| UI-001 | open, play/pause, stop, seek | FR-001..009 |
| UI-002 | playlist actions/reorder | FR-012..018 |
| UI-003 | EQ and presets, toggle windows | FR-019..024,031 |
| UI-004 | theme switch, scale, accessibility | FR-025,027,030,032..037 |
| UI-005 | restart preserves state | FR-018,044..046 |
| MAN-001 | multi-monitor/sleep/output/NAS | FR-010,028,048 |
| MAN-002 | VoiceOver and keyboard-only | FR-029,030,NFR-010 |
| MAN-003 | Now Playing/media keys | FR-047 |
| PERF-001 | launch/seek/CPU/memory | NFR-001..004 |
| PERF-002 | 60 min stress and 10k playlist | NFR-005..007 |
| SEC-001 | no external I/O, malicious archive | FR-050,NFR-008,011 |
| REL-001 | dependency/asset provenance review | NFR-014 |

У test documentation зберігати given/when/then, setup, expected, actual, status, OS/build. Protected music не додавати до репозиторію: використати silence, власні тестові дані та дозволені користувацькі файли; не завантажувати захищені записи.

### 9.3 Release quality gate

- [ ] Усі MUST вимоги мають PASS або формально погоджену зміною специфікації заміну.
- [ ] T-001..015 завершені або SHOULD blocker задокументований.
- [ ] arm64 build і запуск на реальному macOS, підтверджена toolchain matrix.
- [ ] Unit/integration/UI checks із результатами; 85% domain coverage target виміряно.
- [ ] Base audio format matrix задокументована; відсутні claims unsupported formats.
- [ ] No crashes, UI freeze, stale callback autoplay; malicious ZIP no outside writes.
- [ ] Localization/accessibility, persistence/permission tests.
- [ ] No unapproved assets; LICENSE, THIRD_PARTY_NOTICES, dependency versions, asset provenance.
- [ ] Release notes, known limitations, README installation. Signed/notarized distribution лише після відповідного акаунта/дозволу; локальний development build не вважати notarized.

## 10. CI і команди перевірки

Після створення actual project:

```bash
swift test --package-path Packages/RetroCore
xcodebuild -list -project MileniAmp.xcodeproj
xcodebuild build -project MileniAmp.xcodeproj -scheme MileniAmp -destination 'platform=macOS'
xcodebuild test -project MileniAmp.xcodeproj -scheme MileniAmp -destination 'platform=macOS' -enableCodeCoverage YES
xcodebuild archive -project MileniAmp.xcodeproj -scheme MileniAmp -configuration Release -archivePath build/MileniAmp.xcarchive
```

Команди є цілями workflow, не виконаними тестами. T-001 уточнює доступні schemes та destinations. CI запускає macOS runner, pinned Xcode, unit/build/UI за можливості; no secrets on PR, separate signed release. Не створювати signing credentials самостійно.

## 11. License policy

- MIT власного коду — робочий default; підтвердження автора потрібне до publish.
- ZIPFoundation — MIT, exact tag/pinned revision і copyright notice.
- Apple SDK — стандартні SDK/OS terms; не копіювати системні frameworks у distribution.
- Webamp (MIT) та Audacious core (BSD-2-Clause) — лише дозволений code reuse з notices, якщо справді потрібен; чітко відмітити джерело й перевірити файл.
- Qmmp / Winamp source не переносити у baseline.
- SFBAudioEngine та projectM не додавати до MVP; окремий dependency/asset review до включення.
- WSZ third-party artwork, glyphs, presets, fonts: незалежні права. Не включати у дистрибутив без права redistribution.
- No original Winamp logos/trademarks or exact proprietary visual identity. Робоча назва перевіряється перед release.
- THIRD_PARTY_NOTICES: назва, version, commit, license SPDX, upstream URL, notices, modified code. ASSET_PROVENANCE: resource path, author, source, license, permission scope.
- Не публікувати без перевірки source code/asset provenance.

Джерела попереднього ліцензійного аудиту: 
- https://github.com/captbaritone/webamp/blob/master/LICENSE.txt
- https://github.com/audacious-media-player/audacious
- https://github.com/weichsel/ZIPFoundation/blob/development/LICENSE
- https://github.com/sbooth/SFBAudioEngine/blob/main/Package.swift
- https://github.com/projectM-visualizer/projectm
- https://developer.apple.com/support/terms/

## 12. Change control / ADR

Зміна MUST scope, мінімальної macOS, deployment target, audio backend, сторонньої залежності, license або exact UI permission потребує короткого ADR: decision, alternatives, rationale, impact, new acceptance tests. Нову вимогу не приховувати у bugfix. У STATUS зберігати відкриті питання та рішення.

Початкові ADR:
- ADR-001 native Swift/AppKit.
- ADR-002 AVFAudio backend і PoC exit criteria.
- ADR-003 independent visual design + WSZ import subset.
- ADR-004 local JSON and bookmarks.
- ADR-005 visualization PCM boundary.
- ADR-006 dependency and license review.

## 13. Інструкція для coding agent (AGENTS.md seed)

Скопіюй цей розділ у AGENTS.md, після створення репозиторію поклади повний цей документ у Docs/SDD.md.

```text
# MileniAmp project instructions

Work in the order defined by Docs/SDD.md (Spec-Driven Development).
Before a change, read the relevant requirements, task and acceptance criteria.
Use Swift 6, AppKit, AVFAudio and Accelerate; prefer small, native solutions.
Do not add unapproved dependencies or protected third-party artwork.
Use an original UI design. Import only allowed user-provided themes.
Do not use a web frontend, Electron, Qt, private APIs, downloads of music,
or Winamp proprietary resources. No network access/telemetry in MVP.
Do not implement deferred features until the MVP is verified.

For each task:
1. Identify the requirement IDs and expected verification.
2. Write or update deterministic tests where appropriate.
3. Implement the smallest coherent change.
4. Run the available build and test commands.
5. Record actual results and blockers in Docs/IMPLEMENTATION_STATUS.md.
6. Mark DONE only after successful verification; otherwise VERIFY_REQUIRED or BLOCKED.
7. Continue to the next unblocked task without repeated confirmation.
Stop only for a real dependency, permission, destructive action or unavailable
test environment. Never claim that unrun tests passed.
Keep implementation aligned to the current specification; document proposed
scope/dependency changes as ADRs instead of silently changing requirements.
```

Початковий prompt агенту:

> Прочитай AGENTS.md та Docs/SDD.md. Реалізуй RetroAmp MVP за порядком T-001…T-015. Спочатку створи нативний Xcode AppKit-проєкт і пройди audio PoC; потім domain, backend та вертикальні інкременти. Працюй автономно над незаблокованими задачами, оновлюй статус та результати тестів після кожної задачі. Не реалізовуй функції поза MVP, не додавай непогоджені бібліотеки і не копіюй сторонню protected UI-графіку. При відсутньому macOS середовищі не вигадуй результат компіляції — задокументуй команди та фактичний blocker.

## 14. Після MVP

Beta: повніша підтримка дозволених legacy resource formats, EQF, gapless same-format, ReplayGain, розширена codec matrix. Окремий PoC SFBAudioEngine з повним аудитом залежностей. Radio і SQLite library тільки після потреби.

1.0: стабільний native player, підписаний/нотаризований дистрибутив, розширена compatibility matrix, optional Metal visualizer. projectM/MilkDrop лише після technical/license gates. Не обіцяти повної preset compatibility або exact original appearance без перевірки та прав.

**Готовність 0.1.0 визначає acceptance matrix, а не кількість написаних рядків коду.**

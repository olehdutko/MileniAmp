# RetroAmp: нативний ретро-медіаплеєр для macOS
## Технічне дослідження, архітектура та план реалізації

**Дата:** 24 грудня 2026 року  
**Робоча назва:** RetroAmp (ще не перевірена як торгова марка).  
**Ціль:** Apple Silicon, macOS, Swift 6 та AppKit.  
**Статус:** технічне проєктування, не готовий застосунок.

## 1. Головний висновок

Рекомендована основа — **Swift 6 + AppKit + AVAudioEngine**, з окремими модулями для черги, декодерів, тем, еквалайзера, візуалізацій і системної інтеграції. Плеєр має функціонально наслідувати клас ретро-плеєрів Winamp 2.x: незалежні компактні панелі, плейлист, десятисмуговий EQ, перетягування та групування вікон, спектр, імпорт legacy-форматів. Стандартний інтерфейс повинен мати власні графічні ресурси, компонування, кольори та ідентичність. Точне копіювання захищеного оформлення Winamp або комплектація його оригінальними ресурсами можливі лише за підтвердженого дозволу. Імпорт WSZ — для тем, які користувач має право використовувати, без автоматичного завантаження сторонніх скінів.

- **AppKit:** NSWindow, NSView, native menus, drag/drop, accessibility.
- **AVFAudio:** AVAudioEngine, AVAudioPlayerNode, AVAudioUnitEQ, AVAudioFile [1–4].
- **Accelerate/vDSP:** FFT і аналіз звуку [5].
- **ZIPFoundation:** кандидат для bounded ZIP reader [12].
- **SFBAudioEngine:** альтернативний бекенд для додаткових кодеків та gapless [11].
- **MetalKit:** власні візуалізації; projectM — опційний експеримент MilkDrop [13–16].
- **SPM + Xcode:** модулі, тести, App bundle.
- **JSON / SQLite:** налаштування і черга в MVP, медіабібліотека пізніше.

Запропонований minimum deployment target — macOS 14. Apple Silicon first; Intel за потреби. На MacBook M5 Pro із 48 ГБ пам’яті можна виконати всі PoC; продуктивність потрібно вимірювати також на слабших Mac.

### Методика

Перевірено офіційні сторінки проєктів, репозиторії та документацію Apple. Джерела наведено в розділі 17. Не проводилось компіляції на macOS, запуску конкурентних плеєрів, тестування форматів на фізичному пристрої чи повного файлового аудиту залежностей. Усі оцінки продуктивності та часу — проєктні, а приклади коду — нес­компільовані ескізи. Точні версії залежностей слід зафіксувати після PoC. Ліцензійні висновки потребують перевірки на конкретному коміті, не є юридичною консультацією.

## 2. Аналіз існуючих реалізацій

### 2.1 Webamp

Браузерна незалежна реалізація Winamp 2 на HTML/JS/WebAudio; репозиторій MIT. Монорепозиторій містить основний модуль, документацію, базу скінів, окремий пакет winamp-eqf та експеримент Modern skins [6,7].

**Використання:** вивчити семантику архівів, обробку відсутніх ресурсів, поведінку плейлиста, стан транспортних команд, підхід до EQF. Webamp є зручним референсом для перевірки форматної сумісності на власних/дозволених fixtures.

**Не переносити:** React/DOM/CSS/WebAudio як обов’язковий runtime. WKWebView не дасть того самого рівня native window management, додає JS↔Swift bridge і дублювання стану. MIT на код не означає MIT на графіку чи чужі скіни.

### 2.2 Audacious

Модульний плеєр на C/C++ із підтримкою macOS, GTK/Qt, Winamp 2 skins, gapless, ReplayGain, аудіоефектів. Core і plugins — окремі репозиторії. README декларує BSD-2-Clause для Audacious; окремі плагіни мають інші ліцензії [8,9].

**Вивчити:**
- ізоляцію decoder/output/DSP від UI;
- життєвий цикл аудіоплагінів, перехід між треками;
- playlist import/export і керування чергою;
- пошук ресурсів тем, роботу з нестандартними архівами;
- ReplayGain та gapless.

Embedding core через C++ bridge можливий, але додає систему збирання Meson, FFI, сторонні залежності та ліцензійний аудит. Для MVP не рекомендовано.

### 2.3 Qmmp

C++/Qt плеєр із класичними Winamp/XMMS skins, EQ, M3U/PLS/XSPF, CUE, ReplayGain, потоковим аудіо та projectM. Офіційний сайт на дату перевірки називає 2.4.3 стабільною версією [10]. Fedora позначає свій пакунок як GPL-2.0-or-later AND CC-BY-SA-4.0; це не замінює аудит файлів upstream.

Корисний як референс для поведінки legacy-форматів, плейлистів, DSP і тем. Форк не рекомендований для нативного Swift-проєкту: Qt runtime, C++, copyleft-компоненти та окремі умови Qt [18].

### 2.4 Вибір технологій

Експертна оцінка 1–5, не результати вимірювань.

| Критерій | Вага | Swift + AVFAudio | Swift + SFB | Webamp/WKWebView | Audacious bridge | Qmmp fork |
|---|---:|---:|---:|---:|---:|---:|
| Нативність macOS | 25% | 5 | 5 | 2 | 3 | 2 |
| Контроль аудіо | 20% | 4 | 5 | 2 | 4 | 4 |
| Керованість ліцензій | 20% | 5 | 3 | 4 | 3 | 2 |
| Швидкість старту | 15% | 4 | 3 | 5 | 2 | 3 |
| Legacy formats | 10% | 3 | 3 | 5 | 5 | 5 |
| Підтримуваність Swift | 10% | 5 | 4 | 2 | 2 | 1 |
| **Зважений бал** | **100%** | **4.45** | **4.00** | **3.15** | **3.15** | **2.75** |

Висновок: окремий native frontend і власний domain layer. Інші реалізації — технічні референси або адаптери, а не необхідні залежності.

## 3. Функціональний обсяг

| Функція | MVP 0.1 | Beta 0.2 | 1.0 |
|---|---|---|---|
| Local playback, transport, seek, volume/balance | Так | Так | Так |
| Власна ретро-тема і незалежні вікна | Так | Так | Так |
| Snapping, масштаб, збереження позицій | Так | Так | Так |
| Playlist, reorder, M3U/M3U8, PLS | Так | Так | Так |
| Shuffle, repeat, state restore | Так | Так | Так |
| 10-band EQ, preamp, presets | Так | Так | Так |
| FFT / waveform | Так | Так | Так |
| WSZ importer | PoC | Так | Так |
| Now Playing / media keys | PoC | Так | Так |
| Gapless / ReplayGain | Ні | Same-format | Розширення |
| FLAC/Opus/інші кодеки | Перевірка | Так за тестами | Так за матрицею |
| NAS та локальні мережеві каталоги | Частково | Так | Так |
| Radio / ICY / HLS | Ні | PoC | За результатами |
| Media library / CUE / search | Ні | Частково | Так |
| MilkDrop-compatible module | Ні | PoC | Optional |

Поза обсягом: Win32 DLL ABI, Modern skins WAL, DRM, платні streaming services, відео, CD, біт-ідентичність DSP оригінального Winamp без окремих вимірювань.

UX: власні компактні transport, EQ, playlist і optional visualizer; native menu bar, keyboard shortcuts, Finder open, drag/drop, контекстні меню, доступний режим зі збільшеними елементами. Закриття панелі не зупиняє відтворення. Масштаб користувача не залежить від Retina scale. Жодних прихованих мережевих звернень.

## 4. Архітектура

Модульний моноліт. Односторонній потік: UI → command → domain/session → backend → immutable snapshot → UI. Не створювати мікросервіси, глобальний event bus чи DI framework без потреби.

```mermaid
flowchart TD
  U[AppKit UI] --> C[App coordinator and command router]
  C --> S[PlayerSession actor]
  S --> Q[Playlist domain]
  S --> A[AudioBackend protocol]
  S --> M[Metadata service]
  S --> R[Storage ports]
  R --> DB[JSON SQLite bookmarks]
  A --> E[AVFAudio backend]
  A -. optional .-> F[SFB backend]
  E --> T[PCM tap and bounded buffer]
  T --> D[vDSP analyzer]
  D --> V[Visualization renderer]
  C --> H[Theme coordinator]
  H --> I[Safe theme importer]
  C --> W[Window groups]
  C --> N[macOS integration]
```

| Модуль | Відповідальність | Не залежить від |
|---|---|---|
| PlayerDomain | TrackID, queue, repeat/shuffle, state | AppKit, I/O |
| AudioKit | Backend ports, commands/events, DSP models | UI |
| AudioAVFoundation | Аудіограф, scheduling, recovery | UI, persistence |
| PlaylistKit | M3U/PLS, queue import/export | AppKit |
| ThemeKit | Валідація архіву, нейтральна схема | NSWindow/audio |
| RenderKit | Власна тема, дозволені theme adapters, hit-testing | Decoder |
| WindowKit | Панелі, docking, Retina, multi-monitor | Audio |
| MetadataKit | Tags, artwork, duration, cache | UI |
| StorageKit | JSON/SQLite/bookmarks | UI |
| VisualizationKit | PCM analyzer, render adapters | Queue mutations |
| SystemIntegration | Finder, Now Playing, notifications | Пряме керування AVAudioNode |
| App | Composition root, routing, controllers | Backend internals |

SOLID/KISS: Strategy для backend та shuffle, Factory для їх створення, Adapter для імпортерів, Builder лише за складності graph configuration. Тести підміняють зовнішні порти fake-реалізаціями.

### 4.1 Контракти

```swift
import Foundation

struct TrackID: Hashable, Codable, Sendable {
    let rawValue: UUID
}

struct Track: Codable, Sendable {
    let id: TrackID
    let source: URL
    var title: String?
    var duration: TimeInterval?
}

enum PlaybackPhase: String, Codable, Sendable {
    case idle, loading, ready, playing, paused, seeking
    case buffering, stopped, failed
}

struct PlaybackSnapshot: Sendable {
    let generation: UInt64
    let phase: PlaybackPhase
    let trackID: TrackID?
    let position: TimeInterval
    let duration: TimeInterval?
    let volume: Float
    let balance: Float
}

enum BackendEvent: Sendable {
    case ended(generation: UInt64)
    case buffering(generation: UInt64, active: Bool)
    case failed(generation: UInt64, message: String)
}

protocol AudioBackend: Sendable {
    func load(_ track: Track, generation: UInt64) async throws
    func play() async throws
    func pause() async
    func stop() async
    func seek(to seconds: TimeInterval, generation: UInt64) async throws
    func setVolume(_ value: Float) async
    func setBalance(_ value: Float) async
    func events() async -> AsyncStream<BackendEvent>
}
```

PlayerSession зберігає intent (play/pause/stop), phase, track, position, generation. Збільшувати generation при open, stop, seek; ігнорувати stale completions. AVAudioNode не передавати довільно між акторами: один serial owner графа, MainActor для AppKit. Swift Sendable не є гарантією real-time safety.

### 4.2 Машина станів

| Стан | Подія | Результат |
|---|---|---|
| idle/stopped | open | loading |
| loading | decoder ready | ready/playing згідно intent |
| loading | error | failed, черга збережена |
| ready/paused | play | playing |
| playing | pause | paused |
| playing/paused | seek | seeking, запам’ятати intent |
| seeking | complete | playing/paused, лише актуальна generation |
| playing | underflow | buffering |
| buffering | recovered | playing, якщо intent не змінився |
| playing | end | loading наступного або stopped |
| будь-який | stop | stopped; schedule invalidated |
| будь-який | fatal error | failed, контрольований recovery |

Не використовувати wall clock як єдине джерело playback position. Після будь-якої асинхронної операції перевіряти generation і intent. Обробляти помилку як domain event з редагованим/локалізованим описом.

## 5. Аудіорушій

### 5.1 Варіанти

| Технологія | Переваги | Обмеження | Вибір |
|---|---|---|---|
| AVAudioPlayer | Простий local playback | Менший контроль DSP | Ні |
| AVPlayer | URL, HLS, buffering | Окремий audio path для DSP | Radio PoC |
| AVAudioEngine + PlayerNode | Граф, PCM, EQ, scheduling | Gapless і recovery потрібно реалізувати | MVP |
| Core Audio HAL | Максимальний контроль output | Складність realtime та форматів | За необхідності |
| SFBAudioEngine | Багато кодеків, gapless sample, metadata | Залежності та їх ліцензії | Backend B |
| FFmpeg | Широке покриття | CVE, збирання, LGPL/GPL конфігурації | Не MVP |

Apple документує планування буферів/сегментів у AVAudioPlayerNode, AVAudioFile з PCM та framePosition, real-time/manual rendering у AVAudioEngine [1–4]. Це не гарантує кожен codec/container чи безрозривний playback.

### 5.2 Граф та потоки

```text
authorized file URL
 -> AVAudioFile / decoder
 -> AVAudioPlayerNode
 -> AVAudioUnitEQ (10 bands + preamp)
 -> AVAudioMixerNode (gain and pan; optional ReplayGain)
 -> mainMixerNode -> Core Audio output
      |
      +-> tap -> bounded PCM ring -> vDSP -> UI/visualizer
```

- Не вантажити весь звук у RAM. 48 kHz × 2 × Float32 = 384 000 байтів/с (~22 MiB/хв).
- Звичайний файл: scheduleSegment від start frame; для gapless — послідовна підготовка PCM блоків.
- Позиція: anchorFrame + renderedFrames, у відповідному sample rate. Seek clamp до доступної duration, reset anchor.
- Callback про споживання/передачу буфера не завжди дорівнює фактичному завершенню звуку; обрати відповідну completion semantics та generation.
- Стандартний output пристрій змінено: серіалізувати перебудову графа, зберегти intent/time, не відновлювати після stop.
- RT callback не виконує I/O, logging, await, блокувальний lock, UI calls або heap allocation на кожному кадрі. Попередньо виділена bounded SPSC-черга; якщо renderer відстає — пропуск кадрів візуалізації, не затримка звуку.
- Перевірити lifetime буфера і атомарність, не зберігати raw pointer до тимчасового AVAudioPCMBuffer.

### 5.3 Форматна матриця

| Формат | Baseline / альтернатива | Обов’язкові тести |
|---|---|---|
| MP3 CBR/VBR | Core Audio | Seek, duration, gapless metadata |
| AAC/M4A | Core Audio | Container, HE-AAC, DRM rejection |
| ALAC | Core Audio | 16/24 bit, sample rates |
| WAV/AIFF | Core Audio | PCM int/float, channels |
| FLAC | Core Audio candidate | 24 bit, metadata |
| Ogg Opus | Core Audio candidate | Контейнер, seek, delay |
| Ogg Vorbis | SFB | Decode, seek, padding |
| APE/WavPack/Musepack | SFB | Licenses, tags |
| MOD/XM/S3M/IT | Майбутній plugin | Optional decoder |
| DRM | Ні | Чітке повідомлення |

SFBAudioEngine підтримує розширений набір форматів; документація містить Swift/AppKit SimplePlayer з gapless та опис LGPL-залежностей [11]. Підтримку встановлювати за тестами на target OS, а не за розширенням файлу.

### 5.4 Еквалайзер

Використовувати AVAudioUnitEQ(numberOfBands: 10). Режим classic-compatible може експериментально використовувати 60/170/310/600/1000/3000/6000/12000/14000/16000 Hz; перевірити за дозволеними джерелами та тестами, не обіцяти ідентичну передатну функцію Winamp.

- Фільтри parametric, band frequency у Hz, bandwidth в octave, gain у dB.
- Орієнтовний діапазон ±12 dB, finite check та clamp; смуги біля/вище Nyquist вимкнути чи коригувати залежно від sample rate.
- Preamp (globalGain) і ReplayGain — відокремлені налаштування; positive gain може спричинити clipping. Peak indicator; limiter optional.
- Bypass не змінює збережений preset.
- Власний JSON preset v1; імпорт EQF після перевірки формату (Webamp має відповідний пакет).
- Тестувати offline-rendering або аналітичну АЧХ на дозволених тестових даних; gain, bandwidth, bypass, sample-rate edge conditions.

### 5.5 Gapless і ReplayGain

Gapless — не просто швидкий next. Потрібні encoder delay/padding, pre-decode наступного треку, точне frame scheduling і спільний output format. Для різних sample rates вирішити між conversion до canonical PCM (AVAudioConverter) та перебудовою графа з можливим розривом. Спочатку підтримати перевірені same-format пари; crossfade окремо. ReplayGain track/album + peak; відсутні metadata — unity gain. Bit-perfect не заявляти: EQ, mixer і resampling змінюють signal path.

### 5.6 Потоки

HTTP(S) radio: buffering, cancellation, retry backoff, timeout, ICY metadata, unknown duration, відсутній seek. HLS з AVPlayer — PoC, але не гарантує той самий EQ/FFT path. Для єдиного DSP обрати PCM decoding pipeline після перевірки. Мережевий трафік лише за явним вибором користувача.

## 6. WSZ та система тем

WSZ — ZIP-архів із ресурсами legacy skin, часто BMP і текстовими конфігураціями [6,7,19]. Це інший формат, ніж WAL/Modern themes. Рішення — незалежний нейтральний importer і власна native theme; точні чужі графічні ресурси не входять у продукт. Дозволені локальні теми перевіряються перед використанням.

| Приклад ресурсу | Семантика |
|---|---|
| MAIN.BMP | Растрова графіка |
| CBUTTONS.BMP, SHUFREP.BMP | Станові графічні ресурси |
| VOLUME.BMP, BALANCE.BMP, POSBAR.BMP | Регулятори |
| TITLEBAR.BMP | Заголовки |
| TEXT.BMP, NUMBERS.BMP | Растрові гліфи |
| EQMAIN.BMP, EQ_EX.BMP | Еквалайзер |
| PLEDIT.BMP, PLEDIT.TXT | Плейлист |
| VISCOLOR.TXT | Палітра аналізатора |
| REGION.TXT | Геометричні області |
| CUR, ANI | Курсори, необов’язкові |
| README/TXT | Довідкові відомості |

Це категорії ресурсів, а не готовий layout для копіювання стандартного скіну. Архіви можуть містити різні набори файлів. Перевірити на дозволених fixtures, окремо вести compatibility manifest.

```text
OpenPanel / explicit local file
 -> permission / bookmark
 -> ZIP signature, central directory
 -> bounded reader / canonical names
 -> BMP and text validation
 -> manifest + diagnostics
 -> atomic theme switch (or native fallback)
```

### 6.1 Безпека

Початкові ліміти (пропозиція): архів ≤32 MiB, ≤256 entries, сукупний inflated size ≤64 MiB, entry ≤16 MiB, bitmap ≤4096×4096 і загальний pixel budget. Перевіряти перед allocation та під час streaming extraction. Не довіряти розмірам central directory.

- Відхиляти absolute paths, parent traversal, Windows drives, NUL, symlink, duplicates after normalization.
- Canonical ASCII resource keys, case-insensitive; припустити один спільний корінь, не шукати довільні вкладені paths.
- Verify CRC, bytes count, archive size; заборонити encrypted/multi-volume archive на MVP.
- BMP: ImageIO/NSBitmapImageRep PoC для indexed 4/8 bit, 24/32 bit, stride, top-down/bottom-up, alpha, compression. Якщо непідтриманий формат — error/fallback; bounded власний decoder лише за необхідності.
- Текст: обмеження рядків, кількості ключів, значень кольорів і геометрії; не виконувати scripts, shell, HTML, DLL.
- Кеш локальний в Application Support; видалення теми чистить кеш.
- Import failure не змінює поточну тему.
- Fixtures створювати власноруч або отримувати з чітким дозволом; без чужих скінів у репозиторії.

### 6.2 Модель

ThemeID, ThemeMetadata(name, author, licenseNote), ThemeFormat(nativeManifest/legacyWSZ), ThemeDiagnostic(severity, resource, message), ThemeResourceStore. Власний manifest містить semantic tokens, palette, density, типографіку, контрольні стани та правила адаптації. Рендереру передається валідований immutable model, а не архів. Не підтримані можливості показувати в diagnostics. Імпорт і валідація працюють поза MainActor; фінальний switch — на MainActor.

## 7. Нативний UI та вікна AppKit

- AppDelegate / CompositionRoot; MainWindowController, EqualizerWindowController, PlaylistWindowController, VisualizationWindowController.
- WindowGroupCoordinator управляє позиціями й docking; ThemeCoordinator — темами; PlayerCommandRouter — transport.
- NSView або CALayer для власної растрової теми, NSMenu для команд; accessibility labels, roles, focus, keyboard navigation.
- SwiftUI може використовуватися в Settings або media library, але AppKit доцільніший для незалежних panel windows.
- Borderless windows, якщо потрібні: перевірити canBecomeKey/canBecomeMain, системні команди Window menu та Spaces. Always-on-top — opt-in.
- Перехід між display scales: logical points → backing pixels; backingScaleFactor може залежати від display mode [17]. Scale user 1×/2×/3× незалежний. Nearest-neighbor для власної pixel art; hit-testing через обернене перетворення, доступний системний текст.
- Власне оформлення повинно бути візуально відмінним; не копіювати точні іконки, атласи чи proprietary chrome.

### Docking

Graph connections: WindowID, edge, offset. При drag обчислити близькість суміжних країв у points, snap threshold 8 pt / release 12 pt як стартова UX-гіпотеза. Групове переміщення BFS із visited set. Урахувати NSScreen.visibleFrame, від’ємні координати, Dock/menu bar, різні Retina scales. Disconnect monitor — повернути вікна у visible area; зберігати relative constraints. Option/Shift detach — продуктове рішення після UX-тесту.

## 8. Playlist, metadata і persistence

QueueEntry має власний UUID (один TrackID може зустрічатися кілька разів). Cursor — entry ID, не mutable index. Shuffle Fisher–Yates з окремою history та deterministic RNG для тестів. Repeat off/one/all. Видалення current entry: пропозиція — продовжити поточний звук до next/end, зберегти deterministic cursor. Previous після кількох секунд може повернути на початок треку.

M3U8 UTF-8; M3U BOM/UTF-8 + explicit fallback Windows-1251/1252; PLS NumberOfEntries/FileN/TitleN/LengthN. Relative paths відносно playlist directory; Windows drive/UNC не перетворювати автоматично, report/manual remap. Unknown duration = nil. Імпорт каталогів cancellable, без symlink loops, обмежена concurrency. Не відкривати довільні схеми/URL без explicit action.

Metadata service: AVFoundation/AudioToolbox baseline, SFB кандидат; ID3, Vorbis comments, MP4 atoms, APEv2. Artwork thumbnail with bounds, cache keyed by file fingerprint/modifiedAt. Unicode normalization, українська та англійська локалізації.

MVP JSON versioned schema: preferences, queue, window placement, playback snapshot, EQ settings, theme ID. Atomic temp+replace, failure recovery. Відтворення після relaunch не починати самовільно. Для library Beta/1.0 — SQLite:

| Таблиця | Основні поля |
|---|---|
| Tracks | id, URL, bookmarkID, artist, title, album, duration, codec, modifiedAt |
| Playlists | id, name, updatedAt |
| PlaylistEntries | id, playlistID, trackID, sortKey |
| PlayHistory | id, trackID, startedAt, completed |
| Bookmarks | id, bytes, lastResolvedAt |
| Themes | id, localLocation, name, licenseNote |

Міграції transaction + backup, індекси за artist/album/title. FTS5 — за потреби. Для Synology SMB використовувати змонтовані системні URL і файлові дозволи; offline mount не повинен видаляти library entries. Credentials не зберігати в плейлисті; Keychain для майбутніх мережевих credentials.

## 9. Візуалізації: FFT, MilkDrop, projectM

### 9.1 Spectrum / waveform

Accelerate vDSP.FFT [5]. N=2048 при 48000 Hz: bin width 23.44 Hz, вікно 42.67 ms. N=4096: 11.72 Hz і 85.33 ms. Почати з 2048, виміряти latency та відгук. Pipeline: PCM snapshot → mono/stereo mix → Hann window → real FFT → magnitude normalization → log bands → dB floor → attack/release smoothing → render. Урахувати window gain і one-sided spectrum. Preallocate FFT arrays; analyzer 30–60 FPS, pause decay, seek flush; hidden visualizer не споживає ресурсів без потреби. Waveform decimation/min-max без накопичення всього запису.

### 9.2 MilkDrop

Ryan Geiss надає вихідний код MilkDrop 1.x і 2.25c [13]. Windows/DirectX plugin не є готовою бібліотекою для macOS.

| Варіант | Backend | Ліцензія / ризик | Рішення |
|---|---|---|---|
| Власний MetalKit | Metal | Власні ефекти | Primary |
| projectM | OpenGL/GLES, перевірити tag | LGPL 2.1; package metadata відрізняються | Optional PoC |
| Butterchurn | WebGL 2, JS | MIT engine, presets окремо | WKWebView experiment |
| Прямий порт MilkDrop | Windows/DirectX origin | Потрібен file-level audit | Не MVP |

projectM upstream — reusable library, а запит на Metal/Vulkan описано в issue 683 [14]. Не вважати Metal backend готовим без перевірки конкретної версії. Apple deprecated OpenGL у macOS 10.14 [15]. Butterchurn описує WebGL 2 та MIT [16].

**PoC projectM:**
1. Pin tag, аудит LICENSE та presets.
2. Збірка arm64 dylib і C API wrapper (module map або Objective-C++).
3. OpenGL context creation, resize, fullscreen, teardown на відповідному thread.
4. Подати PCM із наявного tap, не запитувати доступ до мікрофона.
5. Перевірити дозволені presets, unsupported shader/equations, frame drops, memory.
6. Вимкнути візуалізацію при помилці без зупинки playback.
7. Дистрибуція — після compliance review.

Власний Metal renderer: MTKView, pipeline states, double-buffer state, frame pacing. Повна сумісність із MilkDrop потребує expression evaluator, preset parser, feedback textures, blending, shader translation та окремого тестування. Не включати чужі пресети без ліцензій.

## 10. Інтеграція macOS і безпека

MPRemoteCommandCenter / MPNowPlayingInfoCenter — candidate для media keys та Control Center [20]. Реальний routing на AVAudioEngine треба перевірити. Зареєструвати handlers один раз і remove при teardown; metadata update за подіями. Finder open-with, UTType, standard menus, volume routing через system output. Bluetooth/AirPlay залежить від конкретного backend; PoC на реальному Mac. Sleep/wake і default output changes: serialized recovery збереженого intent. Не використовувати private APIs або глобальне перехоплення чужих keyboard events.

App Sandbox: user-selected read-only access; security-scoped bookmarks для persistent access, start/stop balanced, refresh stale bookmarks [21]. Network client тільки для radio. Не потрібні microphone, screen recording або accessibility permission для інших apps.

| Ризик | Захист | Тест |
|---|---|---|
| ZIP bomb / traversal | Bounded extraction, path validation | Malicious archive corpus |
| Malformed BMP/tag | Bounds, integer overflow check | Fuzz |
| Stale playback callbacks | Generation + serialized commands | Rapid open/stop/seek |
| Audio dropout | RT-safe tap, backpressure by dropping frames | Stress render/import |
| NAS offline | Cancellation/retry, bookmark recovery | Disconnect |
| Network URL abuse | Scheme allowlist, explicit load | Invalid scheme/redirect |
| Preset GPU stalls | No OS exec, bounded input, optional module | Heavy preset |
| State corruption | Atomic writes, migration | Crash during save |
| Supply chain | Pin, SBOM, dependency audit | Release gate |
| Privacy | Redacted paths/tags, no telemetry by default | Log checks |

## 11. Структура репозиторію

```text
RetroAmp/
├── README.md
├── LICENSE
├── THIRD_PARTY_NOTICES.md
├── SECURITY.md
├── CONTRIBUTING.md
├── MileniAmp.xcodeproj/
├── App/
│   ├── AppDelegate.swift
│   ├── CompositionRoot.swift
│   ├── PlayerCommandRouter.swift
│   ├── Coordinators/
│   ├── WindowControllers/
│   ├── Views/
│   ├── Settings/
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
│   │   ├── AudioAVFoundation/
│   │   ├── PlaylistKit/
│   │   ├── ThemeKit/
│   │   ├── RenderKit/
│   │   ├── WindowKit/
│   │   ├── MetadataKit/
│   │   ├── StorageKit/
│   │   ├── VisualizationKit/
│   │   └── SystemIntegration/
│   └── Tests/
│       ├── PlayerDomainTests/
│       ├── AudioKitTests/
│       ├── PlaylistKitTests/
│       ├── ThemeKitTests/
│       ├── WindowKitTests/
│       └── VisualizationKitTests/
├── Optional/
│   ├── SFBAudioAdapter/
│   └── ProjectMBridge/
├── Tests/
│   ├── Integration/
│   ├── UITests/
│   │   ├── Screens/
│   │   ├── Flows/
│   │   └── Assertions/
│   ├── Fixtures/
│   │   ├── OriginalThemes/
│   │   ├── InvalidArchives/
│   │   ├── Playlists/
│   │   └── AuthorizedAudio/
│   └── Performance/
├── Docs/
│   ├── architecture.md
│   ├── compatibility.md
│   ├── audio-graph.md
│   ├── threat-model.md
│   ├── licensing.md
│   └── ADR/
│       ├── 0001-native-appkit.md
│       ├── 0002-audio-backend.md
│       ├── 0003-theme-import.md
│       └── 0004-visualizer.md
├── Scripts/
│   ├── test.sh
│   ├── verify-licenses.sh
│   ├── build-release.sh
│   └── sign-notarize.sh
└── .github/workflows/
    ├── ci.yml
    └── release.yml
```

Один SPM package з незалежними targets на початку, а не окремий package на кожен тип. App — єдиний composition root. Додаткові бекенди не підключати до default release без PoC.

### Package.swift (ескіз)

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RetroCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PlayerDomain", targets: ["PlayerDomain"]),
        .library(name: "AudioKit", targets: ["AudioKit"]),
        .library(name: "AudioAVFoundation", targets: ["AudioAVFoundation"]),
        .library(name: "PlaylistKit", targets: ["PlaylistKit"]),
        .library(name: "ThemeKit", targets: ["ThemeKit"])
    ],
    targets: [
        .target(name: "PlayerDomain"),
        .target(name: "AudioKit", dependencies: ["PlayerDomain"]),
        .target(name: "AudioAVFoundation", dependencies: ["AudioKit", "PlayerDomain"]),
        .target(name: "PlaylistKit", dependencies: ["PlayerDomain"]),
        .target(name: "ThemeKit"),
        .testTarget(name: "PlayerDomainTests", dependencies: ["PlayerDomain"]),
        .testTarget(name: "PlaylistKitTests", dependencies: ["PlaylistKit"]),
        .testTarget(name: "ThemeKitTests", dependencies: ["ThemeKit"])
    ]
)
```

Це неповний manifest без source files; не є runnable проєктом. Pin ZIPFoundation лише після license review. Commit Package.resolved.

## 12. QA та критерії приймання

З огляду на досвід тест-автоматизації — окремі Screens (accessibility identifiers/selectors), Flows (дії), Assertions, Data Builders. XCTest або Swift Testing для domain, XCUITest для UI. Не мокати AVAudioNode internals: fake AudioBackend для state, integration tests для справжнього graph.

| ID | Сценарій | Очікування |
|---|---|---|
| AUD-01 | Play/pause/resume | Position and intent preserved |
| AUD-02 | Seek while playing/paused | Точність у заданому допуску |
| AUD-03 | Open A→B→C, stale completion A | C залишається current |
| AUD-04 | Stop while loading/buffering | Немає autoplay після completion |
| AUD-05 | EOF / repeat one | Один deterministic transition |
| AUD-06 | Output device removed | Recovery / clear error |
| AUD-07 | Gapless same-format | Немає доданого розриву в allowable PCM |
| AUD-08 | EQ bypass and gain | Відповідність очікуваній response |
| PL-01 | Duplicate entries | Стабільні UUID |
| PL-02 | Reorder current | Поточний трек не змінюється |
| PL-03 | M3U/PLS encoding | Paths і diagnostics коректні |
| PL-04 | Shuffle repeat cycle | Кожний entry один раз |
| SK-01 | Valid permitted WSZ | Atomic import, diagnostics |
| SK-02 | Missing optional / mixed case | Controlled fallback |
| SK-03 | ZIP traversal/bomb | Reject; no outside writes |
| SK-04 | Corrupt BMP | Error без crash |
| WIN-01 | Multi-monitor mixed DPI | Correct scale/snap |
| WIN-02 | Disconnect display | Усі вікна доступні |
| SYS-01 | Media keys | Єдиний state machine |
| SYS-02 | Stale bookmark | Запит доступу/помилка |
| VIS-01 | Hidden spectrum | CPU зменшується, audio триває |
| VIS-02 | Visualizer failure | Audio незалежне |
| IO-01 | NAS offline | Черга збережена |

Тестовий corpus складається з власних тем, синтетичних архівів/плейлистів, тиші та дозволених локальних аудіофайлів. Не включати захищену музику у CI. Для DSP використовувати аналітичну АЧХ або offline-rendering на дозволених даних. Fuzz parsers на розміри, truncated bytes, Unicode, sequences; Address/Thread Sanitizers окремо.

### Нефункціональні цілі (не виміряні)

| Метрика | Ціль | Метод |
|---|---|---|
| Cold launch | p95 ≤1 с на M5 Pro | 30 runs Release |
| Local seek | p95 ≤150 ms | 100 seek events на local PCM/MP3 |
| Idle CPU | ≤1% одного ядра | Instruments 60 s |
| Playback CPU | ≤5% одного ядра | 10 хв без visualizer |
| Memory | ≤150 MiB MVP | Steady-state footprint, 1000 entries |
| Analyzer | 30–60 FPS | Frame timing, battery |
| Audio stability | 0 помітних dropout за 60 хв stress | Diagnostics + manual |
| Playlist | 10 000 entries без UI freeze | Synthetic metadata |
| Security | 0 writes outside cache | Malicious corpus |
| Domain coverage | ≥85% line coverage | Xcode coverage |

Показники уточнити після PoC, non-comparable hardware не змішувати. Перевірити різні macOS, sample rates, Retina, external displays, mission control, sleep, USB/Bluetooth, NAS.

## 13. CI/CD та дистрибуція

Зафіксувати Xcode build/SDK і toolchain; arm64 Release — обов’язково, x86_64 тільки після перевірки binary dependencies. PR: swift test, xcodebuild test, coverage, lint за потреби, license checks. Sanitizers окремо. Build/Release matrix на macOS runners.

План команд, виконуваних після створення project/scheme:

```bash
swift test --package-path Packages/RetroCore
xcodebuild -list -project MileniAmp.xcodeproj
xcodebuild test -project MileniAmp.xcodeproj -scheme MileniAmp -destination 'platform=macOS' -enableCodeCoverage YES
xcodebuild archive -project MileniAmp.xcodeproj -scheme MileniAmp -configuration Release -archivePath build/MileniAmp.xcarchive
```

Стартовий channel: GitHub Releases, Developer ID signed/notarized DMG або ZIP. Hardened Runtime, мінімальні entitlements, підписати nested libraries, notarize через notarytool і staple [22]. Gatekeeper smoke-test на clean Mac. App Store — окреме рішення через sandbox, сторонні binary libraries та license obligations. Updater підписаний, explicit policy, rollback. Release gates: CI, format matrix, SBOM, third-party notices, asset provenance, signature, notarization.

## 14. Ліцензії та права

| Компонент | Джерело ліцензії | Політика |
|---|---|---|
| Власний Swift код | Вибирає автор | MIT або Apache-2.0 після рішення |
| Apple frameworks | SDK/OS terms | Використовувати системні frameworks |
| Webamp | MIT [6] | Reference; notices при reuse |
| Audacious core | BSD-2-Clause [8] | Reference, audit при reuse |
| Audacious plugins | Різні [9] | File-level audit |
| Qmmp | Fedora GPL-2.0-or-later AND CC-BY-SA-4.0 [10] | Не переносити код у permissive baseline |
| Qt | LGPL/GPL/commercial [18] | Не core dependency |
| ZIPFoundation | MIT [12] | Pin + notices |
| SFBAudioEngine | MIT engine; decoders окремо [11] | Transitive license review |
| projectM | LGPL 2.1, exact tag review [14] | Optional/compliance gate |
| Butterchurn | MIT engine [16] | Presets мають окремі права |
| MilkDrop source | Доступний, exact LICENSE audit [13] | Не прямий порт |
| Скіни, шрифти, artwork, presets | Індивідуальні права | Не включати без дозволу |
| Winamp source/brand | Історія WCL і права власника [23] | Не використовувати архівні форки як permissive source |

2024 року Llama Group анонсувала доступ до Windows player source, зберігаючи контроль над офіційною версією. Публічний репозиторій згодом вилучено, повідомлялося про обмежувальну WCL [23]. Не виходити з припущення, що Winamp є permissive open source.

Обов’язково:
- SPDX per component/version/commit; THIRD_PARTY_NOTICES, SBOM (SPDX/CycloneDX).
- Реєстр provenance для assets: author/license/scope/source.
- LGPL: не тільки dynamic linking; перевірити notices, corresponding source, права модифікації та повторного лінкування/заміни, distribution constraints. App Store та code signing можуть додати складності.
- Не заявляти офіційне партнерство з Winamp, перевірити власну назву.
- Візуально точне відтворення чужого дизайну лише після підтверджених прав.
- Перед комерційним release — окремий юридичний аудит конкретних версій.

## 15. Roadmap

Оцінка одного досвідченого інженера, 6 ефективних годин/день, без великих невідомих та юридичної роботи.

| Етап | Дні | Definition of Done |
|---|---:|---|
| 0. Discovery / spikes | 3–5 | arm64 build, decoder matrix, ADRs, concept |
| 1. Foundation | 3–5 | Xcode app, SPM domain, fake backend, CI |
| 2. Audio MVP | 7–10 | Decode/play/seek/EQ, integration tests |
| 3. Native UI | 7–10 | Власні вікна, menu, scale, docking, accessibility |
| 4. Playlist/persistence | 5–8 | Import/export, shuffle/repeat, restore |
| 5. Theme importer | 6–10 | Safe WSZ, fixtures, diagnostics, fallback |
| 6. Spectrum | 3–5 | Bounded PCM tap, FFT, frame pacing |
| 7. System integration | 4–7 | Remote, Finder, device/NAS/sleep |
| 8. Beta hardening | 6–10 | Gapless subset, performance, format validation |
| 9. Optional visualizer | 6–12 | projectM/Metal PoC and compliance |
| 10. Distribution | 3–5 | Signed notarized artifact, notices |
| **Разом** | **53–87** | **318–522 годин** |

MVP без повного WSZ та optional visualizer — приблизно 28–43 робочі дні, 168–258 годин; терміни коригувати після spikes.

### Issue backlog

| ID | Завдання | Залежить від | Приймання |
|---|---|---|---|
| RAMP-001 | Bootstrap app/SPM | — | Launch, CI |
| RAMP-002 | Audio backend ADR | 001 | Real Mac decode PoC |
| RAMP-003 | Queue state machine | 001 | Deterministic tests |
| RAMP-004 | Fake backend/router | 003 | UI-independent flows |
| RAMP-005 | AVFAudio playback | 002,004 | Authorized files |
| RAMP-006 | Seek/generation | 005 | Stale ignored |
| RAMP-007 | EQ/gain/balance | 005 | Offline response |
| RAMP-008 | Own main view | 004 | Native accessible UI |
| RAMP-009 | Playlist view | 003,008 | Drag/drop |
| RAMP-010 | Docking | 008,009 | Multi-display |
| RAMP-011 | M3U/PLS | 003 | Fixtures |
| RAMP-012 | Bookmarks/state | 001 | Restore/recovery |
| RAMP-013 | Safe archive reader | 001 | Malicious corpus rejection |
| RAMP-014 | Theme model/adapter | 013,008 | Allowed theme diagnostics |
| RAMP-015 | PCM analyzer | 005 | Bounded tap |
| RAMP-016 | Media controls | 005 | Hardware verified |
| RAMP-017 | Gapless/SFB | 005 | Format matrix |
| RAMP-018 | projectM spike | 015 | Build and license gate |
| RAMP-019 | Release process | MVP | Notarized candidate |

Kill criteria: якщо native decoder не відповідає формату/seek — SFB spike; якщо projectM не має стабільної arm64 збірки або compliance — вилучити з 1.0; якщо WSZ import не bounded — відкласти; якщо media key routing не працює через public API — документувати обмеження, не використовувати private APIs.

## 16. Перший практичний крок і невирішені рішення

1. Створити AppKit Xcode app, базовий SPM package, domain state machine та fake backend.
2. Створити власне компактне transport window.
3. Підключити AVAudioEngine та відкрити дозволений файл через NSOpenPanel.
4. Реалізувати play, pause, stop, seek, volume; виміряти latency і output recovery.
5. Додати EQ, queue, native menu та XCUITest identifiers.
6. Створити власну тему і тестові архіви, перевірити theme importer.
7. Зафіксувати ADRs, exact dependency versions; після цього масштабувати UI.

| Рішення | Default пропозиція |
|---|---|
| macOS minimum | 14.0 після перевірки SDK |
| CPU | Apple Silicon first |
| Назва | RetroAmp тимчасово |
| Ліцензія власного коду | MIT |
| UI | AppKit і власний дизайн |
| Теми | Локальний імпорт дозволених WSZ |
| Audio | AVFAudio baseline, SFB adapter |
| Library | SQLite після MVP |
| Visualization | Original MetalKit; projectM optional |
| Release | Notarized Developer ID |
| Exact appearance | Потрібне підтвердження дозволу |

## 17. Джерела

Дата перевірки: 24.12.2026. URL без параметрів відстеження. Rolling branches і metadata можуть змінюватися. Деякі посилання — додаткові входи до документації, знайдені в перевірених репозиторіях; реалізація потребує ревізії конкретних API/tag.

1. [Apple AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine)
2. [Apple AVAudioPlayerNode](https://developer.apple.com/documentation/avfaudio/avaudioplayernode)
3. [Apple AVAudioFile](https://developer.apple.com/documentation/avfaudio/avaudiofile)
4. [Apple AVAudioUnitEQ](https://developer.apple.com/documentation/avfaudio/avaudiouniteq)
5. [Apple vDSP.FFT](https://developer.apple.com/documentation/accelerate/vdsp/fft)
6. [Webamp repository](https://github.com/captbaritone/webamp), [npm package](https://www.npmjs.com/package/webamp)
7. [Webamp documentation](https://docs.webamp.org/)
8. [Audacious core](https://github.com/audacious-media-player/audacious)
9. [Audacious plugins](https://github.com/audacious-media-player/audacious-plugins), [official download/build](https://www.audacious-media-player.org/download)
10. [Qmmp official features](https://qmmp.ylsoftware.com/features.php), [official home](https://qmmp.ylsoftware.com/), [Fedora license metadata](https://packages.fedoraproject.org/pkgs/qmmp/qmmp/)
11. [SFBAudioEngine](https://github.com/sbooth/SFBAudioEngine), [reference documentation](https://sbooth.github.io/SFBAudioEngine/)
12. [ZIPFoundation](https://github.com/weichsel/ZIPFoundation), [upstream license](https://github.com/weichsel/ZIPFoundation/blob/development/LICENSE)
13. [MilkDrop author page](https://www.geisswerks.com/about_milkdrop.html), [plugin homepage](https://www.geisswerks.com/milkdrop/)
14. [projectM](https://github.com/projectM-visualizer/projectm), [Metal/Vulkan backend issue](https://github.com/projectM-visualizer/projectm/issues/683), [license metadata](https://github.com/projectM-visualizer/projectm/blob/master/vcpkg.json), [Homebrew metadata](https://formulae.brew.sh/formula/projectm)
15. [Apple OpenGL deprecation](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/OpenGL-MacProgGuide/index.html)
16. [Butterchurn](https://github.com/jberg/butterchurn), [npm package](https://www.npmjs.com/package/butterchurn)
17. [Apple NSWindow.backingScaleFactor](https://developer.apple.com/documentation/appkit/nswindow/backingscalefactor)
18. [Qt licensing](https://doc.qt.io/qt-6/licensing.html)
19. [Skinner Atlas historical reference](https://winampheritage.com/skin/skinner-atlas/126738), [secondary WSZ overview](https://wiki.serp.co/file-types/wsz/)
20. [Apple MPRemoteCommandCenter](https://developer.apple.com/documentation/mediaplayer/mpremotecommandcenter), [MPNowPlayingInfoCenter](https://developer.apple.com/documentation/mediaplayer/mpnowplayinginfocenter)
21. [Apple accessing files from App Sandbox](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)
22. [Apple notarizing macOS software](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
23. [Llama Group statement 16.05.2024 PDF](https://www.llama-group.com/wp-content/uploads/2024/05/2024-05-16-open-source-en.pdf), [Tom’s Hardware — repository removal](https://www.tomshardware.com/tech-industry/winamp-owner-deletes-open-source-repository-after-a-bumpy-month-on-github)

**Підсумок:** спочатку нативний аудіорушій і queue, далі незалежні панелі й власна тема, потім legacy importer, macOS integration і візуалізації. Така послідовність знижує ризики, залишає можливість backend replacement і дозволяє тестувати функціональність без залежності від графічних ресурсів.

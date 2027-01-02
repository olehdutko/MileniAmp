# MileniAmp

MileniAmp — нативний аудіоплеєр для macOS на Swift і AppKit. Він відтворює локальні файли, має окремі панелі плеєра, еквалайзера й плейлиста, підтримує імпорт скінів Winamp і кілька режимів аудіовиходу.

MileniAmp is a native macOS audio player built with Swift and AppKit. It plays local files and provides separate player, equalizer, and playlist panels, Winamp skin import, and several audio output modes.

[Завантажити / Download for Apple Silicon](https://github.com/olehdutko/MileniAmp/releases/latest/download/MileniAmp-macOS-arm64.zip) · macOS 14+

**Аудіоформати / Audio formats:** MP3 · FLAC · WAV (PCM) · AIFF (PCM) · M4A (AAC, ALAC)

**Плейлисти / Playlists:** M3U · M3U8 · PLS · CUE

[Українська](#українська) · [English](#english)

## Знімки екрана / Screenshots

**Liquid Glass — вбудована тема MileniAmp**

<img src="README-assets/liquid-glass.png" alt="MileniAmp із вбудованою темою Liquid Glass: плеєр, еквалайзер і плейлист / MileniAmp with the built-in Liquid Glass theme" width="720">

**Підтримка скінів Winamp**

| Modern · MMD3 | Classic | Modern · компактний / compact |
| :---: | :---: | :---: |
| <img src="README-assets/winamp-modern-mmd3.png" alt="MileniAmp з імпортованим скіном Winamp Modern MMD3 / MileniAmp with an imported Winamp Modern MMD3 skin" width="320"> | <img src="README-assets/winamp-classic.png" alt="MileniAmp з імпортованим скіном Winamp Classic / MileniAmp with an imported Winamp Classic skin" width="240"> | <img src="README-assets/winamp-modern-compact.png" alt="MileniAmp з іншим імпортованим скіном Winamp Modern / MileniAmp with another imported Winamp Modern skin" width="280"> |

Знімки демонструють підтримку імпортованих скінів; їхні архіви не входять до застосунку. / These screenshots demonstrate imported-skin support; the skin archives are not bundled with the app.

## Українська

MileniAmp працює з локальною музичною колекцією без облікового запису. Черга, налаштування звуку й розташування панелей зберігаються на Mac.

### Основні можливості

- **Оформлення.** Liquid Glass — вбудована тема. Сумісні локальні скіни Winamp Classic і Modern можна імпортувати та застосовувати без перезапуску.
- **Локальний аудіовихід.** Доступні системний мікшер, перемикання частоти пристрою відповідно до треку та ексклюзивний цілочисельний PCM для сумісного виходу. Вибраний ексклюзивний режим не перемикається на системний мікшер автоматично.
- **Еквалайзер.** Десять смуг, власні пресети, профілі для різних аудіовиходів і автоматичний вибір жанрового пресету за тегами або CUE.
- **Панелі та метадані.** Плеєр, еквалайзер, плейлист і секція «Зараз грає» примагнічуються та можуть рухатися разом. Секція показує локальну обкладинку альбому й текст пісні.
- **Робота з колекцією.** CUE дає змогу відтворювати треки з одного аудіофайлу, для сумісних треків доступна підготовка безшовного переходу. Є автоплейлисти з папок і додавання файлів через Finder.
- **Трансляція.** Підтримуються AirPlay і Google Cast; чергою можна керувати в MileniAmp.
- **Bandcamp.** Вікно **Файл → Bandcamp…** відкриває вашу власну колекцію через Subsonic API Bandcamp (бета): перегляд, пошук, відтворення й додавання в плейлист.

### Обкладинка альбому й текст пісні

Окрема секція «Зараз грає» оновлюється разом із поточним треком: угорі показує обкладинку альбому, нижче — текст пісні. Обкладинка береться з файлів `Cover.jpg`, `Folder.jpg` або `Cover.png` у папці альбому; якщо такого файлу немає, використовується зображення, вбудоване в аудіофайл. Текст читається з тегів треку або з однойменного файлу `.lrc` чи `.txt` поруч з аудіофайлом. Часові позначки LRC прибираються для читання; довгий текст можна прокручувати смугою в стилі плейлиста.

Секція типово стоїть праворуч від плеєра: її ширина становить 75% ширини плеєра, а висота відповідає стосу плеєра, еквалайзера й плейлиста. Її можна від’єднати або примагнітити до інших панелей, щоб переносити їх разом. У sandbox-збірці доступ до сусідніх файлів можна надати кнопкою вибору папки в секції. Онлайн-обкладинки й онлайн-тексти зараз не завантажуються.

### Аудіоформати та файли плейлистів

| Що можна відкрити | Формати |
| --- | --- |
| Аудіо | **MP3, FLAC, WAV (PCM), AIFF (PCM), M4A (AAC або ALAC)** |
| Плейлисти й розмітка альбомів | **M3U, M3U8, PLS, CUE** |
| Експорт плейлистів | **M3U8, PLS** |

Наведені аудіоформати перевірені на тестових файлах; сумісність конкретного файла залежить від кодека та його параметрів. CUE — розмітка треків, а не окремий аудіокодек. DSD (`.dsf`) і DoP наразі не підтримуються.

### Завантаження й перший запуск

[**Завантажити MileniAmp для Apple Silicon**](https://github.com/olehdutko/MileniAmp/releases/latest/download/MileniAmp-macOS-arm64.zip) · [Усі релізи](https://github.com/olehdutko/MileniAmp/releases)

Потрібні Mac з Apple Silicon (M1 або новішим) і macOS 14 або новіша. Розпакуйте ZIP, перенесіть `MileniAmp.app` у «Програми» й відкрийте його. Збірку підписано локальним підписом. Якщо macOS обмежує перший запуск, скористайтеся інструкцією Apple. [Відкриття застосунків на Mac](https://support.apple.com/uk-ua/102445)

Мову інтерфейсу можна змінити в меню **MileniAmp → Мова**. Українська й англійська доступні незалежно від мови macOS. Після підтвердження плеєр перезапуститься та відновить чергу. Під час першого запуску плеєр, еквалайзер, плейлист і секція «Зараз грає» відкриті. Надалі застосунок відновлює вибрану видимість панелей.

### Відтворення

- **Відкриття.** Команди **Файл → Відкрити файл…** і **Відкрити й відтворити…** дають вибір між підготовкою треку та негайним запуском. Файли також можна відкрити з Finder або додати в чергу перетягуванням.
- **Аудіоформати.** Перевірено MP3, FLAC, PCM WAV і AIFF, а також AAC та ALAC у M4A. Сумісність залежить від кодека й параметрів файлу.
- **Керування.** Відтворення, пауза, стоп, попередній і наступний треки, перемотування, гучність і стереобаланс. Натисніть на час, щоб перемкнутися між часом від початку й залишком. Доступні системні медіаклавіші та керування з «Зараз грає».
- **Повтор і перемішування.** Повторюйте трек, альбом, виконавця або весь плейлист. Перемішуйте весь плейлист або треки поточного виконавця, альбому чи жанру. Якщо обидва режими обмежують групу, відтворюються треки зі спільної частини цих груп.
- **Без пауз між сумісними треками.** Під час локального відтворення MileniAmp може заздалегідь підготувати наступний сумісний трек. Після перезапуску натисніть **Відтворити**, щоб продовжити з попередньої позиції.
- **Переривання.** Під час зміни аудіовиходу або переходу Mac у сон плеєр зберігає позицію та призупиняє трек; після відновлення натисніть **Відтворити**. Застарілий запуск аудіовиходу не відновлює зупинений чи вже змінений трек.

### Локальний аудіовихід

У меню **Відтворення → Локальний аудіовихід** доступні три режими.

| Режим | Поведінка |
| --- | --- |
| Системний мікшер | Звичайне відтворення через macOS із гучністю, балансом, EQ і візуалізацією. |
| Частота дискретизації треку | MileniAmp перемикає частоту вибраного в macOS аудіопристрою перед відтворенням. Потрібна підтримка відповідної частоти пристроєм. |
| Ексклюзивний PCM (Bit-perfect) | MileniAmp займає пристрій через Core Audio hog mode і передає цілочисельний PCM без програмної гучності, балансу, EQ чи ресемплінгу з боку плеєра. |

Ексклюзивний режим розрахований на сумісні моно- або стереопристрої та цілочисельні PCM-файли, FLAC і ALAC. Якщо пристрій не може надати потрібний PCM-формат, плеєр повідомить про це. Безшовний перехід у цьому режимі потребує однакової частоти, кількості каналів і розрядності наступного треку, яку підтримує поточний формат виходу. Перемикання частоти ЦАПа може створити паузу. У режимі частоти треку після зупинки повертається попередня частота пристрою. Якщо для bit-perfect немає сумісного цілочисельного PCM-виходу, плеєр повідомляє про це й не перемикається на системний мікшер без вибору користувача. DSD і DoP не підтримуються.

### Плейлисти та музична бібліотека

- **Черга.** Додавайте файли й папки, перетягуйте треки для зміни порядку, запускайте трек подвійним кліком, виділяйте й прибирайте кілька записів або очищайте чергу. Дублікати файлів залишаються окремими записами; видалення з черги не видаляє файли з диска. Видно поточний трек, кількість записів і сумарну відому тривалість. Пошук знаходить треки за назвою, виконавцем або альбомом.
- **Finder.** Виберіть аудіофайли, CUE або папки, натисніть правою кнопкою та виберіть **Служби → Додати в Мілені Амп**. Плеєр додає їх у кінець черги й продовжує поточний трек. Також можна відкривати аудіофайли через **Відкрити за допомогою**.
- **Файли плейлистів.** Імпортуйте M3U, M3U8, PLS та CUE, експортуйте M3U8 або PLS. CUE розділяє аудіофайл на окремі треки. Зберігайте аркуш і файли, на які він посилається, в одній папці. Для старих M3U можна вибрати резервне кодування Windows-1251 або Windows-1252. Недоступні записи залишаються в списку з позначкою; для переміщеного файлу можна вказати новий шлях через меню **Плейлісти**. Під час імпорту плеєр повідомляє про пропущені записи.
- **Метадані.** Виконавець, альбом і назва треку мають різні кольори в одному рядку. Фон допомагає розрізнити групи альбомів у Liquid Glass. За відсутності назви треку використовується назва файлу. Наведіть курсор на рядок на 8 секунд, щоб побачити основні метадані треку.
- **Автоплейлисти з папок.** Додавайте папки через **Файл → Автоплейлисти з папок**. Список відстежуваних папок оновлюється приблизно раз на п’ять секунд; також можна відкрити список конкретної папки, оновити його вручну або прибрати папку з відстеження.

### Еквалайзер і візуалізація

- **Десять смуг EQ.** Налаштовуйте смуги від 60 Гц до 16 кГц у межах ±12 дБ, використовуйте вбудовані жанрові пресети й «Рівний» або зберігайте та видаляйте власні. EQ можна вимкнути без втрати налаштувань; окремі профілі зберігаються для різних аудіовиходів. Індикатор піка показує рівень і перевантаження.
- **Жанрові пресети.** Увімкніть EQ і автоматичний режим у списку пресетів або меню **Відтворення**, щоб плеєр підбирав пресет за жанром із тегів або CUE. Доступні категорії: класика, джаз, рок, метал, поп, електронна музика, хіп-хоп, регі та акустика. Жанр поточного треку має пріоритет; за відсутності відповідного жанру може використовуватися жанр іншого треку того самого альбому. Якщо відповідності немає, зберігається ручний профіль аудіовиходу. Ручний вибір пресету чи зміна смуги вимикає автоматичний режим.
- **Preamp і візуалізатор.** Регулюйте вхідне підсилення окремо від гучності та жанрових пресетів. У меню **Вигляд** можна вибрати спектр, осцилограму або вимкнути візуалізацію.

### Трансляція

Відкрийте панель **Трансляція** праворуч від EQ або через меню **Відтворення**.

| Режим | Як підключитися |
| --- | --- |
| AirPlay | У панелі натисніть кнопку AirPlay й виберіть сумісний пристрій. |
| Google Cast | У розділі **Google Cast** виберіть **Знайти пристрої Cast…**, дозвольте доступ до локальної мережі та виберіть приймач. Mac і приймач мають бути в одній мережі IPv4. Перевірено XGIMI через AirScreen та Google Nest Audio. |

Керуйте чергою, перемотуванням і гучністю потоку Cast у MileniAmp. Через цю ж панель можна перейти до локального відтворення. Для EQ, підсилення й балансу використовуйте локальний режим. Трансляція використовує вибрані вами локальні файли.

### Вікна, мініплеєр і скіни

- **Панелі.** Головний плеєр, плейлист і EQ можна показувати окремо. Відкриті додаткові панелі тимчасово ховаються під час згортання плеєра й повертаються після його відновлення. У Liquid Glass підсуньте панелі одна до одної, щоб з’єднати їх. Діагональне перетягування нижнього правого кута найнижчої панелі масштабує весь комплект; також є меню **Вигляд → Масштаб панелей**. Права й нижня межі плейлиста змінюють його ширину й висоту. **Вигляд → Скинути розмір плейлиста** повертає типовий розмір. Між з’єднаними панелями залишається щілина 4 pt. Позиції, стики й розміри зберігаються; групу можна переносити між дисплеями.
- **Мініплеєр.** Відображається поверх звичайних вікон і показує виконавця, альбом, трек, смугу часу, керування й компактний спектр. Подвійний клік по фону повертає повний плеєр.
- **Вбудовані теми.** У меню **Вигляд → Тема** доступний Liquid Glass — єдина вбудована тема. Її намальовано кодом застосунку, окремий архів для неї не потрібен. Раніше вибрані вбудовані теми при запуску замінюються на Liquid Glass.
- **Імпорт скінів.** Через **Вигляд → Керувати скінами… → Додати скіни…** або перетягуванням у менеджер можна додати кілька локальних `.wsz`, `.wal` чи `.zip`. Скін застосовується без перезапуску; його можна прибрати з бібліотеки, не видаляючи початковий архів. Менеджер показує звіт про пропущені й несумісні ресурси.
- **Сумісність скінів.** MileniAmp показує графіку сумісних скінів Winamp Classic і статичні макети Modern для плеєра, плейлиста й EQ. Якщо в Modern немає сумісної панелі, для неї використовується вигляд MileniAmp. Сценарії MAKI та динамічні макети не підтримуються. [Зразок Classic-скіна Skin the Library](Skins/README.md)

### Збереження, доступність і приватність

- Черга, позиція, вибраний скін, розміри й видимість вікон, режими відтворення та налаштування EQ зберігаються локально. Відтворення після запуску не починається автоматично. Для вибраних файлів зберігається доступ між запусками. Недоступні файли з зовнішніх дисків або NAS не видаляються з черги; їх можна вибрати повторно.
- Помилки й інформаційні повідомлення з’являються українською або англійською в діалогах із піктограмою та кнопкою закриття. Елементи керування мають підписи для VoiceOver і підтримують клавіатуру. Телеметрії немає; доступ до локальної мережі використовується для Cast, перевірка оновлень запускається вручну, а звернення до Bandcamp відбуваються лише після входу у вікні Bandcamp.

### Bandcamp

Bandcamp у липні 2026 року додав бета-підтримку Subsonic API для власної колекції фана; офіційний API на bandcamp.com/developer призначений лише лейблам і не використовується. Згенеруйте ім’я користувача та пароль у Bandcamp: **Налаштування фана → Subsonic**, потім у MileniAmp виберіть **Файл → Bandcamp…** і натисніть **Підключити**. Дані зберігаються в Keychain: **Відключити** лише завершує сеанс, а наступне **Підключити** не вимагає повторного введення; **Забути збережені дані** видаляє їх. Після ручного відключення застосунок не підключається сам.

Вікно показує колекцію альбомами з розкриттям у треки, пошук і кнопки **Відтворити** та **Додати в плейлист**. Вибрані треки завантажуються в локальний кеш (до 2 ГБ, найстаріші витісняються; **Очистити кеш** видаляє все) і далі поводяться як звичайні файли: EQ, візуалізація, трансляція. Зʼєднання лише HTTPS, без cookie й телеметрії; запити виконуються тільки після ваших дій у цьому вікні. Бета Bandcamp може працювати повільно на великих колекціях.

### Швидкі клавіші

| Клавіші | Дія |
| --- | --- |
| ⌘O / ⇧⌘O | Відкрити файл / відкрити файл і почати відтворення |
| Пробіл / ⌘. | Відтворити або призупинити / зупинити |
| ⌘[ / ⌘] | Попередній / наступний трек |
| ⌘L / ⌘E / ⌘I | Показати або приховати плейлист / EQ / «Зараз грає» |
| ⌘F | Знайти трек у черзі |
| ⇧⌘M | Перемкнути мініплеєр |
| ⇧⌘T | Відкрити керування скінами |

У меню **MileniAmp → Про MileniAmp** є версія, номер збірки, ручна перевірка оновлень на GitHub і посилання на Stand by Ukraine. Черга, позиція й параметри зберігаються на Mac. MileniAmp не збирає телеметрію. [Ліцензія MIT](LICENSE) · [Сторонні компоненти](THIRD_PARTY_NOTICES.md)

## English

MileniAmp works with a local music collection without requiring an account. The queue, audio settings, and panel positions are saved on the Mac.

### Main features

- **Appearance.** Liquid Glass is the built-in theme. Compatible local Winamp Classic and Modern skins can be imported and applied without restarting.
- **Local audio output.** Choose the macOS mixer, match the device sample rate to the track, or use exclusive integer PCM with a compatible output. The selected exclusive mode does not switch to the system mixer automatically.
- **Equalizer.** Ten bands, custom presets, profiles for different audio outputs, and automatic genre presets based on tags or CUE sheets.
- **Panels and metadata.** The player, equalizer, playlist, and Now Playing panel can dock and move together. Now Playing shows local album artwork and lyrics.
- **Music collection.** CUE provides access to tracks within one audio file, and compatible tracks can be prepared for gapless playback. Folder playlists and Finder integration help organize files.
- **Casting.** AirPlay and Google Cast are supported, with queue controls in MileniAmp.
- **Bandcamp.** **File → Bandcamp…** opens your own collection through Bandcamp's Subsonic API (beta): browse, search, play, or add to the playlist.

### Album artwork and lyrics

The separate Now Playing panel follows the current track. It displays album artwork above the lyrics. Artwork comes from `Cover.jpg`, `Folder.jpg`, or `Cover.png` in the album folder; if none is available, the panel uses artwork embedded in the audio file. Lyrics come from track tags or a matching `.lrc` or `.txt` file beside the audio file. LRC timestamps are removed for reading, and longer lyrics use a playlist-style scrollbar.

By default, the panel sits to the right of the player. Its width is 75% of the player width, and its height matches the combined player, equalizer, and playlist stack. Detach it or dock it with the other panels to move them together. In the sandbox build, the panel's folder button grants access to neighboring files. Online artwork and lyrics are not downloaded.

### Supported audio and playlist formats

| File type | Formats |
| --- | --- |
| Audio | **MP3, FLAC, WAV (PCM), AIFF (PCM), M4A (AAC or ALAC)** |
| Playlists and album cue sheets | **M3U, M3U8, PLS, CUE** |
| Playlist export | **M3U8, PLS** |

These audio formats passed tests with sample files; support for a particular file depends on its codec and settings. CUE describes tracks within an audio file rather than being an audio codec. DSD (`.dsf`) and DoP are not currently supported.

### Download and first launch

[**Download MileniAmp for Apple silicon**](https://github.com/olehdutko/MileniAmp/releases/latest/download/MileniAmp-macOS-arm64.zip) · [All releases](https://github.com/olehdutko/MileniAmp/releases)

Requires an Apple silicon Mac (M1 or later) and macOS 14 or later. Unzip the download, move `MileniAmp.app` to Applications, and open it. The build is ad hoc signed. If macOS restricts the first launch, follow Apple’s instructions. [Opening apps on your Mac](https://support.apple.com/en-us/102445)

Change the interface language from **MileniAmp → Language**. Ukrainian and English are available independently of the macOS language. After confirmation, the player restarts and restores your queue. On first launch, the player, equalizer, playlist, and Now Playing panel are open. Later launches restore your chosen panel visibility.

### Playback

- **Opening files.** Use **File → Open File…** to prepare a track, or **Open and Play…** to start it immediately. You can also open files from Finder or drag them into the queue.
- **Audio formats.** Tested formats include MP3, FLAC, PCM WAV and AIFF, and AAC and ALAC in M4A. Compatibility depends on the codec and file settings.
- **Playback controls.** Play, pause, stop, skip tracks, seek, adjust volume and stereo balance. Click the timer to switch between elapsed and remaining time. macOS media keys and Now Playing controls are available.
- **Repeat and shuffle.** Repeat a track, album, artist, or the whole playlist. Shuffle the entire playlist or tracks by the current artist, album, or genre. When both modes define a group, playback stays within tracks that belong to both.
- **Gapless playback.** During local playback, MileniAmp can prepare the next compatible track ahead of time. After restarting, press **Play** to resume from the previous position.
- **Interruptions.** When the audio output changes or the Mac goes to sleep, the player keeps the position and pauses the track; press **Play** after recovery. A stale audio start cannot resume a stopped or replaced track.

### Local audio output

Choose a mode from **Playback → Local Audio Output**.

| Mode | Behavior |
| --- | --- |
| System Mixer | Standard macOS playback with volume, balance, EQ, and visualization. |
| Match Track Sample Rate | MileniAmp sets the selected macOS output device to the track’s sample rate before playing. The device must support that rate. |
| Exclusive PCM (Bit-perfect) | MileniAmp takes exclusive access through Core Audio hog mode and sends integer PCM without applying software volume, balance, EQ, or resampling. |

Exclusive playback requires a compatible mono or stereo device and integer PCM, FLAC, or ALAC files. The player reports when the device cannot provide the required PCM format. Gapless playback in this mode requires matching sample rates and channel counts, with enough output bit depth for the next track. Changing the DAC’s sample rate can introduce a pause. Match Track Sample Rate restores the device’s previous rate after Stop. If bit-perfect has no compatible integer PCM output, the player reports this and does not switch to the System Mixer without your choice. DSD and DoP are currently unsupported.

### Playlists and music library

- **Queue.** Add files and folders, drag tracks to reorder them, double-click to play a track, select and remove multiple entries, or clear the queue. Duplicate files stay separate entries; removing entries never deletes audio files. The current track, entry count, and total known duration are shown. Search by track title, artist, or album.
- **Finder.** Select audio files, CUE sheets, or folders, right-click, and choose **Services → Add to MileniAmp**. The player appends them and continues the current track. Audio files are also available through **Open With**.
- **Playlist files.** Import M3U, M3U8, PLS, and CUE. Export M3U8 or PLS. CUE splits an audio file into tracks. Keep the sheet and its referenced files in the same folder. For older M3U files, choose Windows-1251 or Windows-1252 as a fallback encoding. Unavailable entries remain marked in the list; use the **Playlists** menu to locate a moved file. The player reports skipped entries during import.
- **Metadata.** The artist, album, and track title use different colors within a single row. Background shades distinguish album groups in Liquid Glass. When the title tag is missing, the player uses the filename. Hover over a row for 8 seconds to see key track metadata.
- **Folder playlists.** Add folders through **File → Folder Playlists**. Watched folders refresh about every five seconds. You can also open a folder’s playlist, refresh it manually, or remove the folder from the watch list.

### Equalizer and visualization

- **Ten-band EQ.** Adjust bands from 60 Hz to 16 kHz within ±12 dB, use built-in genre presets or Flat, and save or delete your own. Bypass EQ without losing its settings; separate profiles are saved per audio output. A peak meter shows signal level and clipping.
- **Genre presets.** Enable EQ and automatic EQ in the preset list or **Playback** menu to select a preset from the audio tags or CUE genre. Categories include classical, jazz, rock, metal, pop, electronic, hip-hop, reggae, and acoustic. The current track’s genre takes priority; if it has no matching genre, another track from the same album may supply one. With no match, the manual output profile remains in effect. Choosing a preset or changing a band turns automatic mode off.
- **Preamp and visualizer.** Adjust input gain independently of volume and genre presets. Use the **View** menu to select a spectrum, a waveform, or no visualization.

### Casting

Open the **Cast** panel to the right of EQ or from the **Playback** menu.

| Mode | How to connect |
| --- | --- |
| AirPlay | Click the AirPlay button in the panel and select a compatible device. |
| Google Cast | Under **Google Cast**, choose **Find Cast devices…**, allow Local Network access, and select a receiver. The Mac and receiver must be on the same IPv4 network. Tested with XGIMI via AirScreen and Google Nest Audio. |

Manage the queue, seek, and adjust Cast stream volume in MileniAmp. Use the same panel to switch back to local playback. EQ, gain, and stereo balance are available in local playback mode. Casting streams the local files you select.

### Windows, mini player, and skins

- **Panels.** Show the main player, playlist, and EQ separately. Open auxiliary panels hide temporarily when the player is minimized and return when it is restored. In Liquid Glass, bring panels together to dock them. Drag the bottom-right corner of the lowest panel diagonally to scale the group, or use **View → Panel Scale**. Drag the playlist’s right and bottom edges to resize it independently. **View → Reset Playlist Size** restores its default size. Docked panels keep a 4 pt gap. Positions, docking, and sizes persist; the group can move between displays.
- **Mini player.** Stays above regular windows and shows the artist, album, track, timeline, playback controls, and a compact spectrum. Double-click its background to return to the full player.
- **Built-in themes.** **View → Theme** offers Liquid Glass as the only built-in theme. It is drawn by the app and needs no separate skin archive. Previously selected built-in themes fall back to Liquid Glass on launch.
- **Skin import.** Use **View → Manage Skins… → Add Skins…** or drag multiple local `.wsz`, `.wal`, or `.zip` files into the manager. Apply a skin without restarting, or remove it from the library without deleting its source archive. The manager reports skipped and incompatible resources.
- **Skin compatibility.** MileniAmp displays artwork from compatible Winamp Classic skins and static Modern player, playlist, and EQ layouts. When a Modern panel is unavailable, MileniAmp uses its native panel. MAKI scripts and dynamic layouts are unsupported. [Skin the Library Classic skin](Skins/README.md)

### Persistence, accessibility, and privacy

- The queue, position, selected skin, window size and visibility, playback modes, and EQ settings are stored locally. Playback never starts automatically after launch. Access to selected files is remembered across launches. Unavailable files on external drives or NAS remain in the queue and can be located again.
- Errors and notices appear in Ukrainian or English dialogs with an icon and a Close button. Controls have VoiceOver labels and keyboard support. There is no telemetry; local network access is used for Cast, update checks are manual, and Bandcamp is contacted only after you sign in from the Bandcamp window.

### Bandcamp

In July 2026 Bandcamp added beta Subsonic API support for a fan's own collection; the official API at bandcamp.com/developer is for labels only and is not used. Generate a username and password in Bandcamp under **Fan Settings → Subsonic**, then choose **File → Bandcamp…** in MileniAmp and click **Connect**. The login is stored in the Keychain: **Disconnect** only ends the session and **Connect** needs no retyping; **Forget Saved Login** removes it. After a manual disconnect the app does not reconnect on its own.

The window lists the collection by album (expandable into tracks), offers search, and has **Play** and **Add to Playlist** buttons. Chosen tracks are downloaded into a local cache (up to 2 GB, oldest evicted; **Clear Cache** removes everything) and then behave like ordinary files: EQ, visualization, casting. Connections are HTTPS-only, with no cookies or telemetry, and requests are made only after your actions in that window. Bandcamp's beta can be slow on large collections.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘O / ⇧⌘O | Open a file / open a file and start playback |
| Space / ⌘. | Play or pause / stop |
| ⌘[ / ⌘] | Previous / next track |
| ⌘L / ⌘E / ⌘I | Show or hide the playlist / EQ / Now Playing |
| ⌘F | Search the queue |
| ⇧⌘M | Toggle the mini player |
| ⇧⌘T | Open the skin manager |

Choose **MileniAmp → About MileniAmp** to see the version and build, check for updates on GitHub, or visit Stand by Ukraine. The queue, position, and settings are stored on your Mac. MileniAmp collects no telemetry. [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)

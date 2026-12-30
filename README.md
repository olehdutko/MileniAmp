# MileniAmp

[Українська](#українська) · [English](#english)

## Українська

MileniAmp — нативний аудіоплеєр для macOS із темою Liquid Glass, підтримкою скінів Winamp і трансляцією через AirPlay та Google Cast.

### Завантаження й перший запуск

[**Завантажити MileniAmp для Apple Silicon**](https://github.com/olehdutko/MileniAmp/releases/latest/download/MileniAmp-macOS-arm64.zip) · [Усі релізи](https://github.com/olehdutko/MileniAmp/releases)

Потрібні Mac з Apple Silicon (M1 або новішим) і macOS 14 або новіша. Розпакуйте ZIP, перенесіть `MileniAmp.app` у «Програми» й відкрийте його. Збірку підписано локальним підписом. Якщо macOS обмежує перший запуск, скористайтеся інструкцією Apple. [Відкриття застосунків на Mac](https://support.apple.com/uk-ua/102445)

Мову інтерфейсу можна змінити в меню **MileniAmp → Мова**. Українська й англійська доступні незалежно від мови macOS. Після підтвердження плеєр перезапуститься та відновить чергу.

### Відтворення

- **Аудіоформати.** Перевірено MP3, FLAC, PCM WAV і AIFF, а також AAC та ALAC у M4A. Сумісність залежить від кодека й параметрів файлу.
- **Керування.** Відтворення, пауза, стоп, попередній і наступний треки, перемотування, гучність і стереобаланс. Натисніть на час, щоб перемкнутися між часом від початку й залишком. Доступні системні медіаклавіші та керування з «Зараз грає».
- **Повтор і перемішування.** Повторюйте трек, альбом, виконавця або весь плейлист. Перемішуйте весь плейлист або треки поточного виконавця, альбому чи жанру. Якщо обидва режими обмежують групу, відтворюються треки зі спільної частини цих груп.
- **Без пауз між сумісними треками.** Під час локального відтворення MileniAmp може заздалегідь підготувати наступний сумісний трек. Після перезапуску натисніть **Відтворити**, щоб продовжити з попередньої позиції.

### Локальний аудіовихід

У меню **Відтворення → Локальний аудіовихід** доступні три режими.

| Режим | Поведінка |
| --- | --- |
| Системний мікшер | Звичайне відтворення через macOS із гучністю, балансом, EQ і візуалізацією. |
| Частота дискретизації треку | MileniAmp перемикає частоту вибраного в macOS аудіопристрою перед відтворенням. Потрібна підтримка відповідної частоти пристроєм. |
| Ексклюзивний PCM (Bit-perfect) | MileniAmp займає пристрій через Core Audio hog mode і передає цілочисельний PCM без програмної гучності, балансу, EQ чи ресемплінгу з боку плеєра. |

Ексклюзивний режим розрахований на сумісні моно- або стереопристрої та цілочисельні PCM-файли, FLAC і ALAC. Якщо пристрій не може надати потрібний PCM-формат, плеєр повідомить про це. Безшовний перехід у цьому режимі потребує однакової частоти, кількості каналів і розрядності наступного треку, яку підтримує поточний формат виходу. Перемикання частоти ЦАПа може створити паузу. DSD і DoP не підтримуються.

### Плейлисти та музична бібліотека

- **Черга.** Додавайте файли й папки, перетягуйте треки для зміни порядку, прибирайте вибрані записи та очищайте чергу. Пошук знаходить треки за назвою, виконавцем або альбомом.
- **Finder.** Виберіть аудіофайли, CUE або папки, натисніть правою кнопкою та виберіть **Служби → Додати в Мілені Амп**. Плеєр додає їх у кінець черги й продовжує поточний трек. Також можна відкривати аудіофайли через **Відкрити за допомогою**.
- **Файли плейлистів.** Імпортуйте M3U, M3U8, PLS та CUE, експортуйте M3U8 або PLS. CUE розділяє аудіофайл на окремі треки. Зберігайте аркуш і файли, на які він посилається, в одній папці. Для переміщеного або недоступного запису можна вказати новий шлях через меню **Плейлісти**.
- **Метадані.** Виконавець, альбом і назва треку мають різні кольори в одному рядку. Фон допомагає розрізнити групи альбомів у Liquid Glass. За відсутності назви треку використовується назва файлу. Наведіть курсор на рядок на 8 секунд, щоб побачити доступні метадані.
- **Автоплейлисти з папок.** Додавайте папки через **Файл → Автоплейлисти з папок**. Можна відкрити список конкретної папки, оновити його й прибрати папку з відстеження.

### Еквалайзер і візуалізація

- **Десять смуг EQ.** Використовуйте вбудовані пресети або зберігайте й видаляйте власні. Налаштування EQ можна зберігати для різних аудіовиходів. Індикатор піка допомагає контролювати рівень сигналу.
- **Жанрові пресети.** Увімкніть EQ і автоматичний режим у меню **Відтворення**, щоб плеєр підбирав пресет за жанром із тегів або CUE. Для невідомого жанру використовуються налаштування аудіовиходу.
- **Preamp і візуалізатор.** Регулюйте вхідне підсилення окремо від гучності та жанрових пресетів. У меню **Вигляд** можна вибрати спектр, осцилограму або вимкнути візуалізацію.

### Трансляція

Відкрийте панель **Трансляція** праворуч від EQ або через меню **Відтворення**.

| Режим | Як підключитися |
| --- | --- |
| AirPlay | У панелі натисніть кнопку AirPlay й виберіть сумісний пристрій. |
| Google Cast | У розділі **Google Cast** виберіть **Знайти пристрої Cast…**, дозвольте доступ до локальної мережі та виберіть приймач. Mac і приймач мають бути в одній мережі IPv4. Перевірено XGIMI через AirScreen та Google Nest Audio. |

Керуйте чергою, перемотуванням і гучністю потоку Cast у MileniAmp. Через цю ж панель можна перейти до локального відтворення. Для EQ, підсилення й балансу використовуйте локальний режим. Трансляція використовує вибрані вами локальні файли.

### Вікна, мініплеєр і скіни

- **Панелі.** Головний плеєр, плейлист і EQ можна показувати окремо. У Liquid Glass підсуньте панелі одна до одної, щоб з’єднати їх. Діагональне перетягування нижнього правого кута найнижчої панелі масштабує весь комплект. Права й нижня межі плейлиста змінюють його ширину й висоту. **Вигляд → Скинути розмір плейлиста** повертає типовий розмір. Між з’єднаними панелями залишається щілина 4 pt.
- **Зараз грає.** Секція праворуч показує локальну обкладинку (`Cover.jpg`, `Folder.jpg`, `Cover.png` або вбудовану) і текст із тегів чи сусіднього `.lrc`/`.txt`. Її можна примагнітити до панелей і пересувати разом із плеєром. Для доступу до сусідніх файлів у sandbox-збірці виберіть папку музики кнопкою в секції.
- **Мініплеєр.** Відображається поверх звичайних вікон і показує виконавця, альбом, трек, смугу часу, керування й компактний спектр. Подвійний клік по фону повертає повний плеєр.
- **Скіни.** Liquid Glass та інші вбудовані теми доступні в меню **Вигляд**. Щоб імпортувати локальний скін, відкрийте **Вигляд → Керувати скінами… → Додати скіни…**, виберіть `.wsz`, `.wal` або `.zip` і натисніть **Застосувати**. MileniAmp підтримує графіку сумісних скінів Classic і статичні макети Modern. Сумісність Modern залежить від макета. Сценарії MAKI та динамічні макети наразі не підтримуються. [Зразок Classic-скіна Skin the Library](Skins/README.md)

### Швидкі клавіші

| Клавіші | Дія |
| --- | --- |
| ⌘O / ⇧⌘O | Відкрити файл / відкрити файл і почати відтворення |
| Пробіл / ⌘. | Відтворити або призупинити / зупинити |
| ⌘[ / ⌘] | Попередній / наступний трек |
| ⌘L / ⌘E | Показати або приховати плейлист / EQ |
| ⌘F | Знайти трек у черзі |
| ⇧⌘M | Перемкнути мініплеєр |
| ⇧⌘T | Відкрити керування скінами |

У меню **MileniAmp → Про MileniAmp** є версія, номер збірки, ручна перевірка оновлень на GitHub і посилання на Stand by Ukraine. Черга, позиція й параметри зберігаються на Mac. MileniAmp не збирає телеметрію. [Ліцензія MIT](LICENSE) · [Сторонні компоненти](THIRD_PARTY_NOTICES.md)

## English

MileniAmp is a native macOS audio player with a Liquid Glass theme, Winamp skin support, and streaming over AirPlay and Google Cast.

### Download and first launch

[**Download MileniAmp for Apple silicon**](https://github.com/olehdutko/MileniAmp/releases/latest/download/MileniAmp-macOS-arm64.zip) · [All releases](https://github.com/olehdutko/MileniAmp/releases)

Requires an Apple silicon Mac (M1 or later) and macOS 14 or later. Unzip the download, move `MileniAmp.app` to Applications, and open it. The build is ad hoc signed. If macOS restricts the first launch, follow Apple’s instructions. [Opening apps on your Mac](https://support.apple.com/en-us/102445)

Change the interface language from **MileniAmp → Language**. Ukrainian and English are available independently of the macOS language. After confirmation, the player restarts and restores your queue.

### Playback

- **Audio formats.** Tested formats include MP3, FLAC, PCM WAV and AIFF, and AAC and ALAC in M4A. Compatibility depends on the codec and file settings.
- **Playback controls.** Play, pause, stop, skip tracks, seek, adjust volume and stereo balance. Click the timer to switch between elapsed and remaining time. macOS media keys and Now Playing controls are available.
- **Repeat and shuffle.** Repeat a track, album, artist, or the whole playlist. Shuffle the entire playlist or tracks by the current artist, album, or genre. When both modes define a group, playback stays within tracks that belong to both.
- **Gapless playback.** During local playback, MileniAmp can prepare the next compatible track ahead of time. After restarting, press **Play** to resume from the previous position.

### Local audio output

Choose a mode from **Playback → Local Audio Output**.

| Mode | Behavior |
| --- | --- |
| System Mixer | Standard macOS playback with volume, balance, EQ, and visualization. |
| Match Track Sample Rate | MileniAmp sets the selected macOS output device to the track’s sample rate before playing. The device must support that rate. |
| Exclusive PCM (Bit-perfect) | MileniAmp takes exclusive access through Core Audio hog mode and sends integer PCM without applying software volume, balance, EQ, or resampling. |

Exclusive playback requires a compatible mono or stereo device and integer PCM, FLAC, or ALAC files. The player reports when the device cannot provide the required PCM format. Gapless playback in this mode requires matching sample rates and channel counts, with enough output bit depth for the next track. Changing the DAC’s sample rate can introduce a pause. DSD and DoP are currently unsupported.

### Playlists and music library

- **Queue.** Add files and folders, drag tracks to reorder them, remove selected entries, or clear the queue. Search by track title, artist, or album.
- **Finder.** Select audio files, CUE sheets, or folders, right-click, and choose **Services → Add to MileniAmp**. The player appends them and continues the current track. Audio files are also available through **Open With**.
- **Playlist files.** Import M3U, M3U8, PLS, and CUE. Export M3U8 or PLS. CUE splits an audio file into tracks. Keep the sheet and its referenced files in the same folder. Use the **Playlists** menu to locate the new path of a moved or unavailable file.
- **Metadata.** The artist, album, and track title use different colors within a single row. Background shades distinguish album groups in Liquid Glass. When the title tag is missing, the player uses the filename. Hover over a row for 8 seconds to see available metadata.
- **Folder playlists.** Add folders through **File → Folder Playlists**. Open a folder’s playlist, refresh it, or remove the folder from the watch list.

### Equalizer and visualization

- **Ten-band EQ.** Use built-in presets, or save and delete your own. EQ settings can be stored per audio output. A peak meter helps you monitor signal level.
- **Genre presets.** Enable EQ and automatic EQ in the **Playback** menu to select a preset from the audio tags or CUE genre. Unknown genres use the output profile.
- **Preamp and visualizer.** Adjust input gain independently of volume and genre presets. Use the **View** menu to select a spectrum, a waveform, or no visualization.

### Casting

Open the **Cast** panel to the right of EQ or from the **Playback** menu.

| Mode | How to connect |
| --- | --- |
| AirPlay | Click the AirPlay button in the panel and select a compatible device. |
| Google Cast | Under **Google Cast**, choose **Find Cast devices…**, allow Local Network access, and select a receiver. The Mac and receiver must be on the same IPv4 network. Tested with XGIMI via AirScreen and Google Nest Audio. |

Manage the queue, seek, and adjust Cast stream volume in MileniAmp. Use the same panel to switch back to local playback. EQ, gain, and stereo balance are available in local playback mode. Casting streams the local files you select.

### Windows, mini player, and skins

- **Panels.** Show the main player, playlist, and EQ separately. In Liquid Glass, bring panels together to dock them. Drag the bottom-right corner of the lowest panel diagonally to scale the group. Drag the playlist’s right and bottom edges to resize it independently. **View → Reset Playlist Size** restores its default size. Docked panels keep a 4 pt gap.
- **Now Playing.** The panel on the right shows local album art (`Cover.jpg`, `Folder.jpg`, `Cover.png`, or embedded art) and lyrics from tags or a neighboring `.lrc`/`.txt` file. Dock it beside the panels to move it with the player. In the sandbox build, use its folder button to grant access to neighboring files.
- **Mini player.** Stays above regular windows and shows the artist, album, track, timeline, playback controls, and a compact spectrum. Double-click its background to return to the full player.
- **Skins.** Liquid Glass and other built-in themes are available in the **View** menu. For local skins, choose **View → Manage Skins… → Add Skins…**, select a `.wsz`, `.wal`, or `.zip` archive, and click **Apply**. MileniAmp displays artwork from compatible Classic skins and static Modern layouts. Modern compatibility depends on the layout. MAKI scripts and dynamic layouts are currently unsupported. [Skin the Library Classic skin](Skins/README.md)

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘O / ⇧⌘O | Open a file / open a file and start playback |
| Space / ⌘. | Play or pause / stop |
| ⌘[ / ⌘] | Previous / next track |
| ⌘L / ⌘E | Show or hide the playlist / EQ |
| ⌘F | Search the queue |
| ⇧⌘M | Toggle the mini player |
| ⇧⌘T | Open the skin manager |

Choose **MileniAmp → About MileniAmp** to see the version and build, check for updates on GitHub, or visit Stand by Ukraine. The queue, position, and settings are stored on your Mac. MileniAmp collects no telemetry. [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)

# MileniAmp

[Українська](#українська) · [English](#english)

## Українська

MileniAmp — нативний аудіоплеєр для macOS. Відтворюйте свої файли, керуйте чергою й оформлюйте плеєр вбудованою темою Liquid Glass або сумісними скінами Winamp.

### Завантаження та встановлення

[**Завантажити MileniAmp для macOS**](https://github.com/olehdutko/MileniAmp/releases/latest/download/MileniAmp-macOS-arm64.zip) · [Усі релізи](https://github.com/olehdutko/MileniAmp/releases)

Потрібен Mac з Apple Silicon (M1 або новішим) і macOS 14 або новішою. Розпакуйте ZIP, перенесіть `MileniAmp.app` у «Програми» й відкрийте його. Збірка має локальний підпис і очікує на нотаризацію Apple. Якщо macOS блокує перший запуск, скористайтеся [інструкцією Apple](https://support.apple.com/uk-ua/102445).

### Керування

Мову інтерфейсу можна вибрати в меню **MileniAmp → Мова**. Після підтвердження застосунок перезапуститься і відновить чергу.

| Клавіші | Дія |
| --- | --- |
| ⌘O | Відкрити аудіофайл |
| ⇧⌘O | Відкрити файл і почати відтворення |
| Пробіл | Відтворити або призупинити |
| ⌘L | Показати або приховати плейлист |
| ⌘F | Знайти трек у черзі за назвою, виконавцем або альбомом |
| ⌘E | Показати або приховати еквалайзер |
| ⇧⌘M | Перемкнути повний плеєр і мініплеєр |
| ⇧⌘T | Відкрити керування скінами |

- **Плейлист.** Додавайте файли й папки, перетягуйте треки для зміни порядку та імпортуйте M3U, M3U8, PLS або CUE. CUE ділить один чи кілька аудіофайлів на окремі треки за індексами аркуша. Зберігайте CUE й аудіофайли, на які він посилається, в одній папці. Експорт доступний у M3U8 і PLS. Виконавець, альбом і назва треку мають різні відтінки в одному рядку. Наведіть курсор на рядок на 8 секунд, щоб переглянути доступні метадані.
- **Відтворення.** Є перемішування, повтор, десятисмуговий еквалайзер із пресетами й профілями для аудіовиходів, а також перехід без паузи між сумісними треками. Після перезапуску натисніть **Відтворити**, щоб продовжити з попередньої позиції.
- **Жанровий EQ.** Увімкніть еквалайзер, щоб застосовувати пресети за жанром із тегів альбому або CUE. Невідомий жанр використовує налаштування аудіовиходу. Ручний вибір пресету вимикає автоматичний режим. Його можна повернути через меню **Відтворення**. Регулятор **Preamp** працює окремо від гучності та пресетів.
- **Папки та вікна.** Через **Файл → Автоплейлисти з папок** можна відкрити плейлист, що оновлюється зі вмістом вибраної папки. У Liquid Glass підсуньте панель до краю сусідньої, щоб з’єднати їх. Нижній правий кут найнижчої панелі змінює спільний масштаб, права й нижня межі плейлиста змінюють його розміри. Мініплеєр залишається поверх звичайних вікон. Подвійний клік по його фону повертає повний плеєр.

Перевірені приклади аудіоформатів: MP3, FLAC, WAV і AIFF з PCM, AAC та ALAC у контейнері M4A. Сумісність залежить від кодека й параметрів файлу.

### Скіни

Liquid Glass вбудовано. Для імпорту відкрийте **Вигляд → Керувати скінами… → Додати скіни…**, виберіть архів `.wsz`, `.wal` або `.zip` і натисніть **Застосувати**. MileniAmp показує графіку сумісних Classic-скінів і статичних макетів Modern. Динамічні макети та сценарії MAKI наразі не підтримуються. Спробуйте [класичний скін Skin the Library](Skins/README.md).

У меню **MileniAmp → Про MileniAmp** є номер збірки, ручна перевірка релізів GitHub і посилання на гуманітарний фонд Stand by Ukraine. MileniAmp відтворює вибрані вами файли й не збирає телеметрію. Код поширюється за [ліцензією MIT](LICENSE). [Повідомлення про сторонні компоненти](THIRD_PARTY_NOTICES.md).

## English

MileniAmp is a native macOS audio player. Play your own files, manage the queue, and personalize the player with the built-in Liquid Glass theme or compatible Winamp skins.

### Download and install

[**Download MileniAmp for macOS**](https://github.com/olehdutko/MileniAmp/releases/latest/download/MileniAmp-macOS-arm64.zip) · [All releases](https://github.com/olehdutko/MileniAmp/releases)

Requires a Mac with Apple silicon (M1 or later) and macOS 14 or later. Unzip the download, move `MileniAmp.app` to Applications, and open it. The build is locally signed and awaits Apple notarization. If macOS blocks the first launch, follow [Apple’s instructions](https://support.apple.com/en-us/102445).

### Controls

Choose the interface language from **MileniAmp → Language**. After you confirm, the app restarts and restores your queue.

| Shortcut | Action |
| --- | --- |
| ⌘O | Open an audio file |
| ⇧⌘O | Open a file and start playback |
| Space | Play or pause |
| ⌘L | Show or hide the playlist |
| ⌘F | Search the queue by track title, artist, or album |
| ⌘E | Show or hide the equalizer |
| ⇧⌘M | Switch between the full player and the mini player |
| ⇧⌘T | Open the skin manager |

- **Playlist.** Add files and folders, drag tracks to reorder them, and import M3U, M3U8, PLS, or CUE playlists. CUE sheets split one or more audio files into individual tracks. Keep the CUE sheet and the referenced audio files in the same folder. Export to M3U8 or PLS. The artist, album, and track title appear in different shades on a single row. Hover over a row for 8 seconds to see available metadata.
- **Playback.** Shuffle, repeat, a ten-band equalizer with presets and output profiles, and gapless playback between compatible tracks are available. After restarting, press **Play** to resume from the previous position.
- **Genre EQ.** Turn on the equalizer to apply presets using album tags or CUE metadata. Albums with unknown genres use the output profile. Picking a preset manually switches off automatic EQ, which you can re-enable in the **Playback** menu. **Preamp** is independent of volume and presets.
- **Folders and windows.** Use **File → Folder Playlists** to open a playlist that follows the contents of a selected folder. In Liquid Glass, drag a panel near the edge of another to dock them together. Drag the bottom-right corner of the lowest panel to scale the group, or drag the right and bottom edges of the playlist to resize it. The mini player stays above regular windows. Double-click its background to return to the full player.

Tested audio samples include MP3, FLAC, PCM WAV and AIFF, and AAC and ALAC in M4A files. Compatibility depends on the codec and file settings.

### Skins

Liquid Glass is built in. To import a skin, choose **View → Manage Skins… → Add Skins…**, select a `.wsz`, `.wal`, or `.zip` archive, then click **Apply**. MileniAmp displays artwork from compatible Classic skins and static Modern layouts. Dynamic layouts and MAKI scripts are currently unsupported. Try the [Skin the Library Classic skin](Skins/README.md).

Choose **MileniAmp → About MileniAmp** to see the build number, check GitHub for a new release, or visit the Stand by Ukraine humanitarian foundation. MileniAmp plays the files you select and collects no telemetry. The source code is available under the [MIT license](LICENSE). [Third-party notices](THIRD_PARTY_NOTICES.md).

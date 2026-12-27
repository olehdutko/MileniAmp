# Сумісність аудіоформатів

Перевірено на Apple Silicon з macOS 26.5.1 (25F80) та Xcode 26.1.1 (17B100).
Усі зразки — приблизно 0,5 с монофонічної тиші з частотою 44,1 кГц.

| Формат | Відкриття і декодування в PCM | Відтворення до callback `.dataPlayedBack` |
|---|---|---|
| WAV PCM 16 bit | PASS | PASS |
| AIFF PCM 16 bit | PASS | PASS |
| AAC у M4A | PASS | PASS |
| ALAC у M4A | PASS | PASS |
| FLAC | PASS | PASS |
| MP3 | PASS | PASS |

Перевірки охоплюють конкретні зразки. Інші кодек-профілі, частоти, багатоканальні
файли та запуск на macOS 14 потребують окремої перевірки.

Позиція береться з render time `AVAudioPlayerNode` із додаванням початкової
позиції сегмента. Callback попереднього сегмента ігнорується після зупинки,
перемотування або вибору нового файлу. Для цього PoC довжина файлу обмежена
`UInt32.max` кадрами, оскільки один виклик `scheduleSegment` приймає такий лічильник.

Під час переривання аудіовиходу або сповіщення macOS про майбутній сон
RetroAmp зберігає останню доступну позицію та призупиняє поточний трек.
Натисніть «Відтворити», щоб продовжити. Після Stop застарілі сповіщення
не запускають відтворення. Перехід тестового рушія з вбудованого виходу на
HDMI та реакцію застосунку на локальне сповіщення про сон перевірено.
Фізичний сон і зміна системного виходу залишаються в плані ручної перевірки.

- [Apple — AVAudioPlayerNode](https://developer.apple.com/documentation/avfaudio/avaudioplayernode)
- [Apple — AVAudioEngineConfigurationChange](https://developer.apple.com/documentation/foundation/nsnotification/name-swift.struct/avaudioengineconfigurationchange)

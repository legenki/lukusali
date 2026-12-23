# App Store listing

Copy these into App Store Connect. Character limits are in brackets.

## Common fields

| Field | Value |
|---|---|
| Bundle ID | `app.lukusali.reader` (iOS and macOS, universal purchase) |
| SKU | `lukusali-reader` |
| Primary category | Books |
| Secondary category | Productivity |
| Price | Free |
| Age rating | 4+ (no objectionable content; the app opens files the user chooses). Answer "No" to "Unrestricted web access": Wikipedia and web lookups open in the browser. |
| Copyright | 2026 Andrei Legenki |
| Support URL | https://github.com/legenki/lukusali/issues |
| Marketing URL | https://github.com/legenki/lukusali |
| Privacy policy URL | https://github.com/legenki/lukusali/blob/main/docs/privacy.md |
| App privacy | Data not collected |
| Export compliance | Uses only exempt encryption (HTTPS); `ITSAppUsesNonExemptEncryption` is set to NO |

## English (U.S.)

**Name** [30]: Lukusali

**Subtitle** [30]: Reader for EPUB, PDF and DjVu

**Promotional text** [170]:
One reader for every book you own: EPUB, PDF, DjVu, FB2, MOBI and comics, with shelves, themes, highlights and read-aloud.

**Keywords** [100]:
ebook,epub,pdf,djvu,fb2,mobi,cbz,cbr,comics,reader,library,bookshelf,read aloud,highlight,notes

**Description** [4000]:

Lukusali is a calm, fast reader for the books you already have, on iPhone, iPad and Mac.

READ ANY FORMAT
• EPUB, PDF, FB2 and FB2.ZIP, MOBI, AZW3
• DjVu, with search in the text layer
• Comics: CBZ, CBR, CB7, CBT
• TXT, RTF, DOCX and HTML

YOUR LIBRARY, ORGANISED
• Grid and list views with real covers, authors and series
• Watched folders that are rescanned automatically
• Author and title taken from file names when a book has no metadata
• Favorites, recent books, authors and formats
• Search by title, author or tag

COMFORTABLE READING
• Page turns or scrolling, with smooth animations
• Day, Paper, Sepia, Dusk, Night and Black themes, a custom theme and a dimming control
• Font, size, line spacing, margins and hyphenation, with a comfortable line length on iPad and Mac
• Full-text search with results in context
• Contents, bookmarks, highlights in several colors, underlines and notes
• Dictionary and Wikipedia for selected words
• Pinch to zoom, and page cleanup for yellowed scans in DjVu, PDF and comics
• Auto-scroll and speed reading
• Read aloud with your choice of voice, a sleep timer, and export of a chapter to audio

YOUR LIBRARY
• Shelves for Continue Reading, Favorites, Not Started and Finished
• Sort, filter by state, format or tag, and switch between grid and list
• Today card: minutes and pages read this week, and the time left in a book
• Link your own devices with a code, see the latest books on each, and copy books between them over the local network

PRIVATE BY DESIGN
No accounts, no ads, no tracking. Your books and notes stay on your device.

Lukusali is open source under the GNU GPL. The source code is at github.com/legenki/lukusali.

**What's New** (version 1.0): First release.

## Русский

**Название** [30]: Lukusali

**Подзаголовок** [30]: Книги EPUB, PDF, DjVu, комиксы

**Текст для продвижения** [170]:
Одна читалка для всех ваших книг: EPUB, PDF, DjVu, FB2, MOBI и комиксы. Полки, темы, выделения и чтение вслух.

**Ключевые слова** [100]:
книги,читалка,epub,pdf,djvu,fb2,mobi,cbz,cbr,комиксы,библиотека,полка,чтение вслух,закладки

**Описание** [4000]:

Lukusali — спокойная и быстрая читалка для ваших книг на iPhone, iPad и Mac.

ЛЮБЫЕ ФОРМАТЫ
• EPUB, PDF, FB2 и FB2.ZIP, MOBI, AZW3
• DjVu с поиском по текстовому слою
• Комиксы: CBZ, CBR, CB7, CBT
• TXT, RTF, DOCX и HTML

УДОБНАЯ БИБЛИОТЕКА
• Сетка и список с настоящими обложками, авторами и сериями
• Отслеживаемые папки, которые сканируются автоматически
• Автор и название из имени файла, если в книге нет метаданных
• Избранное, недавние книги, авторы и форматы
• Поиск по названию, автору или тегу

КОМФОРТНОЕ ЧТЕНИЕ
• Перелистывание страниц или прокрутка с плавной анимацией
• Темы «День», «Бумага», «Сепия», «Сумерки», «Ночь», «Чёрная», своя тема и затемнение
• Шрифт, размер, межстрочный интервал, поля и переносы; удобная длина строки на iPad и Mac
• Полнотекстовый поиск с контекстом
• Оглавление, закладки, выделения разными цветами, подчёркивания и заметки
• Словарь и Википедия для выделенных слов
• Масштаб щипком и очистка пожелтевших страниц в DjVu, PDF и комиксах
• Автопрокрутка и скорочтение
• Чтение вслух с выбором голоса, таймером сна и экспортом главы в аудио

ВАША БИБЛИОТЕКА
• Полки «Читаю сейчас», «Избранное», «Не начато» и «Прочитано»
• Сортировка, фильтр по состоянию, формату и тегу, сетка или список
• Карточка «Сегодня»: минуты и страницы за неделю и сколько осталось до конца книги
• Связь своих устройств по коду: последние книги на каждом и копирование по локальной сети

КОНФИДЕНЦИАЛЬНОСТЬ
Без аккаунтов, рекламы и слежки. Книги и заметки остаются на вашем устройстве.

Lukusali — открытое приложение под лицензией GNU GPL. Исходный код: github.com/legenki/lukusali.

**Что нового** (версия 1.0): Первый выпуск.

## Notes for App Review

Use the text between the lines in [review-reply.md](review-reply.md), and attach the sample EPUB (Pride and Prejudice from Project Gutenberg). For macOS use [review-notes-mac.md](review-notes-mac.md).

## Screenshots

- iPhone 6.9" (1320 × 2868): `docs/appstore/iphone/` (library, highlights, appearance, search, speed reading, read aloud)
- iPad 13" (2752 × 2064): `docs/appstore/ipad/` (library, reading, appearance, search, dark library)
- Mac (1280 × 800): `docs/appstore/mac/` (library, reading, appearance, search)

Taken from build 2 with public-domain books only.

## Release steps

1. Xcode → Settings → Accounts: add the Apple ID of the paid developer account.
2. developer.apple.com → Certificates, Identifiers & Profiles → Identifiers: register the App ID `app.lukusali.reader` (Xcode can also create it during the first archive).
3. App Store Connect → Apps → New App: platforms iOS and macOS, name Lukusali, bundle ID `app.lukusali.reader`, SKU `lukusali-reader`. If the name is taken, try "Lukusali Reader".
4. Create an App Store Connect API key (Users and Access → Integrations, role App Manager), save it as `~/.appstoreconnect/private_keys/AuthKey_<key ID>.p8`, put `TEAM_ID`, `ASC_KEY_ID` and `ASC_ISSUER_ID` lines in `~/.appstoreconnect/lukusali.env` (chmod 600, never in the repository), then upload both builds with `scripts/appstore-upload.sh`. Raise `CURRENT_PROJECT_VERSION` in `project.yml` before every new upload.
5. Fill in the listing above for each platform, attach the screenshots, set App Privacy to "Data Not Collected", pick the uploaded builds and submit for review.

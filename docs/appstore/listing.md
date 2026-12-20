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
| Age rating | 4+ (no objectionable content; the app opens files the user chooses). Answer "Yes" to "Unrestricted web access" only if Apple asks about the OPDS catalogs and the in-app links; they open in the browser, so "No" is accurate. |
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
One reader for every book you own: EPUB, PDF, DjVu, FB2, MOBI and comics, with themes, highlights, read-aloud and free public-domain catalogs.

**Keywords** [100]:
ebook,epub,pdf,djvu,fb2,mobi,cbz,cbr,comics,reader,opds,gutenberg,library,read aloud,highlight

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
• Auto-scroll and speed reading
• Read aloud with your choice of voice, a sleep timer, and export of a chapter to audio

FREE BOOKS
• Browse OPDS catalogs: Project Gutenberg and Wikisource are ready to use
• Add your own catalogs; logins are kept in the Keychain
• Download books straight into your library

PRIVATE BY DESIGN
No accounts, no ads, no tracking. Your books and notes stay on your device.

Lukusali is open source under the GNU GPL. The source code is at github.com/legenki/lukusali.

**What's New** (version 1.0): First release.

## Русский

**Название** [30]: Lukusali

**Подзаголовок** [30]: Книги EPUB, PDF, DjVu, комиксы

**Текст для продвижения** [170]:
Одна читалка для всех ваших книг: EPUB, PDF, DjVu, FB2, MOBI и комиксы. Темы, выделения, чтение вслух и бесплатные каталоги книг.

**Ключевые слова** [100]:
книги,читалка,epub,pdf,djvu,fb2,mobi,cbz,cbr,комиксы,opds,библиотека,чтение вслух,закладки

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
• Автопрокрутка и скорочтение
• Чтение вслух с выбором голоса, таймером сна и экспортом главы в аудио

БЕСПЛАТНЫЕ КНИГИ
• Каталоги OPDS: Project Gutenberg и Wikisource уже подключены
• Добавляйте свои каталоги; логины хранятся в Связке ключей
• Скачивание книг прямо в библиотеку

КОНФИДЕНЦИАЛЬНОСТЬ
Без аккаунтов, рекламы и слежки. Книги и заметки остаются на вашем устройстве.

Lukusali — открытое приложение под лицензией GNU GPL. Исходный код: github.com/legenki/lukusali.

**Что нового** (версия 1.0): Первый выпуск.

## Notes for App Review

Lukusali is an ebook reader. It ships with no books; to try it, open Catalogs → Project Gutenberg, pick any book and tap Get, or import an EPUB/PDF from Files. Background audio is used for the Read Aloud feature, which keeps reading the book with the screen locked. The macOS build allows arbitrary network loads because user-added OPDS catalogs are often served over plain HTTP.

## Screenshots

- iPhone 6.9" (1320 × 2868): `docs/appstore/iphone/`
- iPad 13" (2752 × 2064): `docs/appstore/ipad/`
- Mac, 1440 × 900: `docs/appstore/mac/` (library, reading, appearance, night theme, catalogs)

## Release steps

1. Xcode → Settings → Accounts: add the Apple ID of the paid developer account.
2. developer.apple.com → Certificates, Identifiers & Profiles → Identifiers: register the App ID `app.lukusali.reader` (Xcode can also create it during the first archive).
3. App Store Connect → Apps → New App: platforms iOS and macOS, name Lukusali, bundle ID `app.lukusali.reader`, SKU `lukusali-reader`. If the name is taken, try "Lukusali Reader".
4. Create an App Store Connect API key (Users and Access → Integrations, role App Manager), save it as `~/.appstoreconnect/private_keys/AuthKey_<key ID>.p8`, put `TEAM_ID`, `ASC_KEY_ID` and `ASC_ISSUER_ID` lines in `~/.appstoreconnect/lukusali.env` (chmod 600, never in the repository), then upload both builds with `scripts/appstore-upload.sh`. Raise `CURRENT_PROJECT_VERSION` in `project.yml` before every new upload.
5. Fill in the listing above for each platform, attach the screenshots, set App Privacy to "Data Not Collected", pick the uploaded builds and submit for review.

# Notes for App Review, macOS

For macOS 1.0, build 3. The text between the lines goes into App Review Information → Notes (limit 4000 characters), with the same ZIP as for iOS.

---

This is build 3. The online book catalogs that build 1 offered have been removed.

1. SCREEN RECORDING
lukusali-recording.mp4 in the attached ZIP was captured on iPhone 16e. The iPhone and Mac apps share the same features; the Mac app shows them in windows. The app has no accounts, no user-generated content shared between users, and no paid content.

2. PURPOSE AND AUDIENCE
Lukusali is an ebook reader for people who already have their own book files. Such files come in many formats that usually need several apps. Lukusali opens them all in one library (EPUB, PDF, DjVu, FB2, MOBI, AZW3, comics, text documents), with reading themes, bookmarks, highlights, notes, search and read-aloud.

3. HOW TO USE IT
No login is needed. The app ships with no books, so a public-domain sample is attached: "Pride and Prejudice" (EPUB, Project Gutenberg).
- Unpack the attached ZIP to get pride-and-prejudice.epub.
- In Lukusali, choose File > Import Books… (Command-O) and pick the EPUB. Opening it from Finder also works.
- Click the book to read it in its own window. Turn pages with the arrow keys or Space. Click the middle of the page to show or hide the bar with contents and appearance. Search, bookmarks and Read Aloud are in the toolbar.
- Select text to highlight it or add a note. Highlights and bookmarks are listed under Notes in the sidebar.
- Devices in the sidebar (optional): copies books between the user's own devices on the local network. It needs two devices with Lukusali, linked after the user confirms that both show the same six-digit code. This is why the app asks for local network access.

NETWORK SERVER ENTITLEMENT
The app needs com.apple.security.network.server for the Devices feature. The Mac advertises a Bonjour service (_lukusali._tcp) and listens for incoming connections with NWListener (Network framework), so that the user's other device running Lukusali can link to it and copy books from it. Without the entitlement the Mac could not accept these connections. The app listens only while the user is linking a device, or when a device is already linked. To see it, open Devices in the sidebar and click Link Device: the Mac starts listening and appears under Devices in Lukusali on another device on the same network.

4. EXTERNAL SERVICES
The app has no server, analytics, advertising, payment processor, authentication provider or AI service. Dictionary, translation and speech use Apple's system features. If the user chooses to look up selected text, the app opens Wikipedia or a DuckDuckGo search in the browser.

5. REGIONAL DIFFERENCES
None. The app works the same way in all regions.

6. REGULATED INDUSTRY AND THIRD-PARTY MATERIAL
The app is not in a regulated industry. It includes no books and does not offer any for download; users open files they already have. The books in the screenshots and the attached sample are in the public domain. DjVu support uses the open-source DjVuLibre library under the GNU GPL, and Lukusali's own source code is published under the GNU GPL.

7. IN-APP PURCHASE
None. The app is free and has no purchases or subscriptions.

---

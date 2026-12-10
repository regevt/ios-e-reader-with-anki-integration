# iOS E-Reader with Anki Integration

A personal iPhone/iPad e-reader for DRM-free **EPUB** and **PDF** books and **CBZ** comics, built with SwiftUI and the
[Readium Swift Toolkit](https://github.com/readium/swift-toolkit) (3.11). It is made for reading in
a foreign language: translate any word or sentence, keep a list of saved words, and send them to
[Anki](https://apps.ankiweb.net) as flashcards. The app itself is called **EReader**.

## Features

- **Library**: a cover grid with title, author and reading progress, sorted by recently read, recently
  added, title or author. Search, filters and collections. Long-press a
  book to delete it.
- **Reader**: tap the left or right edge (or swipe, or use arrow keys) to turn pages, and tap the middle
  to show or hide the toolbars. Table of contents, a progress slider, and it remembers where you were
  in every book. Chapters always start on a new page. Right-to-left books (Hebrew) are supported.
- **Pages left**: a small line at the bottom of the page shows how many pages are left in the chapter
  (in the book, for PDFs and comics). It can be turned off in the Aa settings.
- **Comics (CBZ)**: page images shown full screen, with two pages side by side on an iPad or an
  iPhone held sideways, and a right-to-left (manga) reading direction per comic. Double-tap to
  zoom into a panel; double-tap again to zoom back out.
- **Bookmarks, highlights and notes**, plus **search inside the book**.
- **Dictionary**: Look Up on any selection uses the iOS dictionary.
- **Translation**: select text and tap Translate. Uses Apple's on-device Translation framework
  (English, Dutch and Hebrew are set up). The sheet shows the sentence the word came from.
- **Saved Words**: every translation is kept, with its sentence and book. Search the list, filter to
  words not yet in Anki, and send one, several or all new words to Anki at once.
- **Anki**: *Add to Anki* creates a note in **AnkiMobile** through its URL scheme, with the word,
  its translation and (optionally) the sentence with the word in bold. Deck, note type and which side
  shows the translation are set in the Aa settings.
- **Reading settings** (Aa button): Light, Sepia and Dark themes, text size, font (Iowan, Georgia,
  Palatino, Athelas, Seravek, Helvetica, OpenDyslexic, or the book's own), line spacing, justification,
  hyphenation, margins, and paged or scrolling mode. For PDFs, paged or continuous scrolling.

## Managing books from a computer

The app's **Documents folder is the library**. Any EPUB, PDF or CBZ file in it, including inside sub-folders,
shows up, and deleting a file removes the book. Files added while the app is open appear by
themselves.

| From | How |
|---|---|
| **Mac** | Connect the iPhone and select it in the Finder sidebar. In the **Files** tab, drag books onto **EReader**. You can drag them back out or delete them there too. |
| **Linux** (any browser) | In the app, tap **+ › Wi-Fi Transfer** and open the address it shows (e.g. `http://192.168.0.240:8080`). From that page you can upload, download and delete books. Keep the transfer screen open while you use it. |
| **Linux** (USB) | `sudo apt install ifuse libimobiledevice-utils` (or your distro's equivalent), then run `idevicepair pair`, `mkdir -p ~/ereader` and `ifuse --documents <bundle id> ~/ereader` (the app's Help screen shows its bundle id). Copy books in, then `fusermount -u ~/ereader`. |
| **Windows** | Use the Apple Devices app (or iTunes) **Files** section, or Wi-Fi Transfer. |
| **iPhone** | In the Files app, use *On My iPhone › EReader*. From Safari, Mail and other apps, use *Share › EReader*, or use **+ › Import from Files** in the app. |

The Wi-Fi page has no password, and anyone on the same network can reach it while the transfer
screen is open. It stops when you close that screen or leave the app.

## Building

1. Open `EReader.xcodeproj` in Xcode. The Readium packages download on first open.
2. **Simulator:** choose an iPhone simulator and press Run.
3. **Your iPhone:** signing comes from `Config/Signing.xcconfig`, which holds no personal values.
   Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (git-ignored) and set your
   `DEVELOPMENT_TEAM` (Team ID; a free Apple ID works) and a `BUNDLE_ID_PREFIX` of your own. The app's
   bundle id becomes `<prefix>.EReader`. On the phone, turn on *Settings › Privacy & Security ›
   Developer Mode*, then press Run. With a free Apple ID the app has to be re-installed every 7 days;
   with a paid developer account it lasts a year.

From the command line:

```bash
xcodebuild -project EReader.xcodeproj -scheme EReader -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData build
```

The signing values can also be passed on the command line instead of `Local.xcconfig`:
`xcodebuild … DEVELOPMENT_TEAM=<team id> BUNDLE_ID_PREFIX=<prefix> -allowProvisioningUpdates build`.

## Code layout

```
EReader/
  EReaderApp.swift            app entry; rescans on foreground, handles "Open in" and Anki callbacks
  Library/                    book model, library scanning, bookmarks/highlights, library screen
  Reader/                     Readium navigator, reader UI, settings, pages left, sheets
  Translation/                translation sheet, Anki URLs, saved words (vocabulary)
  Transfer/                   Wi-Fi transfer web server and screen
  Support/ReadiumService.swift publication opener (also forces chapters onto a new page)
Tools/make-icon.swift         generates the app icon
```

App data outside Documents (not visible in Finder): `Application Support/Library/metadata.json`
(cached titles and authors), `state.json` (reading positions) and `Covers/`.

## Not yet

- Read-aloud and iCloud sync.

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md): you may use, copy, change and share this code for any
**non-commercial** purpose. Commercial use is not allowed.

Third-party code keeps its own license: the Readium Swift Toolkit is BSD-3-Clause. Anki and
AnkiMobile are separate products and not part of this project.

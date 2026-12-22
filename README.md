# Ktav · כתב

**A free, native macOS word processor with full Hebrew (right-to-left) and English support.**
It opens and saves Microsoft Word `.docx` files, so you can write without a Microsoft 365
subscription and still exchange documents with Word users.

[עברית ← README.he.md](README.he.md)

---

## Install (on each Mac: Mac mini and MacBook Pro)

You need **macOS 13 Ventura or newer**. Building takes about two minutes the first time.

1. **Install Apple's free developer tools** (once per Mac). In **Terminal**, run:

   ```bash
   xcode-select --install
   ```

   Click *Install* in the window that appears and wait for it to finish. The full Xcode app is
   **not** needed.

2. **Put the `Ktav` folder somewhere on the Mac**, for example in your home folder, by unzipping
   `Ktav.zip`.

3. **Build and install** from Terminal:

   ```bash
   cd ~/Ktav
   ```

   ```bash
   ./scripts/build.sh --install
   ```

   Ktav is now in **Applications** and Launchpad.

Because you build it yourself, macOS doesn't show an "unidentified developer" warning.

**Try it:** open `Examples/Welcome to Ktav - ברוכים הבאים.docx`, a sample Hebrew/English document
with a table, a numbered list in Hebrew letters, and a header and page numbers.

**To open .docx files with Ktav by default:** in Finder, select any `.docx` file, press ⌘I, choose
*Ktav* under **Open with**, then click **Change All…**.

**Updating:** replace the folder with a newer copy and run `./scripts/build.sh --install` again.
**Uninstalling:** drag `/Applications/Ktav.app` to the Trash.

---

## Features

### Working with long documents

- **File → Template Gallery** previews each template. Select a card and press Return or double-click it to create the document.
- **References** groups the table of contents, footnotes, endnotes and notes sidebar. In narrower windows, **More Formatting** on Home keeps less common commands available.
- **File → New from Template** opens a new project report, meeting notes document or formal letter in the interface language.
- **View → Navigation Sidebar** lists Heading 1–3 paragraphs. Select an entry to jump to its text.
- **Insert → Insert or Update Table of Contents** builds one contents block above the current paragraph. Run the command again after editing to refresh titles and page numbers. The DOCX contains a Word TOC field with Ktav's calculated page numbers. Refresh it in Word if the layout changes.
- **Insert → Footnote / Endnote** places a † or ‡ after the selection. Open **View → Notes** and double-click a note to edit or delete it. DOCX stores native references and plain note bodies. Complex note formatting can change. If imported text no longer matches, Ktav puts unmatched markers at the end. Printing, PDF and other formats collect both kinds of notes at the end.
- **⇧⌘F** opens sidebar search. Filter by case or whole words, select a result to replace it, or replace all matches in one undoable edit. Searches use literal text. Replacements that would remove note markers, attachments or paragraph breaks are blocked.

### Editing and layout

**Writing and formatting**: fonts (Hebrew-capable fonts listed first), sizes, bold, italic,
underline, strikethrough, superscript and subscript, text and highlight colours, alignment,
indents, line spacing, styles (Normal, Title, Subtitle, Heading 1–3, Quote, Code), Clear
Formatting, Copy/Paste Style, bullets, numbering that renumbers itself, **Hebrew numbering
(א. ב. ג.)**, a ruler with tab stops, unlimited undo.

**Hebrew and right-to-left**
- Each paragraph flows right-to-left or left-to-right, and mixed Hebrew/English sentences reorder
  correctly. On a Mac set up for Hebrew (Hebrew among the system languages, or region Israel) new
  paragraphs start right-to-left, as in Hebrew Word. Settings also offers *Automatic*, where each
  paragraph follows its first letter, and *Left to Right*.
- RTL/LTR buttons on the ribbon, **⌃⌘→ / ⌃⌘←**, and **Ctrl + Right Shift / Ctrl + Left Shift**,
  the same keys Word uses on Windows.
- A full **Hebrew interface** with a mirrored layout (Settings ▸ Interface language), or follow
  the macOS language.
- Hebrew calendar dates (Insert ▸ Hebrew Date → *כ׳ בחשון ה׳תשפ״ז*).
- A niqqud palette, Hebrew punctuation (maqaf ־, geresh ׳, gershayim ״, ₪) and the invisible
  RLM/LRM marks that fix stray punctuation in mixed sentences.
- Hebrew page numbers such as "עמוד 3 מתוך 10".
- `.docx` files are written with Word's complex-script properties, so Hebrew keeps its font, size
  and bold in Microsoft Word.

**Pages**: Page Layout view with real pages, or Draft view. Paper size (A4, Letter, Legal, A5, A3,
Executive), orientation, margins (Word presets or custom), page breaks (⌘↩), headers, footers,
page numbers, a different first page, zoom (pinch, slider or Fit Width). Images are scaled to fit
the page automatically.

**Insert**: tables, images (insert, paste or drag-and-drop), links (⌘K), dates, special
characters, emoji.

**Review**: spell check (macOS dictionaries), find and replace with regular expressions, word
count with a Hebrew/English breakdown, read aloud.

**Files**: `.docx`, `.doc`, `.odt`, `.rtf`, `.rtfd`, `.html`, `.txt`, plus **Export as PDF**
(⇧⌘E) and printing. Autosave, version history (File ▸ Revert To), window tabs and dark mode
(the page itself stays white).

See [docs/WORD_FEATURE_RESEARCH.md](docs/WORD_FEATURE_RESEARCH.md) for the full comparison
with Microsoft Word.

## Reviewing a draft

Use the **Review** menu. **Track Changes** captures the current formatted body. **Review Changes** compares paragraph text and lets you accept or reject the whole session. Reject restores the body including formatting and images. Page settings and headers stay as they are. The document still saves current edits while tracking.

Select text to add a comment. Comments retain a quotation and can be resolved or reopened. **Show Quoted Text** locates a unique exact match. **Create Text Checkpoint** keeps a dated plain-text snapshot. Compare a checkpoint or another document with the current text. A minus marks an earlier paragraph and a plus marks a current paragraph. Large comparisons can show the entire changed region.

**Save Review Separately** before closing or reverting. The JSON file contains private comments and text snapshots, including earlier text you may have deleted. **Import Review** appends them to the current session. The live formatted rollback point lasts only until the session ends. Ktav does not embed this review data as Word revisions or comments.

## Keyboard shortcuts

| Action | Keys |
|---|---|
| Right-to-left paragraph | ⌃⌘→ or Ctrl + Right Shift |
| Left-to-right paragraph | ⌃⌘← or Ctrl + Left Shift |
| Bold / Italic / Underline | ⌘B / ⌘I / ⌘U |
| Strikethrough | ⇧⌘X |
| Align left / center / right | ⌘{ / ⌘\| / ⌘} |
| Increase / decrease indent | ⌘] / ⌘[ |
| Bigger / smaller text | ⌘+ (or ⌘=) / ⌘- |
| Normal, Heading 1, 2, 3 | ⌥⌘0, ⌥⌘1, ⌥⌘2, ⌥⌘3 |
| Bullets | ⌥⌘L |
| Page break / line break | ⌘↩ / ⇧↩ |
| Insert link | ⌘K |
| Find / Find and replace | ⌘F / ⌥⌘F |
| Show formatting marks | ⌘8 |
| Page Layout / Draft view | ⌥⌘P / ⌥⌘N |
| Zoom in / out / 100% | ⌘> / ⌘< / ⌘0 |
| Export as PDF / Print | ⇧⌘E / ⌘P |
| Show fonts / colours | ⌘T / ⇧⌘C |

## Good to know

- **Fonts from Windows** (David, Miriam, Narkisim, FrankRuehl, Gisha) aren't part of macOS. When a
  document uses one, macOS shows a similar font instead, and saving writes that font into the file.
  Fonts that ship with macOS and cover Hebrew include Arial, Times New Roman, Arial Hebrew, New
  Peninim MT, Raanana, Corsiva Hebrew and Tahoma. For more choice, install the free Hebrew fonts
  *David Libre*, *Frank Ruhl Libre*, *Heebo*, *Assistant*, *Rubik* or *Noto Sans/Serif Hebrew* from
  fonts.google.com: double-click the font file and choose *Install*.
- **Hebrew spell check** uses macOS. Check System Settings ▸ Keyboard ▸ Text Input ▸ Edit ▸
  Spelling, choose *Automatic by Language*, and make sure Hebrew is available there.
- **Smart quotes are off by default**, so `"` and `'` don't get replaced, which matters when you
  type ״ and ׳ substitutes. You can turn them on in Settings.
- **Existing documents are protected.** Opening a `.docx`, `.doc`, `.odt` or web page that
  another app created uses Apple's importer. It keeps text, fonts, colours, paragraph formatting and
  direction, lists, simple tables and images, and may lose comments, tracked changes, complex note formatting, text
  boxes, shapes and Word's own headers and footers. So the first time you edit such a file, Ktav
  asks before touching the original, the way TextEdit does, and lists features that may be lost:
  - **Duplicate** puts your edit into a copy and leaves the original unchanged.
  - **Cancel** undoes the edit.
  - **Overwrite** lets Ktav save over the original.

  DOCX and ODT archives are checked before import (256 MiB compressed, 128 MiB per entry, 512 MiB total expanded, 16,384 entries; encrypted and ZIP64 packages are not supported).

  All existing documents in these formats ask on the first edit after opening, even if Ktav saved them previously. The application name in a document is not proof of lossless import.
- **Headers, footers and page numbers you make in Ktav** are written into the `.docx` as real Word
  headers and footers, and Ktav's own settings travel inside the file too, so they come back when
  you open it on your other Mac or from an email.
- **Nested lists.** Select items below a parent and use Format → Increase Indent (⌘]) or
  Decrease Indent (⌘[). Each level has its own counter. Ktav supports up to nine DOCX levels
  for decimal, Hebrew and bullet lists. Compound labels such as 1.2.3, custom restart rules
  and mixed numbering formats may change on import.
- **Format → Styles → Save Character Style** stores the font, text color, highlight, underline and strikethrough in one of three slots on this Mac. Use **Apply Character Style** to reuse it. DOCX files carry the formatting as direct formatting.
- **Format → Position Image** places a selected inline image on its own paragraph aligned left, center or right. This works outside lists and tables. Floating images and text wrapping are unsupported.
- **Format → Edit Table → Delete Row / Delete Column** removes the current row or column including its contents. Undo with ⌘Z. The final row and column are protected.
- **Edit Table** in the Format menu adds a row below the current cell or a column after it.
  The **Table** tab appears when the cursor enters a cell. Tab moves forward and Shift-Tab
  moves back. Tab in the final cell of a simple table adds a row, which you can undo with ⌘Z.
  Widen Column and Narrow Column trade space with a neighbor. Distribute Columns Evenly
  resets widths. These commands work on rectangular tables without merged or nested cells.
  Ktav lays columns out left-to-right. Simple DOCX tables retain relative column widths when
  the imported grid matches. Exact dimensions and complex formatting can change.
- **Paragraph Options** in the Format menu adjusts spacing before and after paragraphs,
  line spacing, and first-line or hanging indents. Use the list indent commands for list levels.
- **DOCX hyperlinks.** Ktav restores HTTP, HTTPS and email targets when the paragraph and
  character offsets match the imported text. Field-based links, bookmarks and links across
  changed paragraph boundaries may lose their targets.

## Troubleshooting

- **`xcode-select: error: command line tools are already installed`**: that's fine, carry on with
  step 3.
- **The build stops with a compiler error**: copy the error lines from Terminal and send them to
  whoever is maintaining your copy (for example back to Claude). The fix is usually a one-line
  change. Then run `./scripts/build.sh --install` again.
- **"Permission denied" running the script**: run `chmod +x scripts/build.sh` once, or start it
  with `bash scripts/build.sh --install`.
- **Apple Silicon and Intel Macs**: the build matches the Mac it runs on. A single binary for both
  (`--universal`) needs the full Xcode app.

## For developers

```
Package.swift              Swift package (macOS 13+): KtavCore library, Ktav app, tests
Sources/KtavCore/          Platform-independent logic, unit-tested
  BidiDetector.swift         paragraph direction (UBA P2/P3), Hebrew/English run splitting
  DocxWriter.swift           Office Open XML writer (Hebrew complex-script aware)
  DocxNumbering.swift        native numbering and simple table grid metadata
  DocxInspector.swift        looks inside a .docx: last app, Ktav settings, features Ktav can't keep
  ZipWriter.swift            minimal ZIP container writer + CRC-32
  ZipReader.swift            defensive ZIP reader (stored + DEFLATE)
  DocModel.swift             format-neutral document model for the writer
  DocumentStats.swift        Hebrew-aware word/character counting
  HebrewNumerals.swift       gematria (א, ב … ט״ו, ה׳תשפ״ז)
  DateText.swift             Gregorian and Hebrew-calendar dates
  ListMarker.swift           bullet / 1. / א. list markers
  PageGeometry.swift         paper sizes, margins, units
  HeaderFooterSettings.swift headers, footers, page-number templates
  FontSubstitution.swift     Windows → macOS Hebrew font fallbacks
  StyleCatalog.swift         paragraph styles
  KtavSettings.swift         preferences
  HexColor.swift             sRGB ↔ "RRGGBB"
Sources/Ktav/              AppKit application
  KtavDocument.swift         NSDocument: open/save every format, protection of other apps' files, print, PDF
  PagedTextEngine.swift      multi-page layout (one text container per page, TextEdit-style pagination)
  AttachmentSizing.swift     keeps images small enough to fit on a page
  EditorTextView.swift       editing commands (direction, lists, styles, tables, images…)
  DocumentWindowController   window, zoom, view modes, page setup
  RibbonView / StatusBarView ribbon and status bar
  DocModelBuilder.swift      NSAttributedString → DocModel for the DOCX writer
  DocxListImport.swift       restores supported DOCX list markers and table grid widths
  MainMenu.swift             menu bar
  Panels/                    page setup, header & footer, table, special characters, settings
Resources/                 Info.plist, en/he localisations, app icon
scripts/build.sh           builds and installs Ktav.app
scripts/check_localization.py  verifies every UI string is translated
```

Run the unit and macOS editor round-trip tests with `swift test`. The DOCX output is validated against the ECMA-376 schemas
and rendered with LibreOffice during development. The app has been compiled against Apple's real
macOS 14.5 and 15.5 SDKs (Swift 5.10 and 6.1, Apple Silicon and Intel) without errors or warnings.

Microsoft and Word are trademarks of Microsoft Corporation. Ktav isn't affiliated with Microsoft.

# Ktav · כתב

**A free, native macOS word processor that looks and works like Microsoft Word, with full Hebrew
(right-to-left) and English support.** It opens, edits and saves Microsoft Word `.docx` files
faithfully, so you can write without a Microsoft 365 subscription and still exchange documents
with Word users.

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

## What's new in version 2

- **Looks like Word.** A Word-blue title bar with the Quick Access Toolbar (Save, Undo, Redo,
  Print), the document name and a search box; ribbon tabs **Home, Insert, Layout, References,
  Review, View** with Word's groups, big buttons, galleries and ScreenTips; contextual **Table** and
  **Header & Footer** tabs; a Word-style ruler; and a status bar with page, word and character
  counts, view buttons and a zoom slider. Settings ▸ Office theme switches between *Colorful* (blue) and
  *Light gray*. Dark mode is supported, and the page stays white.
- **Word documents open faithfully.** Ktav now reads .docx files itself instead of using Apple's
  importer. Kept: Word styles, real numbered and bulleted lists (multilevel, Hebrew numbering),
  tables (merged cells, column widths, shading, nested tables, right-to-left tables), headers
  and footers with page numbers ("Page 1 of 3", "עמוד 1 מתוך 3"), different first page,
  footnotes and endnotes, pictures, links, page breaks, section breaks, theme fonts and colours,
  and Hebrew complex-script fonts and sizes.
- **…and save back as real Word files.** Saved files use Word's own styles, numbering, headers,
  footers, fields and footnotes, and are checked against the official Office Open XML schemas.
- **The crash is fixed.** Editing and saving a document made by Word crashed in version 1. Now,
  if a document contains something Ktav can't keep (comments, tracked changes, text boxes,
  equations, shapes, charts or embedded objects), Ktav asks once before saving over the original
  (Duplicate / Cancel / Overwrite). Other Word documents are edited and saved normally.
- **Word's editing features**: Styles gallery, bullets and numbering libraries (Tab / Shift-Tab
  change the list level), Format Painter, Change Case, Grow/Shrink Font, highlight and font
  colour palettes, Paragraph dialog, line and paragraph spacing, a table-size picker, table
  rows/columns insert and delete, Tab to move between cells, and Blank Page.
- **Headers and footers in place**: double-click the top or bottom of a page (or Insert ▸
  Header / Footer) to edit them right on the page, and Insert ▸ Page Number to add page numbers.
- **A navigation sidebar** (View ▸ Navigation Sidebar): the document's headings, search and
  replace with a list of matches, and its notes, beside the pages.
- **References**: insert and edit footnotes and endnotes, and build a table of contents from your
  headings. Choosing *Table of Contents* again updates it.
- **Review**: comments, tracking and comparing changes, and text checkpoints (see *Good to know*).
- **Templates**: File ▸ Template Gallery has a project report, meeting notes and a formal letter.
- **Safer files**: damaged or oversized files are refused with a message instead of being opened
  halfway, and Ktav doesn't print or export a PDF if some of the text wouldn't fit on its pages.
- **A new icon.**

## Features

**Writing and formatting**: fonts (Hebrew-capable fonts listed first; each name shown in its own
font), sizes, bold, italic, underline, strikethrough, superscript and subscript, text and
highlight colours, Change Case, Clear All Formatting, Format Painter, alignment, indents, line and
paragraph spacing, the Paragraph dialog, Word's styles (Normal, No Spacing, Heading 1–3, Title,
Subtitle, Quote, Emphasis, Strong…), bullets and numbering (1. a. i., 1) a) , I. A., legal 1.1.1,
**Hebrew numbering א. ב. ג.**), three character styles of your own (Format ▸ Styles), a ruler with
indent markers and tab stops, unlimited undo.

**Hebrew and right-to-left**
- Each paragraph flows right-to-left or left-to-right, and mixed Hebrew/English sentences reorder
  correctly. On a Mac set up for Hebrew (Hebrew among the system languages, or region Israel) new
  paragraphs start right-to-left, as in Hebrew Word. Settings also offers *Automatic*, where each
  paragraph follows its first letter, and *Left to Right*.
- RTL/LTR buttons in the Paragraph group, **⌃⌘→ / ⌃⌘←**, and **Ctrl + Right Shift / Ctrl + Left
  Shift**, the same keys Word uses on Windows.
- A full **Hebrew interface** with a mirrored layout (Settings ▸ Interface language), or follow
  the macOS language.
- Hebrew calendar dates (Insert ▸ Date & Time ▸ Hebrew Date → *כ׳ בחשון ה׳תשפ״ז*).
- A niqqud palette, Hebrew punctuation (maqaf ־, geresh ׳, gershayim ״, ₪) and the invisible
  RLM/LRM marks that fix stray punctuation in mixed sentences.
- List markers sit on the right in right-to-left paragraphs; right-to-left tables keep their
  column order.
- `.docx` files are written with Word's complex-script properties, so Hebrew keeps its font, size
  and bold in Microsoft Word.

**Pages**: Print Layout with real pages, or Draft. Paper size, orientation, margins (Word presets
or custom), page breaks (⌘↩), blank pages, headers and footers edited in place, page numbers,
different first page, zoom (slider, pinch, One Page, Page Width).

**Insert**: tables (pick the size from a grid; widen, narrow or even out the columns), pictures
(placed left, center or right), links (⌘K), dates, symbols, niqqud, emoji, headers, footers and page
numbers.

**References**: table of contents, footnotes, endnotes and the notes list.

**Review**: spell check (macOS dictionaries), find and replace with regular expressions, the
title-bar search box, search and replace in the sidebar, word count with a Hebrew/English breakdown,
read aloud, comments, tracked changes (accept or reject them all together), checkpoints, and
comparing with a checkpoint or another document.

**Files**: `.docx`, `.doc`, `.odt`, `.rtf`, `.rtfd`, `.html`, `.txt`, plus **Export as PDF**
(⇧⌘E) and printing. Autosave, version history (File ▸ Revert To), window tabs and dark mode.

## Keyboard shortcuts

Version 2 uses Word for Mac's shortcuts where they differ from version 1.

| Action | Keys |
|---|---|
| Right-to-left paragraph | ⌃⌘→ or Ctrl + Right Shift |
| Left-to-right paragraph | ⌃⌘← or Ctrl + Left Shift |
| Bold / Italic / Underline / Strikethrough | ⌘B / ⌘I / ⌘U / ⇧⌘X |
| Align left / center / right / justify | ⌘L / ⌘E / ⌘R / ⌘J |
| Superscript / Subscript | ⇧⌘= / ⌘= |
| Grow / Shrink font | ⇧⌘> / ⇧⌘< |
| Font… / Paragraph… | ⌘D (or ⌘T) / ⌥⌘M |
| Normal, Heading 1, 2, 3 | ⇧⌘N, ⌥⌘1, ⌥⌘2, ⌥⌘3 |
| Bullets | ⌥⌘L |
| List level down / up (at the start of a list item) | Tab / Shift-Tab |
| Page break / line break | ⌘↩ / ⇧↩ |
| Insert link | ⌘K |
| Search box / Find and replace | ⌘F / ⌥⌘F |
| Search in the sidebar | ⇧⌘F |
| Show formatting marks | ⌘8 |
| Ruler / collapse the ribbon | ⌃⌘R / ⌥⌘R |
| Print Layout / Draft | ⌥⌘P / ⌥⌘N |
| Zoom in / out | ⌃⌘= / ⌃⌘- |
| Redo | ⇧⌘Z or ⌘Y |
| Export as PDF / Print | ⇧⌘E / ⌘P |

## Good to know

- **Fonts from Windows** (Calibri, Cambria, Aptos, David, Miriam, Narkisim, FrankRuehl, Gisha) aren't
  part of macOS. Ktav shows a similar font, but **saving keeps the original font name**, so the
  document still uses Calibri or David when it goes back to Word. Fonts that ship with macOS and
  cover Hebrew include Arial, Times New Roman, Arial Hebrew, New Peninim MT, Raanana, Corsiva Hebrew
  and Tahoma. For more choice, install the free Hebrew fonts *David Libre*, *Frank Ruhl Libre*,
  *Heebo*, *Assistant*, *Rubik* or *Noto Sans/Serif Hebrew* from fonts.google.com.
- **Hebrew spell check** uses macOS. Check System Settings ▸ Keyboard ▸ Text Input ▸ Edit ▸
  Spelling, choose *Automatic by Language*, and make sure Hebrew is available there.
- **Smart quotes are off by default**, so `"` and `'` don't get replaced, which matters when you
  type ״ and ׳ substitutes. You can turn them on in Settings.
- **Comments, tracked changes and checkpoints made in Ktav are not saved in the document**, so nothing
  private is sent along with it. They last until you close the document. To keep them, choose
  Review ▸ Save Review Separately…, and load that file again later. It contains your comments and
  earlier versions of the text.
- **What Ktav can't keep yet** when it saves a Word document: comments, tracked changes (insertions
  are accepted and deletions dropped), text boxes (their text becomes ordinary paragraphs),
  equations (kept as plain text), shapes, charts or SmartArt without a picture, and embedded
  objects such as Excel tables (kept as their picture). Ktav asks before saving over a document
  that has any of them. Fields such as cross-references or dates are shown as Word last updated
  them and still work in Word; Ktav can update a table of contents. Floating pictures are shown in line with the
  text, footnotes appear as numbered marks (the note text is in the sidebar and the tooltip, and is
  printed and exported after the document's text, not at the foot of each page), and a
  document with several page setups is shown with the last section's page size and headers;
  changing them also changes the earlier sections that were the same.
- **.doc, .odt and web pages** are still opened with Apple's importer, which drops headers,
  footers and more, so Ktav asks before overwriting them. Save them as .docx to keep everything.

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
Sources/KtavCore/          Platform-independent logic, unit-tested on Linux and macOS
  DocModel.swift             the document model shared by the reader, the writer and the app
  DocxReader*.swift          .docx reader (styles, numbering, tables, sections, headers, notes…)
  DocxWriter*.swift          .docx writer (Word styles, numbering, headers/footers, fields, notes)
  DocxInspector.swift        what a .docx contains that Ktav can't keep
  ListNumbering.swift        Word list numbering (1. a. i., א. ב., legal) and list libraries
  WordStyles.swift           Word's built-in styles
  ZipReader / ZipWriter / Inflate   ZIP container (+ a pure-Swift DEFLATE decoder)
  BidiDetector, HebrewNumerals, DateText, PageGeometry, FontSubstitution, KtavSettings…
Sources/Ktav/               AppKit application
  KtavDocument.swift         NSDocument: open/save every format, data safety, print, PDF
  DocxImport.swift           DocModel → editor text      DocModelBuilder.swift  editor text → DocModel
  AttributeMapping.swift     model ⇄ AppKit formatting   DocumentAttributes.swift  Ktav's text attributes
  EditorTextView*.swift      editing commands (lists, styles, tables, formatting, clipboard…)
  KtavLayoutManager.swift    draws list markers         PagedTextEngine.swift  pages, headers/footers
  HeaderFooterContent / HeaderFooterEditor   rich headers and footers, in-place editing
  DocumentWindowController   window, chrome, zoom       TitleBar / Ribbon* / RulerView / StatusBarView / WordTheme
  NavigationSidebar / DocumentSearch   headings, search and replace, notes beside the pages
  DocumentNotes / DocumentOutline      footnotes and endnotes; headings and table of contents
  Review.swift               comments, tracked changes, checkpoints, comparison
  DocumentTemplates / TemplateGallery / SavedCharacterStyles / ImagePositioning
  PageTextContainer.swift    keeps table rows from being cut off at a page's end
  MainMenu.swift             menu bar                   Panels/  page setup, paragraph, header & footer, table, settings
Resources/                 Info.plist, en/he localisations, app icon (dev/icon/make_icon.py draws it)
docs/ARCHITECTURE.md       data flow, editor attributes, the ribbon/editor action contract
```

Run the unit tests with `swift test`. Saved .docx files are validated against the ECMA-376
schemas and rendered with LibreOffice during development, and the app is compiled against
Apple's macOS 14.5 and 15.5 SDKs (Swift 5.10 and 6.1, Apple Silicon and Intel).

Microsoft and Word are trademarks of Microsoft Corporation. Ktav isn't affiliated with Microsoft.

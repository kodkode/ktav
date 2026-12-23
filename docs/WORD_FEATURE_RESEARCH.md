# Microsoft Word: feature research and the Ktav parity matrix

This document shaped what Ktav builds. It covers what Microsoft Word offers, what matters most for
Hebrew and English users on a Mac, and what Ktav does (or deliberately does not do).

Legend: ✅ supported · 🟡 partial / simpler than Word · ❌ not supported (out of scope)

---

## 1. How Word is organised

Word (Microsoft 365, Word 2021/2024, Word for Mac 16.x) groups its functionality into ribbon tabs:

| Word tab | Purpose | Ktav equivalent |
|---|---|---|
| **File** (Backstage) | New, open, save, export, print, share, version history | File menu (+ macOS Versions) |
| **Home** | Clipboard, font, paragraph, styles, find/replace | **Home** tab: Clipboard (Paste, Cut, Copy, Format Painter), Font, Paragraph, Styles gallery, Editing |
| **Insert** | Pages, tables, pictures, shapes, links, header/footer, symbols, equations | **Insert** tab: Blank Page, Page Break, Table grid, Pictures, Link, Header/Footer/Page Number, Date & Time, Symbol |
| **Draw** | Ink and pen tools | ❌ |
| **Design** | Themes, document formatting sets, watermark, page colour, page borders | ❌ (styles only) |
| **Layout** | Margins, orientation, size, columns, breaks, line numbers, hyphenation, indent/spacing | **Layout** tab: Margins, Orientation, Size, Breaks, Indent and Spacing fields, Direction |
| **References** | TOC, footnotes, citations, captions, index, table of authorities | **References** tab: contents, footnotes, endnotes, notes list |
| **Mailings** | Envelopes, labels, mail merge | ❌ |
| **Review** | Spelling, thesaurus, word count, translate, comments, track changes, compare, protect | **Review** tab: spelling, word count, read aloud, comments, tracked changes, checkpoints, compare |
| **View** | Read mode, print layout, web layout, outline, draft, ruler, gridlines, navigation pane, zoom, split, macros | **View** tab: Print Layout / Draft, ruler, formatting marks, navigation sidebar, zoom (100%, One Page, Page Width) |
| Contextual tabs | Table Design / Layout, Header & Footer | **Table** and **Header & Footer** tabs appear when needed |

## 2. Core editing and formatting

| Feature | Word | Ktav | Notes |
|---|---|---|---|
| Fonts, sizes, bold/italic/underline/strikethrough | ✅ | ✅ | Hebrew-capable fonts are listed first |
| Superscript / subscript | ✅ | ✅ | |
| Text colour, highlight colour | ✅ | ✅ | Highlight saved as cell shading in .docx |
| Paragraph alignment (left/center/right/justify) | ✅ | ✅ | |
| Indents, first-line/hanging indent, tab stops | ✅ | ✅ | Ruler with draggable markers |
| Line & paragraph spacing | ✅ | ✅ | 1.0 / 1.15 / 1.5 / 2.0 / 2.5 / 3.0 + Spacing panel |
| Paragraph and character styles | ✅ | ✅ | Styles gallery with live previews; a Word document's own styles are kept and saved back |
| Creating/modifying styles, style sets | ✅ | 🟡 | Styles from Word documents are kept; Ktav can't edit style definitions yet |
| Format Painter | ✅ | ✅ | Single click: once; double click: stays on; Esc ends |
| Clear formatting | ✅ | ✅ | |
| Bulleted & numbered lists | ✅ | ✅ | Real Word numbering (numbering.xml); Bullet and Numbering libraries; automatic renumbering; Restart/Continue Numbering |
| Multilevel lists | ✅ | ✅ | 9 levels; Tab / Shift-Tab and Increase/Decrease Indent change the level; legal 1.1.1 numbering |
| Find & Replace (incl. regex/wildcards) | ✅ | ✅ | macOS find bar: case, whole word, regular expressions |
| Undo/redo | ✅ | ✅ | Unlimited |
| Autocorrect / text replacement | ✅ | ✅ | macOS text replacements |
| Spelling and grammar | ✅ | ✅ | macOS spell checker; Hebrew if installed in macOS |
| Thesaurus, Editor, Copilot (AI) | ✅ | ❌ | |
| Read aloud | ✅ | ✅ | macOS speech |
| Dictation | ✅ | ✅ | macOS dictation (Edit ▸ Start Dictation) |
| Word count | ✅ | ✅ | Plus a Hebrew vs. English word breakdown |

## 3. Pages and layout

| Feature | Word | Ktav | Notes |
|---|---|---|---|
| Print Layout (real pages) | ✅ | ✅ | Pages with margins, shadows, headers/footers |
| Draft view | ✅ | ✅ | |
| Paper size / orientation / margins | ✅ | ✅ | A4, Letter, Legal, A5, A3, Executive; Word margin presets |
| Page breaks | ✅ | ✅ | ⌘↩ |
| Section breaks, per-section layout | ✅ | 🟡 | Each section's page setup, headers, numbering and columns are kept when saving; Ktav shows every page with the last section's size |
| Columns | ✅ | 🟡 | Kept when saving; shown as one column |
| Headers & footers | ✅ | ✅ | Rich content (formatting, tables, pictures), edited in place by double-clicking the page margin |
| Page numbers (incl. "Page X of Y") | ✅ | ✅ | Exported as Word PAGE/NUMPAGES fields; Hebrew formats ("עמוד 1 מתוך 3") |
| Different first page | ✅ | ✅ | |
| Odd/even headers | ✅ | ✅ | Read, shown and saved |
| Line numbers, hyphenation, watermarks, page borders | ✅ | ❌ | |
| Zoom | ✅ | ✅ | Pinch, ⌃⌘= / ⌃⌘-, status-bar slider, One Page, Page Width |

## 4. Insert

| Feature | Word | Ktav | Notes |
|---|---|---|---|
| Tables | ✅ | ✅ | Size picker grid; insert/delete rows and columns; Tab between cells; merged cells, column widths, shading, borders, row heights and nested tables from Word; no formulas, sorting or table-style editing |
| Pictures | ✅ | ✅ | Insert, paste, drag and drop; scaled to page width |
| Hyperlinks | ✅ | ✅ | ⌘K |
| Date | ✅ | ✅ | Gregorian date and **Hebrew calendar date** (e.g. כ׳ בחשון ה׳תשפ״ז) |
| Symbols | ✅ | ✅ | Niqqud palette, Hebrew punctuation, RLM/LRM marks, plus the macOS emoji & symbols viewer |
| Shapes, SmartArt, charts, text boxes, WordArt | ✅ | ❌ | |
| Equations | ✅ | ❌ | |
| Footnotes / endnotes | ✅ | 🟡 | Insert, edit and delete; numbered automatically; listed in the sidebar; printed after the document's text, not at the foot of each page |
| Table of contents | ✅ | 🟡 | Built from the headings or updated on command, with links, dot leaders and page numbers; saved as a Word TOC field |
| Comments, track changes, compare | ✅ | 🟡 | For the current session, or saved in a separate review file; accept or reject all together. Not written into the document. Word's own are not kept: Ktav asks before saving over a document that has them |
| Mail merge, macros (VBA), add-ins | ✅ | ❌ | |
| Real-time co-authoring / OneDrive | ✅ | ❌ | Files can live in iCloud Drive/Dropbox like any file |

## 5. Hebrew and right-to-left: what Word does, and how Ktav matches it

Word's RTL support has several parts, all of them needed to write Hebrew comfortably.

| Word behaviour | Ktav |
|---|---|
| **Paragraph direction** (the ¶→ / ←¶ buttons) sets the base direction of each paragraph: alignment, indentation side, list-marker side and punctuation placement | ✅ Toolbar buttons, Format ▸ Text Direction, ⌃⌘→ / ⌃⌘← |
| **Ctrl + Right Shift / Ctrl + Left Shift** switch the paragraph to RTL/LTR (Windows) | ✅ Same keys, can be turned off in Settings |
| Word's default direction follows the editing language; Hebrew Word starts RTL | ✅ New paragraphs start RTL on a Mac set up for Hebrew (Hebrew among the system languages, or region Israel); Settings also offers "Automatic (by first letter)" and "Left to Right" |
| Mixed Hebrew/English text is reordered by the Unicode Bidirectional Algorithm | ✅ Native macOS text engine (the same one Pages and TextEdit use) |
| **Complex-script formatting** (`w:cs` fonts, `w:szCs`, `w:bCs`, `w:iCs`, `w:rtl`) so Hebrew runs keep their font, size and bold when opened in Word | ✅ Ktav's own DOCX writer emits all of them, splitting runs into Hebrew/English segments the way Word does |
| `<w:bidi/>` on paragraphs, logical `jc` / `ind` values | ✅ |
| RTL table column order (`bidiVisual`) | ✅ Right-to-left tables are shown mirrored and saved with `bidiVisual`; tables inserted in a Hebrew paragraph are right-to-left |
| Section direction (`<w:bidi/>` in `sectPr`) | ✅ Set automatically when most of the document is Hebrew |
| **Hebrew list numbering** (א. ב. ג.) | ✅ Toolbar button "א." and Format ▸ Lists |
| Hebrew page-number formats | ✅ "עמוד {page} מתוך {pages}", "- {page} -" … |
| Hebrew fonts (David, Miriam, Narkisim, FrankRuehl, Gisha …) | 🟡 Those are Windows fonts. macOS substitutes a similar font when a document uses one. Ktav lists the fonts that cover Hebrew first, and its own defaults fall back from Windows names to the closest installed font. Install the free Google fonts David Libre, Frank Ruhl Libre, Heebo, Assistant, Rubik or Noto Hebrew for more choice |
| Hebrew calendar dates | ✅ Insert ▸ Hebrew Date |
| Niqqud entry | ✅ Niqqud palette (and the macOS Hebrew – QWERTY / Hebrew keyboards) |
| Hebrew spell check | 🟡 Uses the macOS spell checker (System Settings ▸ Keyboard ▸ Text Input ▸ Spelling) |
| Hebrew user interface | ✅ Complete Hebrew UI with a mirrored (right-to-left) window layout |

## 6. File formats

| Format | Word | Ktav read | Ktav write |
|---|---|---|---|
| .docx | native | ✅ **Ktav's own reader**: styles and theme fonts/colours, numbering, tables, sections, headers/footers, fields, footnotes, pictures (cropping, floating placement kept), bookmarks, hidden text, Hebrew complex-script fonts | ✅ **Ktav's own writer**: the same features as Word markup. Validated against the ECMA-376 schemas |
| .doc (Word 97–2004) | ✅ | ✅ | ✅ (basic) |
| .odt | ✅ | ✅ | ✅ (basic) |
| .rtf / .rtfd | ✅ | ✅ | ✅ |
| .html | ✅ | ✅ | ✅ |
| .txt | ✅ | ✅ (UTF-8; other encodings via macOS detection) | ✅ UTF-8 |
| .pdf | export | — | ✅ Export as PDF (vector text, selectable) |

**Reading .docx limits:** Ktav reads .docx files with its own reader (version 2). What it can't
keep: comments, tracked changes (insertions are accepted, deletions dropped), text boxes (their
text becomes ordinary paragraphs), equations (kept as plain text), and shapes, charts or SmartArt
without a picture. Before saving over a document that contains any of these, Ktav asks once
(Duplicate / Cancel / Overwrite) and names what would be lost. Everything else is saved back as
Word markup. .doc, .odt and HTML files still go through Apple's importer, which is lossier, so Ktav
asks before overwriting those too.

## 7. Why not reimplement everything?

Word is the product of 40 years and thousands of engineers. Ktav aims at what people use every day:
writing, formatting, Hebrew + English, pages, headers and page numbers, tables, images, printing and
PDF, and exchanging .docx files with Word users. It builds on Apple's mature text system (the same
engine as Pages and TextEdit) instead of reinventing it, which keeps it fast and native.

## 8. Other free ways to avoid the subscription

These are useful to know when Ktav doesn't cover a need (for example mail merge or track changes):

- **Apple Pages**: free on every Mac, with good Hebrew RTL support. It opens and exports .docx.
- **LibreOffice Writer**: free and open source, with very good .docx fidelity, track changes and RTL support.
- **Word for the web** (office.com): free with a Microsoft account; covers most editing features in a browser.
- **Google Docs**: free, with RTL support and .docx import/export.

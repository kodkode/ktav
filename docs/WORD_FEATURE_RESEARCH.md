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
| **Home** | Clipboard, font, paragraph, styles, find/replace | **Home** ribbon tab + Format menu |
| **Insert** | Pages, tables, pictures, shapes, links, header/footer, symbols, equations | **Insert** ribbon tab |
| **Draw** | Ink and pen tools | ❌ |
| **Design** | Themes, document formatting sets, watermark, page colour, page borders | ❌ (styles only) |
| **Layout** | Margins, orientation, size, columns, breaks, line numbers, hyphenation, indent/spacing | **Layout** ribbon tab |
| **References** | TOC, footnotes, citations, captions, index, table of authorities | Insert menu for contents, footnotes and endnotes |
| **Mailings** | Envelopes, labels, mail merge | ❌ |
| **Review** | Spelling, thesaurus, word count, translate, comments, track changes, compare, protect | **Review** tab: spelling, word count, find/replace, read aloud |
| **View** | Read mode, print layout, web layout, outline, draft, ruler, gridlines, navigation pane, zoom, split, macros | Page Layout / Draft, zoom, ruler, formatting marks and navigation sidebar |

## 2. Core editing and formatting

| Feature | Word | Ktav | Notes |
|---|---|---|---|
| Fonts, sizes, bold/italic/underline/strikethrough | ✅ | ✅ | Hebrew-capable fonts are listed first |
| Superscript / subscript | ✅ | ✅ | |
| Text colour, highlight colour | ✅ | ✅ | Highlight saved as cell shading in .docx |
| Paragraph alignment (left/center/right/justify) | ✅ | ✅ | |
| Indents, first-line/hanging indent, tab stops | ✅ | ✅ | Ruler with draggable markers |
| Line & paragraph spacing | ✅ | ✅ | 1.0 / 1.15 / 1.5 / 2.0 / 2.5 / 3.0 + Paragraph Options for custom spacing and first-line or hanging indents |
| Paragraph styles (Normal, Title, Heading 1–3, Quote …) | ✅ | ✅ | Headings export as real Word heading styles (navigation pane works in Word) |
| Custom/modified styles, style sets | ✅ | ❌ | |
| Format Painter | ✅ | 🟡 | Copy/Paste Style (⌥⌘C / ⌥⌘V) and Copy/Paste Paragraph Format |
| Clear formatting | ✅ | ✅ | |
| Bulleted & numbered lists | ✅ | ✅ | Return continues the list and renumbers items below; native decimal, Hebrew and bullet numbering in DOCX |
| Multilevel lists | ✅ | 🟡 | Increase/Decrease Indent supports nine levels with individual counters. Compound labels and custom restart rules are limited |
| Find & Replace (incl. regex/wildcards) | ✅ | ✅ | macOS find bar plus literal sidebar results with case and whole-word filters |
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
| Section breaks, per-section layout | ✅ | ❌ | |
| Columns | ✅ | ❌ | |
| Headers & footers | ✅ | ✅ | Left/center/right text; exported as real Word headers/footers |
| Page numbers (incl. "Page X of Y") | ✅ | ✅ | Exported as Word PAGE/NUMPAGES fields; Hebrew formats ("עמוד 1 מתוך 3") |
| Different first page | ✅ | ✅ | |
| Odd/even headers | ✅ | ❌ | |
| Line numbers, hyphenation, watermarks, page borders | ✅ | ❌ | |
| Zoom | ✅ | ✅ | Pinch, ⌥⌘= / ⌥⌘-, slider, Fit Width |

## 4. Insert

| Feature | Word | Ktav | Notes |
|---|---|---|---|
| Tables | ✅ | 🟡 | Insert rows and columns, resize or distribute widths for unmerged rectangular tables. No formulas, sorting or table styles |
| Pictures | ✅ | ✅ | Insert, paste, drag and drop; scaled to page width |
| Hyperlinks | ✅ | 🟡 | ⌘K. HTTP, HTTPS and mailto targets restored on exact DOCX text matches. Field links and bookmarks remain limited |
| Date | ✅ | ✅ | Gregorian date and **Hebrew calendar date** (e.g. כ׳ בחשון ה׳תשפ״ז) |
| Symbols | ✅ | ✅ | Niqqud palette, Hebrew punctuation, RLM/LRM marks, plus the macOS emoji & symbols viewer |
| Shapes, SmartArt, charts, text boxes, WordArt | ✅ | ❌ | |
| Equations | ✅ | ❌ | |
| Footnotes / endnotes | ✅ | 🟡 | Native DOCX references with plain note text. Sidebar editing and grouped notes at the end of print and PDF output. |
| Table of contents | ✅ | 🟡 | Generate or refresh from Heading 1–3. Word TOC field with cached entries in DOCX. |
| Comments, track changes, compare | ✅ | ❌ | |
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
| RTL table column order (`bidiVisual`) | 🟡 Ktav lays table columns out left-to-right (AppKit tables are not mirrored); .docx is written without `bidiVisual` |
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
| .docx | native | ✅ (Apple's importer) | ✅ **Ktav's own writer**: Hebrew complex-script properties, headers, footers, page-number fields, page size and margins, images, tables, hyperlinks, heading styles. Validated against the ECMA-376 schemas |
| .doc (Word 97–2004) | ✅ | ✅ | ✅ (basic) |
| .odt | ✅ | ✅ | ✅ (basic) |
| .rtf / .rtfd | ✅ | ✅ | ✅ |
| .html | ✅ | ✅ | ✅ |
| .txt | ✅ | ✅ (UTF-8; other encodings via macOS detection) | ✅ UTF-8 |
| .pdf | export | — | ✅ Export as PDF (vector text, selectable) |

**Reading .docx limits:** Apple's importer keeps text, fonts, colours, paragraph formatting and
direction, lists, simple tables and images. It drops Word's headers/footers, comments, tracked
changes, text boxes, shapes and section layouts. Ktav separately reads basic DOCX notes and heading styles.

Ktav protects files that other apps made. Before importing a .docx, it looks inside the file: it
checks which app saved it last, and whether it has comments, tracked changes, footnotes, fields and
so on. The first edit of such a file triggers TextEdit's "modify the document in place?" choice
(Duplicate / Cancel / Overwrite), which names what would be lost. Headers and footers created *in
Ktav* are written as real Word headers and footers, and Ktav's own settings are stored inside the
.docx (a custom document property). They survive email and iCloud, and Word keeps them when it
re-saves the file.

## 7. Why not reimplement everything?

Word is the product of 40 years and thousands of engineers. Ktav aims at what people use every day:
writing, formatting, Hebrew + English, pages, headers and page numbers, tables, images, printing and
PDF, and exchanging .docx files with Word users. It builds on Apple's mature text system (the same
engine as Pages and TextEdit) instead of reinventing it, which keeps it small (~5k lines), fast and
native.

## 8. Other free ways to avoid the subscription

These are useful to know when Ktav doesn't cover a need (for example mail merge or track changes):

- **Apple Pages**: free on every Mac, with good Hebrew RTL support. It opens and exports .docx.
- **LibreOffice Writer**: free and open source, with very good .docx fidelity, track changes and RTL support.
- **Word for the web** (office.com): free with a Microsoft account; covers most editing features in a browser.
- **Google Docs**: free, with RTL support and .docx import/export.

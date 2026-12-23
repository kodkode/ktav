# Ktav architecture (v2: Word fidelity)

## Data flow

```
.docx ──DocxReader──▶ DocModel ──DocxImport──▶ NSTextStorage (+ custom attributes) ──▶ editor
                                                           │
.docx ◀──DocxWriter── DocModel ◀──DocModelBuilder──────────┘
```

* `KtavCore` (Foundation only, unit-tested on Linux): `DocModel`, `DocxReader`, `DocxWriter`,
  `ListNumbering`, `WordStyles`, ZIP, BiDi, Hebrew numerals. Opening a .docx unzips it once:
  `KtavDocument.read` makes one `ZipReader` and runs `DocxInspector.inspect(zip:)` and
  `DocxReader().read(zip:)` side by side (the `Data` entry points remain).
* `Ktav` (AppKit): the editor. `AttributeMapping` is the single place that converts paragraph and
  run formatting between the model and AppKit attributes, in both directions.

## Editor text model (NSTextStorage)

Standard AppKit attributes (`.font`, `.paragraphStyle`, `.foregroundColor`, `.underlineStyle`,
`.strikethroughStyle`, `.backgroundColor` = highlight, `.superscript`, `.kern`, `.link`,
`.attachment`, NSTextTable blocks) plus Ktav attributes declared in `DocumentAttributes.swift`:

| Key | Value | Level | Meaning |
|---|---|---|---|
| `.ktavStyle` | `String` | paragraph | paragraph style id (`DocStyle.id`) |
| `.ktavCharacterStyle` | `String` | character | character style id |
| `.ktavList` | `KtavListAttribute` | paragraph | list membership (definition + level). The marker is **not** in the text; `KtavLayoutManager` draws it |
| `.ktavParagraphExtras` | `KtavParagraphExtras` | paragraph | keepWithNext, pageBreakBefore, contextualSpacing, shading, section break + the section's full properties (`DocSection`, opaque), paragraph-mark run, borders (`DocBorders`, as in the file), bookmarks, the file's position of tab stops pulled in to the margin, a list paragraph's own first-line indent, negative indents (shown as 0). Immutable: change one property with `with(…)` (every property) / `withoutBreaks()` / `updating(_:contextualSpacing:)` so the others are kept, never with the plain initializer. Replacing a paragraph's formatting (style, Clear Formatting, format painter) uses `restyled(_:keeping:)`: the section break, its section and the bookmarks stay the paragraph's own |
| `.ktavRunExtras` | `KtavRunExtras` | character | caps, small caps, double strike, nominal size of super/subscript text, hidden text, complex-script font/size, character shading. Change properties with `with(…)` / `withNominalSize(_:)` so the others are kept |
| `.ktavField` | `String` | character | computed field (headers, footers): "PAGE", "NUMPAGES" or "SECTIONPAGES", optionally "\|" + `DocNumberFormat.rawValue` for the field's own format ("PAGE\|upperRoman", "PAGE\|hebrew1"). Without a format PAGE uses `HeaderFooterOptions.pageNumberFormat`. `HeaderFooterFields.encode/decode/value` |
| `.ktavFontAlias` | `KtavFontAlias` | character | the file's font family when a substitute is shown |
| `.ktavNote` | `KtavNoteAttribute` | character | footnote/endnote reference mark |
| `.ktavAnchor` | `String` | character | internal link target (bookmark); clicking it selects the paragraph whose extras hold the bookmark (`PagedTextEngine.revealBookmark`) |
| `.ktavImageInfo` | `KtavImageInfo` | character (attachment) | alt text, crop, floating anchor, rotation and flips of a Word picture, valid only for its `attachment` (weak); the attachment's file wrapper keeps the uncropped bytes, its cell shows the cropped part (unrotated). A picture shown smaller to fit the page is saved at its size in the file (`AttachmentSizing.fileSize(of:)`) |
| `.ktavComplexField` | `KtavComplexFieldAttribute` | character | the shown result of a Word field Ktav doesn't compute (TOC, REF, PAGEREF, SEQ, DATE, MERGEFIELD…): id + instruction (`DocRun.complexField`); consecutive characters with an equal attribute are one field, possibly over several paragraphs. Typing inside the result keeps it; the typing-attribute hooks (`HeaderFooterFields.typingAttributes(_:in:)`) drop it right after the field's end |

Paragraph-level attributes are read at the paragraph's first character and set on the whole
paragraph range including its paragraph break.

Other conventions:
* Page break = U+000C followed by a paragraph break ("\f\n"); a bare U+000C breaks the page too.
* Line break = U+2028. Tab = U+0009.
* Lists: `headIndent` = text start; `firstLineHeadIndent == headIndent` (marker drawn in the
  hanging area `[headIndent − level.hanging, headIndent)`, mirrored in RTL paragraphs).
* Superscript/subscript: `.superscript` = ±1, font shown at 65 %, `KtavRunExtras.scriptNominalSize`
  keeps the real size. Use `toggleSuperscript:`/`toggleSubscript:`, not NSTextView's `superscript:`.
* Styles: `KtavDocument.styles: [DocStyle]` (resolved). Applying a paragraph style sets
  `.ktavStyle`, the style's paragraph formatting (keeping the paragraph's direction) and its run
  formatting on the paragraph's text.
* Paragraph borders and shading: a `KtavParagraphBlock` (plain `NSTextBlock` subclass) in
  `NSParagraphStyle.textBlocks`, after any table-cell blocks (`[cell, box]`). Consecutive
  paragraphs with the same borders share one block (one box); with a `between` border each gets
  its own and the line between is the upper block's bottom. Saving uses the extras' borders
  (the block's `docBorders` as fallback). `KtavParagraphBlock.textBlocks(_:for:)` /
  `textBlocks(_:extras:isRTL:)` make the blocks for a paragraph whose formatting is applied anew
  (cells kept, box replaced); `KtavParagraphBlock.Joiner` gives consecutive paragraphs one box
  (the importer, paragraph styles, Clear Formatting and the format painter use it).
  `cells(of:)` / `box(in:)` split a paragraph's blocks. Find table cells with
  `textBlocks.last { $0 is NSTextTableBlock }`, never `textBlocks.last`. A table is never put
  inside a box (Insert Table nests only in cells). A box whose start and end borders differ is
  redrawn when the paragraph's direction changes.
* Copy/paste: text copied from inside one table cell loses that cell's blocks (plain
  paragraphs, as in Word); whole paragraphs pasted into a cell get the cell's blocks first.
* Tables: borders are the cells' edge widths/colours (Word's table/inside/cell borders resolved
  per edge); saving writes what the edges show (the file's borders while they still match, a
  grid after Borders on, none after Borders off). Row heights = the cells'
  `.minimumHeight` (`KtavTextTable.exactRowHeights` marks exact ones). `KtavTextTable` keeps the
  file's borders, line styles, (for narrowed tables) column widths, a floating table's position
  (`positionXML`, shown in line) and the rows that can't split (`cantSplitRows`, row indexes that
  follow inserted/deleted rows); `KtavTextTable.blankTable` copies them.
* Tab stops: a Word leader is the `NSTextTab` option `NSTextTab.OptionKey("KtavTabLeader")` =
  `DocTabStop.Leader.rawValue` ("dot", "hyphen", "underscore"; absent = none), drawn by
  `KtavLayoutManager`.
* Hidden text and all caps: `PagedTextEngine`'s glyph generation (`GlyphTransforms`; headers and
  footers via `AuxiliaryGlyphDelegate`) gives hidden text null glyphs — shown with a dotted
  underline while formatting marks are on — and lower-case letters of all-caps runs capital glyphs.
* Italic/bold in a family without that face: `.obliqueness` 0.2 / `.strokeWidth` −3 on the
  regular face; `AttributeMapping.run(from:)` reads them as italic/bold. In the editor,
  `EditorTextView.hasTrait(_:in:)` reads them the same way (ribbon state, menu checks, Bold/Italic
  toggles, style application) and `syncSyntheticTrait(_:wanted:in:)` sets/clears them whenever a
  run's font changes (Bold, Italic, Font family, character styles, restyling).
* A paragraph split in the editor shares its extras object; `DocModelBuilder` writes its
  section break once (after the last part) and each bookmark once. Return at the end of a
  section-ending paragraph whose style has another next style moves the section break to the new
  paragraph.
* Sections: the editor shows and edits only the final section's headers/footers and page setup.
  Earlier sections ride in `KtavParagraphExtras.section`; on save, each property of an earlier
  section that equalled the final section's when the file was opened
  (`DocModelBuilder.PassThrough.importedFinalSection`) receives the edited value
  (`propagateFinalSection`); sections that were different keep their own. The final section's
  unmodelled sectPr children travel as `PassThrough.sectionExtraXML`.
* Run shading: `.backgroundColor` when the run has no highlight; saved as shading (not a
  highlight) while the background still shows `KtavRunExtras.shadingHex`.
* The empty last paragraph of the body/a header (no characters in the editor) is kept as a
  `DocParagraph` (`DocModelBuilder.PassThrough.trailingParagraph`,
  `HeaderFooterContent.trailingParagraphs`) and written back.
* .docx saving is asynchronous: the model is built while the main thread is blocked, the writer
  runs after `unblockUserInteraction()`.

## Action contract (ribbon / menus → responder chain)

Ribbon controls and menu items send these selectors to the first responder (`nil` target).
Use `Selector(("name:"))` in UI code for selectors implemented in another file/agent so the UI
compiles on its own. Sender conventions: *represented* = `representedObject` of the menu item (or
the control's selected item), *tag* = `tag`.

### Implemented by EditorTextView (editor)
| Selector | Sender | Action |
|---|---|---|
| `cut:` `copy:` `paste:` `pasteAsPlainText:` `selectAll:` `undo:` `redo:` | – | AppKit |
| `toggleBold:` `toggleItalic:` `underline:` `toggleDoubleUnderline:` `toggleStrikethrough:` | – | character formatting |
| `toggleSuperscript:` `toggleSubscript:` | – | Word-style super/subscript toggles |
| `applyFontFamily:` | represented `String` | font family |
| `applyFontSizeFromSender:` | represented `NSNumber` or control `doubleValue` | font size |
| `increaseFontSize:` `decreaseFontSize:` | – | Grow/Shrink Font (Word size steps) |
| `changeCase:` | tag 0 Sentence case, 1 lowercase, 2 UPPERCASE, 3 Capitalize Each Word, 4 tOGGLE cASE | Change Case |
| `clearFormatting:` | – | Clear All Formatting (→ Normal) |
| `applyTextColor:` | represented `NSColor` (nil = Automatic) | font color |
| `applyHighlight:` | represented `NSColor` (nil = No Color) | highlight |
| `formatPainter:` | – | copy formatting; the next selection receives it (Esc cancels) |
| `alignLeft:` `alignCenter:` `alignRight:` `alignJustified:` | – | AppKit |
| `makeParagraphsRightToLeft:` `makeParagraphsLeftToRight:` | – | paragraph direction |
| `increaseIndent:` `decreaseIndent:` | – | indent (in a list: change level) |
| `setLineSpacing:` | tag = percent (100, 115, 150, 200, 250, 300) | line spacing |
| `toggleSpaceBeforeParagraph:` `toggleSpaceAfterParagraph:` | – | Add/Remove space before/after |
| `setStartIndentFromSender:` `setEndIndentFromSender:` `setSpaceBeforeFromSender:` `setSpaceAfterFromSender:` | represented `NSNumber` or control `doubleValue`, points | Layout ▸ Paragraph fields |
| `applyIndents(start:end:firstLine:)` `applyTabStops(_:)` | methods | ruler (points; firstLine relative to start, negative = hanging) |
| `showParagraphDialog:` | – | Paragraph dialog (indents, spacing, alignment, direction) |
| `applyStyleFromSender:` | represented `String` style id | paragraph or character style |
| `toggleBulletList:` `toggleNumberedList:` `toggleHebrewList:` | – | lists |
| `applyBulletStyle:` | represented `String` bullet character | Bullet Library |
| `applyNumberingStyle:` | represented `String` = `ListLibrary.NumberingStyle.rawValue` | Numbering Library |
| `restartNumbering:` `continueNumbering:` | – | list numbering |
| `insertPageBreak:` `insertBlankPage:` `insertDate:` `insertHebrewDate:` `insertImageFromFile:` `insertLinkFromPanel:` | – | insert |
| `insertSymbolFromSender:` | represented `String` | insert a character |
| `insertTableRowAbove:` `insertTableRowBelow:` `insertTableColumnLeft:` `insertTableColumnRight:` `deleteTableRows:` `deleteTableColumns:` `deleteTable:` `toggleTableBorders:` | – | table editing (enabled inside a table) |
| `widenTableColumn:` `narrowTableColumn:` `distributeTableColumns:` | – | column widths; the table keeps its width |
| `positionImage:` | tag 0 left, 1 center, 2 right | place the selected picture in a paragraph of its own |
| `saveCharacterStyle:` `applyCharacterStyle:` | tag = slot 0–2 | the user's own character styles (user defaults) |
| `setNote(kind:text:range:)` `showNote(_:existing:)` | methods | insert or edit a footnote/endnote; notes are renumbered in the same undo step |
| `insertTable(rows:columns:)` | method | insert a table |
| `formattingState()` | method | current formatting for the ribbon |

### Implemented by the document layer (KtavDocument / DocumentWindowController+HeaderFooter / PagedTextEngine)
| Selector | Sender | Action |
|---|---|---|
| `editHeader:` `editFooter:` | – | edit the header/footer in place |
| `closeHeaderFooter:` | – | leave header/footer editing |
| `removeHeader:` `removeFooter:` | – | delete it |
| `insertPageNumber:` | tag 0–5 = top left/center/right, bottom left/center/right; represented `String` format ("{page}", "Page {page} of {pages}", "עמוד {page} מתוך {pages}") | Insert ▸ Page Number |
| `removePageNumbers:` | – | |
| `insertPageNumberField:` `insertPageCountField:` | – | while editing a header/footer |
| `toggleDifferentFirstPage:` | – | |
| `showHeaderFooter:` | – | the classic header & footer sheet |
| `exportAsPDF:` | – | refused with a message when some text fits on no page (`makePrintEngine() throws`) |

### Implemented by DocumentWindowController (UI)
`setViewModePage:` `setViewModeDraft:` `zoomIn:` `zoomOut:` `zoomActualSize:` `zoomFitWidth:`
`zoomOnePage:` `toggleWordRuler:` (not `toggleRuler:`, which NSTextView swallows) `toggleRibbon:` `toggleStatusBar:` `toggleFormattingMarks:`
`showPageSetup:` `setPaperSize:` (tag) `setPageOrientation:` (tag) `setMarginsPreset:` (tag)
`showInsertTable:` `showWordCount:` `focusSearchField:` `zoomToPercent:` (tag = percent)
`findNextMatch:` `findPreviousMatch:` (⌘G / ⇧⌘G: find bar if open, else the title-bar search box).
`toggleNavigation:` `searchDocument:` `showNotes:` (`NavigationSidebar`), `insertNote:` (tag 0 footnote, 1 endnote),
`insertOrUpdateContents:`, and the review commands in `Review.swift` (`startTracking:` `reviewChanges:`
`addComment:` `showComments:` `checkpoint:` `reviewHistory:` `compareDocument:` `saveReview:` `loadReview:`).
These work on the body text: use `bodyTextView` / `revealInBody(_:)`, not `engine.activeTextView`, which can be a header.
`ReviewBook` lives in memory only and is never written into the document.
`AppDelegate`: `showTemplateGallery:` `newFromTemplate:` (tag = `DocumentTemplate`).
Ribbon controls go through `ribbonAction(_:)` (selector = identifier; tag/represented object on an NSMenuItem)
and are enabled from `validateMenuItem:` of the responder that `resolveTarget(_:)` finds.

## Ownership during the v2 rewrite

| Area | Files |
|---|---|
| DOCX reader | `KtavCore/DocxReader*.swift`, `KtavCore/DocxInspector.swift`, reader tests |
| DOCX writer | `KtavCore/DocxWriter*.swift`, writer tests |
| Editor | `EditorTextView*.swift`, `KtavLayoutManager.swift`, `Panels/ParagraphSheet.swift`, `TextDefaults.swift` |
| Document I/O | `KtavDocument.swift`, `DocxImport.swift`, `DocModelBuilder.swift`, `PagedTextEngine.swift`, `DocumentWindowController+HeaderFooter.swift`, `Panels/HeaderFooterSheet.swift` |
| UI | `RibbonView.swift`, `Ribbon*.swift`, `WordTheme.swift`, `StatusBarView.swift`, `RulerView.swift`, `DocumentWindowController.swift`, `MainMenu.swift`, `AppDelegate.swift`, other `Panels/` |
| Shared (coordinate) | `DocModel.swift`, `ListNumbering.swift`, `WordStyles.swift`, `DocumentAttributes.swift`, `AttributeMapping.swift`, `FormattingState.swift` |

## Verification

* KtavCore unit tests on Linux: `/tmp/claude-0/coretest.sh <project-root> [--filter Name]`
* Compile the whole app against Apple's real macOS 15.5 SDK (Swift 6.1):
  `/tmp/claude-0/check.sh <project-root>` (prints only errors/warnings; "--- OK" at the end).
  `MODE=build` does a full optimized compile like `swift build -c release`; `ARCH=arm64` for Apple Silicon.
* Localisation: `python3 scripts/check_localization.py` must report 0 missing in en and he. Every
  `L("…")` string needs an entry in both `Resources/en.lproj` and `Resources/he.lproj`.

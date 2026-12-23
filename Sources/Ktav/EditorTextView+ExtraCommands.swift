import AppKit

/// Validation of the commands in `EditorTextView+ColumnWidths`, `SavedCharacterStyles` and
/// `ImagePositioning` (called at the end of `validateEditorAction`).
extension EditorTextView {

    /// Whether the action is available, or nil for actions that aren't one of these commands.
    func validateExtraAction(_ action: Selector, item: NSValidatedUserInterfaceItem?) -> Bool? {
        switch action {
        case #selector(widenTableColumn(_:)), #selector(narrowTableColumn(_:)), #selector(distributeTableColumns(_:)):
            // Validated on every selection change while the Table tab is shown: never scan the table.
            guard isEditable, let cell = currentTableCellBlock else { return false }
            return cell.table.numberOfColumns > 1
        case #selector(saveCharacterStyle(_:)):
            return true
        case #selector(applySavedCharacterStyle(_:)):
            return isEditable && Self.savedCharacterStyle(slot: item?.tag ?? 0) != nil
        case #selector(positionImage(_:)):
            return isEditable && positionablePicture != nil
        default:
            return nil
        }
    }
}

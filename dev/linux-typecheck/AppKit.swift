// Type-checking stand-in for AppKit on Linux. Signatures mirror Apple's Swift overlay for the
// subset Ktav uses. Bodies are dummies. NOT shipped.
@_exported import Foundation
@_exported import UniformTypeIdentifiers

public typealias CGFloat = Foundation.CGFloat

// MARK: - Selector / ObjC shims
public struct Selector: Hashable, ExpressibleByStringLiteral {
    public init(_ s: String) {}
    public init(stringLiteral s: String) {}
    public init<T>(_ref: T) {}
}
public enum objc_AssociationPolicy { case OBJC_ASSOCIATION_RETAIN }
public let OBJC_ASSOCIATION_RETAIN = objc_AssociationPolicy.OBJC_ASSOCIATION_RETAIN
public func objc_setAssociatedObject(_ o: Any, _ key: UnsafeRawPointer, _ v: Any?, _ p: objc_AssociationPolicy) {}
public func setxattr(_ path: UnsafePointer<CChar>!, _ name: UnsafePointer<CChar>!, _ value: UnsafeRawPointer!, _ size: Int, _ position: UInt32, _ options: Int32) -> Int32 { 0 }
public func getxattr(_ path: UnsafePointer<CChar>!, _ name: UnsafePointer<CChar>!, _ value: UnsafeMutableRawPointer!, _ size: Int, _ position: UInt32, _ options: Int32) -> Int { 0 }
public func removexattr(_ path: UnsafePointer<CChar>!, _ name: UnsafePointer<CChar>!, _ options: Int32) -> Int32 { 0 }
public func NSApplicationMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32 { 0 }
public let NSRightArrowFunctionKey: Int = 0xF703
public let NSLeftArrowFunctionKey: Int = 0xF702

public struct NSEdgeInsets { public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {} }
extension CGRect { public func fill() {} }

// MARK: - Enums & option sets
public enum NSWritingDirection: Int { case natural = -1, leftToRight = 0, rightToLeft = 1 }
public enum NSTextAlignment: Int { case left = 0, right = 1, center = 2, justified = 3, natural = 4 }
public enum NSLineBreakMode: Int { case byWordWrapping, byTruncatingTail }
public struct NSUnderlineStyle: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let single = NSUnderlineStyle(rawValue: 1) }
public struct NSFontTraitMask: OptionSet { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let boldFontMask = NSFontTraitMask(rawValue: 2); public static let italicFontMask = NSFontTraitMask(rawValue: 1) }
public enum NSUserInterfaceLayoutOrientation: Int { case horizontal, vertical }
public enum NSUserInterfaceLayoutDirection: Int { case leftToRight, rightToLeft }
public enum NSBorderType: UInt { case noBorder }

public struct NSUserInterfaceItemIdentifier: RawRepresentable, Hashable { public var rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }; public init(_ r: String) { rawValue = r } }
public protocol NSUserInterfaceItemIdentification: AnyObject { var identifier: NSUserInterfaceItemIdentifier? { get set } }
public protocol NSValidatedUserInterfaceItem { var action: Selector? { get } }

// MARK: - Attributed string additions
extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key("NSFont")
    public static let paragraphStyle = NSAttributedString.Key("NSParagraphStyle")
    public static let foregroundColor = NSAttributedString.Key("NSColor")
    public static let backgroundColor = NSAttributedString.Key("NSBackgroundColor")
    public static let underlineStyle = NSAttributedString.Key("NSUnderline")
    public static let strikethroughStyle = NSAttributedString.Key("NSStrikethrough")
    public static let attachment = NSAttributedString.Key("NSAttachment")
    public static let superscript = NSAttributedString.Key("NSSuperScript")
    public static let baselineOffset = NSAttributedString.Key("NSBaselineOffset")
    public static let shadow = NSAttributedString.Key("NSShadow")
    public static let kern = NSAttributedString.Key("NSKern")
    public static let obliqueness = NSAttributedString.Key("NSObliqueness")
    public static let expansion = NSAttributedString.Key("NSExpansion")
    public static let strokeWidth = NSAttributedString.Key("NSStrokeWidth")
    public static let cursor = NSAttributedString.Key("NSCursor")
    public static let link = NSAttributedString.Key("NSLink")
}
extension NSAttributedString {
    public struct DocumentType: RawRepresentable, Hashable { public var rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let rtf = DocumentType(rawValue: "a"), rtfd = DocumentType(rawValue: "b"), html = DocumentType(rawValue: "c"),
            plain = DocumentType(rawValue: "d"), docFormat = DocumentType(rawValue: "e"), officeOpenXML = DocumentType(rawValue: "f"),
            openDocument = DocumentType(rawValue: "g") }
    public struct DocumentAttributeKey: RawRepresentable, Hashable { public var rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let documentType = DocumentAttributeKey(rawValue: "a"), paperSize = DocumentAttributeKey(rawValue: "b"),
            leftMargin = DocumentAttributeKey(rawValue: "c"), rightMargin = DocumentAttributeKey(rawValue: "d"),
            topMargin = DocumentAttributeKey(rawValue: "e"), bottomMargin = DocumentAttributeKey(rawValue: "f"),
            characterEncoding = DocumentAttributeKey(rawValue: "g"), title = DocumentAttributeKey(rawValue: "h"), author = DocumentAttributeKey(rawValue: "i") }
    public struct DocumentReadingOptionKey: RawRepresentable, Hashable { public var rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let documentType = DocumentReadingOptionKey(rawValue: "a"), characterEncoding = DocumentReadingOptionKey(rawValue: "b") }
    public convenience init(url: URL, options: [DocumentReadingOptionKey: Any] = [:], documentAttributes: UnsafeMutablePointer<NSDictionary?>?) throws { self.init(string: "") }
    public convenience init(attachment: NSTextAttachment) { self.init(string: "") }
    public func data(from range: NSRange, documentAttributes: [DocumentAttributeKey: Any] = [:]) throws -> Data { Data() }
    public func fileWrapper(from range: NSRange, documentAttributes: [DocumentAttributeKey: Any] = [:]) throws -> FileWrapper { fatalError() }
    public func draw(in rect: NSRect) {}
}

public class FileWrapper: NSObject {
    public struct ReadingOptions: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let immediate = ReadingOptions(rawValue: 1) }
    public struct WritingOptions: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let atomic = WritingOptions(rawValue: 1) }
    public init(url: URL, options: ReadingOptions = []) throws {}
    public var regularFileContents: Data? { nil }
    public var preferredFilename: String?
    public func write(to url: URL, options: WritingOptions = [], originalContentsURL: URL?) throws {}
}

// MARK: - Graphics
public class NSColorSpace: NSObject { public static let sRGB = NSColorSpace() }
open class NSColor: NSObject {
    public static let black = NSColor(), white = NSColor(), gray = NSColor()
    public static var labelColor: NSColor { NSColor() }
    public static var secondaryLabelColor: NSColor { NSColor() }
    public static var tertiaryLabelColor: NSColor { NSColor() }
    public static var separatorColor: NSColor { NSColor() }
    public static var windowBackgroundColor: NSColor { NSColor() }
    public typealias Name = String
    public override init() {}
    public init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {}
    public init(calibratedWhite: CGFloat, alpha: CGFloat) {}
    public init(name: Name?, dynamicProvider: @escaping (NSAppearance) -> NSColor) {}
    public func withAlphaComponent(_ a: CGFloat) -> NSColor { self }
    public func usingColorSpace(_ s: NSColorSpace) -> NSColor? { self }
    public var redComponent: CGFloat { 0 }
    public var greenComponent: CGFloat { 0 }
    public var blueComponent: CGFloat { 0 }
    public func setFill() {}
    public func setStroke() {}
}
public class NSImage: NSObject {
    public init?(systemSymbolName: String, accessibilityDescription: String?) {}
    public init?(contentsOf url: URL) {}
    public init?(data: Data) {}
    public init(size: NSSize, flipped: Bool, drawingHandler: @escaping (NSRect) -> Bool) {}
    public var size: NSSize = .zero
    public var tiffRepresentation: Data? { nil }
    public func draw(in rect: NSRect, from: NSRect, operation: NSCompositingOperation, fraction: CGFloat) {}
}
public enum NSColorSpaceName { case deviceRGB }
public enum NSCompositingOperation { case copy, sourceOver }
public class NSBitmapImageRep: NSObject {
    public enum FileType { case png, jpeg }
    public struct PropertyKey: Hashable { public static let compressionFactor = PropertyKey() }
    public init?(data: Data) {}
    public init?(bitmapDataPlanes: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, pixelsWide: Int, pixelsHigh: Int,
                 bitsPerSample: Int, samplesPerPixel: Int, hasAlpha: Bool, isPlanar: Bool,
                 colorSpaceName: NSColorSpaceName, bytesPerRow: Int, bitsPerPixel: Int) {}
    public var pixelsWide: Int { 0 }
    public var pixelsHigh: Int { 0 }
    public var hasAlpha: Bool { false }
    public var size: NSSize = .zero
    public func representation(using: FileType, properties: [PropertyKey: Any]) -> Data? { nil }
}
public class NSMapTable<KeyType: AnyObject, ObjectType: AnyObject>: NSObject {
    public static func weakToStrongObjects() -> NSMapTable<KeyType, ObjectType> { NSMapTable() }
    public func object(forKey: KeyType?) -> ObjectType? { nil }
    public func setObject(_ o: ObjectType?, forKey: KeyType?) {}
}
public class NSBezierPath: NSObject {
    public init(roundedRect: NSRect, xRadius: CGFloat, yRadius: CGFloat) {}
    public func fill() {}
    public func stroke() {}
}
public class NSShadow: NSObject {
    public var shadowColor: NSColor?
    public var shadowBlurRadius: CGFloat = 0
    public var shadowOffset: NSSize = .zero
    public func set() {}
}
public class NSGraphicsContext: NSObject {
    public static func saveGraphicsState() {}
    public static func restoreGraphicsState() {}
    public static func currentContextDrawingToScreen() -> Bool { true }
    public static var current: NSGraphicsContext?
    public override init() {}
    public init?(bitmapImageRep: NSBitmapImageRep) {}
}
public class NSAppearance: NSObject {
    public struct Name: Hashable { public static let aqua = Name(), darkAqua = Name() }
    public init?(named: Name) {}
    public func bestMatch(from: [Name]) -> Name? { nil }
    public func performAsCurrentDrawingAppearance(_ block: () -> Void) { block() }
}
public class NSCursor: NSObject { public static var pointingHand: NSCursor { NSCursor() } }
public class NSSound: NSObject { public static func beep() {} }
public class NSScreen: NSObject { public static var main: NSScreen? { nil }; public var visibleFrame: NSRect { .zero } }
public class NSWorkspace: NSObject { public static let shared = NSWorkspace(); @discardableResult public func open(_ url: URL) -> Bool { true } }

// MARK: - Fonts
open class NSFont: NSObject {
    public init?(name: String, size: CGFloat) {}
    public static func systemFont(ofSize: CGFloat) -> NSFont { fatalError() }
    public static func boldSystemFont(ofSize: CGFloat) -> NSFont { fatalError() }
    public static var smallSystemFontSize: CGFloat { 11 }
    public var familyName: String? { nil }
    public var fontName: String { "" }
    public var pointSize: CGFloat { 12 }
    public var ascender: CGFloat { 0 }
    public var descender: CGFloat { 0 }
    public var leading: CGFloat { 0 }
    public var coveredCharacterSet: CharacterSet { CharacterSet() }
}
public class NSFontManager: NSObject {
    public static let shared = NSFontManager()
    public var availableFontFamilies: [String] { [] }
    public func availableMembers(ofFontFamily: String) -> [[Any]]? { nil }
    public func font(withFamily: String, traits: NSFontTraitMask, weight: Int, size: CGFloat) -> NSFont? { nil }
    public func convert(_ f: NSFont, toFamily: String) -> NSFont { f }
    public func convert(_ f: NSFont, toSize: CGFloat) -> NSFont { f }
    public func convert(_ f: NSFont, toHaveTrait: NSFontTraitMask) -> NSFont { f }
    public func convert(_ f: NSFont, toNotHaveTrait: NSFontTraitMask) -> NSFont { f }
    public func traits(of: NSFont) -> NSFontTraitMask { [] }
    public func orderFrontFontPanel(_ sender: Any?) {}
}

// MARK: - Paragraph styles & text blocks
public class NSTextTab: NSObject {
    public struct OptionKey: Hashable { public static let columnTerminators = OptionKey() }
    public init(textAlignment: NSTextAlignment, location: CGFloat, options: [OptionKey: Any] = [:]) {}
    public var location: CGFloat { 0 }
    public var alignment: NSTextAlignment { .natural }
    public var options: [OptionKey: Any] { [:] }
}
open class NSParagraphStyle: NSObject, NSCopying, NSMutableCopying {
    public static var `default`: NSParagraphStyle { NSParagraphStyle() }
    public static func defaultWritingDirection(forLanguage: String?) -> NSWritingDirection { .leftToRight }
    public var baseWritingDirection: NSWritingDirection { get { .natural } set {} }
    public var alignment: NSTextAlignment { get { .natural } set {} }
    public var lineHeightMultiple: CGFloat { get { 0 } set {} }
    public var lineSpacing: CGFloat { get { 0 } set {} }
    public var paragraphSpacing: CGFloat { get { 0 } set {} }
    public var paragraphSpacingBefore: CGFloat { get { 0 } set {} }
    public var headIndent: CGFloat { get { 0 } set {} }
    public var firstLineHeadIndent: CGFloat { get { 0 } set {} }
    public var tailIndent: CGFloat { get { 0 } set {} }
    public var headerLevel: Int { get { 0 } set {} }
    public var tabStops: [NSTextTab] { get { [] } set {} }
    public var defaultTabInterval: CGFloat { get { 0 } set {} }
    public var textBlocks: [NSTextBlock] { get { [] } set {} }
    public var textLists: [NSTextList] { get { [] } set {} }
    public var lineBreakMode: NSLineBreakMode { get { .byWordWrapping } set {} }
    public func copy(with zone: NSZone? = nil) -> Any { self }
    public func mutableCopy(with zone: NSZone? = nil) -> Any { self }
}
open class NSMutableParagraphStyle: NSParagraphStyle {}
open class NSTextList: NSObject {}
open class NSTextBlock: NSObject {
    public enum ValueType { case absoluteValueType, percentageValueType }
    public enum Layer { case padding, border, margin }
    public enum Dimension { case width }
    public func setWidth(_ v: CGFloat, type: ValueType, for layer: Layer) {}
    public func setValue(_ v: CGFloat, type: ValueType, for dimension: Dimension) {}
    public func setBorderColor(_ c: NSColor?) {}
    public var backgroundColor: NSColor?
}
open class NSTextTable: NSTextBlock {
    public enum LayoutAlgorithm { case automaticLayoutAlgorithm }
    public var numberOfColumns: Int = 0
    public var layoutAlgorithm: LayoutAlgorithm = .automaticLayoutAlgorithm
    public var collapsesBorders = false
    public var hidesEmptyCells = false
}
open class NSTextTableBlock: NSTextBlock {
    public init(table: NSTextTable, startingRow: Int, rowSpan: Int, startingColumn: Int, columnSpan: Int) {}
    public var table: NSTextTable { NSTextTable() }
    public var startingRow: Int { 0 }
    public var rowSpan: Int { 1 }
    public var startingColumn: Int { 0 }
    public var columnSpan: Int { 1 }
}
public protocol NSTextAttachmentCellProtocol: AnyObject { func cellSize() -> NSSize }
open class NSCell: NSObject { public init(imageCell: NSImage?) {}; public var image: NSImage? }
open class NSTextAttachmentCell: NSCell, NSTextAttachmentCellProtocol { public func cellSize() -> NSSize { .zero } }
open class NSTextAttachment: NSObject {
    public init(fileWrapper: FileWrapper?) {}
    public var fileWrapper: FileWrapper?
    public var image: NSImage?
    public var bounds: CGRect = .zero
    public var attachmentCell: NSTextAttachmentCellProtocol?
}

// MARK: - Text system
public struct NSTextStorageEditActions: OptionSet { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let editedAttributes = NSTextStorageEditActions(rawValue: 1), editedCharacters = NSTextStorageEditActions(rawValue: 2) }
open class NSTextStorage: NSMutableAttributedString {
    public static let willProcessEditingNotification = Notification.Name("tswp")
    public var editedRange: NSRange { NSRange() }
    public func edited(_ mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {}
    public init() { super.init(string: "") }
    public override init(attributedString: NSAttributedString) { super.init(string: "") }
    public required init?(coder: NSCoder) { super.init(string: "") }
    public override init(string: String) { super.init(string: string) }
    public override init(string: String, attributes: [NSAttributedString.Key: Any]? = nil) { super.init(string: string) }
    public func addLayoutManager(_ lm: NSLayoutManager) {}
    public func removeLayoutManager(_ lm: NSLayoutManager) {}
}
public protocol NSLayoutManagerDelegate: AnyObject {}
open class NSLayoutManager: NSObject {
    public struct ControlCharacterAction: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let containerBreak = ControlCharacterAction(rawValue: 32), paragraphBreak = ControlCharacterAction(rawValue: 16),
            zeroAdvancement = ControlCharacterAction(rawValue: 1) }
    public weak var delegate: NSLayoutManagerDelegate?
    public var allowsNonContiguousLayout = false
    public var usesFontLeading = true
    public var showsInvisibleCharacters = false
    public var showsControlCharacters = false
    public var textContainers: [NSTextContainer] { [] }
    public var numberOfGlyphs: Int { 0 }
    public var extraLineFragmentTextContainer: NSTextContainer? { nil }
    public func addTextContainer(_ c: NSTextContainer) {}
    public func insertTextContainer(_ c: NSTextContainer, at index: Int) {}
    public func firstUnlaidCharacterIndex() -> Int { 0 }
    public func characterIndexForGlyph(at glyphIndex: Int) -> Int { 0 }
    public func removeTextContainer(at index: Int) {}
    public func glyphRange(for container: NSTextContainer) -> NSRange { NSRange() }
    public func textContainer(forGlyphAt glyphIndex: Int, effectiveRange: NSRangePointer?) -> NSTextContainer? { nil }
    public func glyphIndexForCharacter(at i: Int) -> Int { 0 }
    public func invalidateDisplay(forCharacterRange: NSRange) {}
}
open class NSTextContainer: NSObject {
    public init(size: NSSize) {}
    public var size: NSSize = .zero
    public var widthTracksTextView = false
    public var heightTracksTextView = false
    public var lineFragmentPadding: CGFloat = 5
}

// MARK: - Responders & views
open class NSResponder: NSObject {
    open func mouseDown(with event: NSEvent) {}
    open func keyDown(with event: NSEvent) {}
    open func flagsChanged(with event: NSEvent) {}
    open func insertNewline(_ sender: Any?) {}
    open func deleteBackward(_ sender: Any?) {}
    open func insertLineBreak(_ sender: Any?) {}
    open func performTextFinderAction(_ sender: Any?) {}
    open func centerSelectionInVisibleArea(_ sender: Any?) {}
    open func uppercaseWord(_ sender: Any?) {}
    open func lowercaseWord(_ sender: Any?) {}
    open func capitalizeWord(_ sender: Any?) {}
    open var undoManager: UndoManager? { nil }
}
open class NSEvent: NSObject {
    public struct ModifierFlags: OptionSet { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let shift = ModifierFlags(rawValue: 1), control = ModifierFlags(rawValue: 2), option = ModifierFlags(rawValue: 4),
            command = ModifierFlags(rawValue: 8), deviceIndependentFlagsMask = ModifierFlags(rawValue: 0xFFFF) }
    public var modifierFlags: ModifierFlags { [] }
    public var keyCode: UInt16 { 0 }
    public var locationInWindow: NSPoint { .zero }
}
open class NSLayoutXAxisAnchor { public func constraint(equalTo: NSLayoutXAxisAnchor, constant: CGFloat = 0) -> NSLayoutConstraint { NSLayoutConstraint() }
    public func constraint(lessThanOrEqualTo: NSLayoutXAxisAnchor, constant: CGFloat = 0) -> NSLayoutConstraint { NSLayoutConstraint() } }
open class NSLayoutYAxisAnchor { public func constraint(equalTo: NSLayoutYAxisAnchor, constant: CGFloat = 0) -> NSLayoutConstraint { NSLayoutConstraint() } }
open class NSLayoutDimension { public func constraint(equalToConstant: CGFloat) -> NSLayoutConstraint { NSLayoutConstraint() }
    public func constraint(equalTo: NSLayoutDimension, constant: CGFloat = 0) -> NSLayoutConstraint { NSLayoutConstraint() } }
open class NSLayoutConstraint: NSObject {
    public struct Priority: RawRepresentable, Hashable { public var rawValue: Float; public init(rawValue: Float) { self.rawValue = rawValue }; public init(_ v: Float) { rawValue = v }
        public static let defaultLow = Priority(250) }
    public enum Orientation { case horizontal, vertical }
    public enum Attribute { case leading, centerY, width }
    public var isActive = false
    public static func activate(_ cs: [NSLayoutConstraint]) {}
}
open class NSView: NSResponder, NSUserInterfaceItemIdentification {
    public struct AutoresizingMask: OptionSet { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue } }
    public static let frameDidChangeNotification = Notification.Name("f")
    public static let boundsDidChangeNotification = Notification.Name("b")
    public var postsBoundsChangedNotifications = false
    public static let noIntrinsicMetric: CGFloat = -1
    public init(frame: NSRect) {}
    public override init() {}
    public required init?(coder: NSCoder) {}
    public var identifier: NSUserInterfaceItemIdentifier?
    open var isFlipped: Bool { false }
    open var isOpaque: Bool { false }
    open var intrinsicContentSize: NSSize { .zero }
    open func draw(_ dirtyRect: NSRect) {}
    open func knowsPageRange(_ range: NSRangePointer) -> Bool { false }
    open func rectForPage(_ page: Int) -> NSRect { .zero }
    public var frame: NSRect = .zero
    public var bounds: NSRect = .zero
    public var window: NSWindow? { nil }
    public var needsDisplay = false
    public var isHidden = false
    public var appearance: NSAppearance?
    public var effectiveAppearance: NSAppearance { fatalError() }
    public var autoresizingMask: AutoresizingMask = []
    public var translatesAutoresizingMaskIntoConstraints = true
    public var postsFrameChangedNotifications = false
    public var fittingSize: NSSize { .zero }
    public var enclosingScrollView: NSScrollView? { nil }
    public var userInterfaceLayoutDirection: NSUserInterfaceLayoutDirection = .leftToRight
    public var toolTip: String?
    public func addSubview(_ v: NSView) {}
    public func removeFromSuperview() {}
    public func setFrameSize(_ s: NSSize) {}
    public func convert(_ p: NSPoint, from: NSView?) -> NSPoint { p }
    public func layoutSubtreeIfNeeded() {}
    public func setContentHuggingPriority(_ p: NSLayoutConstraint.Priority, for: NSLayoutConstraint.Orientation) {}
    public func setContentCompressionResistancePriority(_ p: NSLayoutConstraint.Priority, for: NSLayoutConstraint.Orientation) {}
    public func setAccessibilityLabel(_ s: String?) {}
    public var leadingAnchor: NSLayoutXAxisAnchor { fatalError() }
    public var trailingAnchor: NSLayoutXAxisAnchor { fatalError() }
    public var centerXAnchor: NSLayoutXAxisAnchor { fatalError() }
    public var topAnchor: NSLayoutYAxisAnchor { fatalError() }
    public var bottomAnchor: NSLayoutYAxisAnchor { fatalError() }
    public var widthAnchor: NSLayoutDimension { fatalError() }
    public var heightAnchor: NSLayoutDimension { fatalError() }
}
extension NSView { public enum ControlSize { case small, regular } }
public typealias NSControlSize = NSView.ControlSize
open class NSControl: NSView {
    public enum StateValue { case on, off }
    public typealias ControlSize = NSView.ControlSize
    public weak var target: AnyObject?
    public var action: Selector?
    public var tag: Int = 0
    public var stringValue: String = ""
    public var doubleValue: Double = 0
    public var integerValue: Int = 0
    public var isEnabled = true
    public var isContinuous = false
    public var alignment: NSTextAlignment = .natural
    public var font: NSFont?
    public var controlSize: ControlSize = .regular
    public var formatter: Formatter?
    public var baseWritingDirection: NSWritingDirection = .natural
    public var lineBreakMode: NSLineBreakMode = .byWordWrapping
    public func currentEditor() -> NSText? { nil }
}
public class NSButton: NSControl {
    public enum BezelStyle { case texturedRounded, rounded }
    public enum ButtonType { case pushOnPushOff }
    public init(title: String, target: AnyObject?, action: Selector?) { super.init(frame: .zero) }
    public init(title: String, image: NSImage, target: AnyObject?, action: Selector?) { super.init(frame: .zero) }
    public init(image: NSImage, target: AnyObject?, action: Selector?) { super.init(frame: .zero) }
    public init(checkboxWithTitle: String, target: AnyObject?, action: Selector?) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public var bezelStyle: BezelStyle = .rounded
    public var state: NSControl.StateValue = .off
    public var keyEquivalent = ""
    public var imagePosition: NSCellImagePosition = .imageLeading
    public func setButtonType(_ t: ButtonType) {}
}
public enum NSCellImagePosition { case imageLeading }
public class NSTextField: NSControl {
    public init(labelWithString: String) { super.init(frame: .zero) }
    public init(wrappingLabelWithString: String) { super.init(frame: .zero) }
    public init(string: String) { super.init(frame: .zero) }
    public override init(frame: NSRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public var textColor: NSColor?
    public var placeholderString: String?
    public var preferredMaxLayoutWidth: CGFloat = 0
}
public class NSComboBox: NSTextField {
    public init() { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public func addItems(withObjectValues: [Any]) {}
    public var numberOfVisibleItems = 0
    public var completes = false
}
public class NSPopUpButton: NSControl {
    public static let willPopUpNotification = Notification.Name("w")
    public init(frame: NSRect, pullsDown: Bool) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public var menu: NSMenu?
    public var bezelStyle: NSButton.BezelStyle = .rounded
    public var selectedItem: NSMenuItem? { nil }
    public var lastItem: NSMenuItem? { nil }
    public var titleOfSelectedItem: String? { nil }
    public var indexOfSelectedItem: Int { 0 }
    public func addItem(withTitle: String) {}
    public func addItems(withTitles: [String]) {}
    public func removeAllItems() {}
    public func selectItem(at: Int) {}
    public func selectItem(withTitle: String) {}
    public func select(_ item: NSMenuItem?) {}
    public func item(withTitle: String) -> NSMenuItem? { nil }
}
public class NSSegmentedControl: NSControl {
    public enum SwitchTracking { case selectOne }
    public enum Style { case automatic }
    public init(labels: [String], trackingMode: SwitchTracking, target: AnyObject?, action: Selector?) { super.init(frame: .zero) }
    public override init() { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public var segmentCount = 0
    public var selectedSegment = 0
    public var trackingMode: SwitchTracking = .selectOne
    public var segmentStyle: Style = .automatic
    public func setLabel(_ l: String, forSegment: Int) {}
}
public class NSSlider: NSControl {
    public init(value: Double, minValue: Double, maxValue: Double, target: AnyObject?, action: Selector?) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
}
public class NSStepper: NSControl {
    public override init() { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public var minValue: Double = 0
    public var maxValue: Double = 0
    public var valueWraps = true
}
public class NSBox: NSView { public enum BoxType { case separator }; public var boxType: BoxType = .separator }
public class NSStackView: NSView {
    public enum Distribution { case fill }
    public struct VisibilityPriority: RawRepresentable { public var rawValue: Float; public init(rawValue: Float) { self.rawValue = rawValue }; public static let detachOnlyIfNecessary = VisibilityPriority(rawValue: 900) }
    public init(views: [NSView]) { super.init(frame: .zero) }
    public override init() { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public var orientation: NSUserInterfaceLayoutOrientation = .horizontal
    public var spacing: CGFloat = 0
    public var alignment: NSLayoutConstraint.Attribute = .leading
    public var distribution: Distribution = .fill
    public var detachesHiddenViews = true
    public var edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    public var views: [NSView] { [] }
    public func addArrangedSubview(_ v: NSView) {}
    public func setVisibilityPriority(_ p: VisibilityPriority, for: NSView) {}
    public func setClippingResistancePriority(_ p: NSLayoutConstraint.Priority, for: NSLayoutConstraint.Orientation) {}
}
public class NSGridCell { public enum Placement { case trailing } }
public class NSGridColumn { public var xPlacement: NSGridCell.Placement = .trailing }
public class NSGridView: NSView {
    public init(views: [[NSView]]) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public var rowSpacing: CGFloat = 0
    public var columnSpacing: CGFloat = 0
    public func column(at: Int) -> NSGridColumn { NSGridColumn() }
}
open class NSClipView: NSView {
    open func constrainBoundsRect(_ r: NSRect) -> NSRect { r }
    public var documentView: NSView?
    public var drawsBackground = true
    public var backgroundColor: NSColor = .white
}
public class NSScrollView: NSView {
    public enum FindBarPosition { case aboveContent }
    public static let didEndLiveMagnifyNotification = Notification.Name("m")
    public var contentView: NSClipView = NSClipView()
    public var documentView: NSView?
    public var hasVerticalScroller = false
    public var hasHorizontalScroller = false
    public var autohidesScrollers = false
    public var drawsBackground = true
    public var backgroundColor: NSColor = .white
    public var allowsMagnification = false
    public var magnification: CGFloat = 1
    public var minMagnification: CGFloat = 1
    public var maxMagnification: CGFloat = 1
    public var findBarPosition: FindBarPosition = .aboveContent
    public var hasHorizontalRuler = false
    public var rulersVisible = false
    public var borderType: NSBorderType = .noBorder
    public var contentSize: NSSize { .zero }
    public func setMagnification(_ m: CGFloat, centeredAt: NSPoint) {}
}
open class NSText: NSView {
    open func cut(_ s: Any?) {}
    open func copy(_ s: Any?) {}
    open func paste(_ s: Any?) {}
    open func delete(_ s: Any?) {}
    open func selectAll(_ s: Any?) {}
    open func showGuessPanel(_ s: Any?) {}
    open func checkSpelling(_ s: Any?) {}
    open func underline(_ s: Any?) {}
    open func alignLeft(_ s: Any?) {}
    open func alignCenter(_ s: Any?) {}
    open func alignRight(_ s: Any?) {}
    open func toggleRuler(_ s: Any?) {}
    open func copyRuler(_ s: Any?) {}
    open func pasteRuler(_ s: Any?) {}
    public var string: String = ""
    public var isEditable = true
    public var isSelectable = true
    public var isRichText = true
    public var importsGraphics = false
    public var usesFontPanel = true
    public var drawsBackground = true
    public var isHorizontallyResizable = false
    public var isVerticallyResizable = true
    public var minSize: NSSize = .zero
    public var maxSize: NSSize = .zero
    public func sizeToFit() {}
    public func selectedRange() -> NSRange { NSRange() }
}
public protocol NSTextViewDelegate: AnyObject {}
open class NSTextView: NSText {
    public init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { super.init(frame: .zero) }
    public weak var delegate: NSTextViewDelegate?
    public var textStorage: NSTextStorage? { nil }
    public var textContainer: NSTextContainer? { nil }
    public var typingAttributes: [NSAttributedString.Key: Any] = [:]
    public var defaultParagraphStyle: NSParagraphStyle?
    public var selectedRanges: [NSValue] = []
    public var rangesForUserParagraphAttributeChange: [NSValue]? { nil }
    public var rangesForUserCharacterAttributeChange: [NSValue]? { nil }
    public var allowsImageEditing = false
    public var allowsUndo = false
    public var usesRuler = false
    public var usesFindBar = false
    public var isIncrementalSearchingEnabled = false
    public var textContainerInset: NSSize = .zero
    public var isContinuousSpellCheckingEnabled = false
    public var isGrammarCheckingEnabled = false
    public var isAutomaticQuoteSubstitutionEnabled = false
    public var isAutomaticDashSubstitutionEnabled = false
    public var isAutomaticLinkDetectionEnabled = false
    public var insertionPointColor: NSColor = .black
    public var linkTextAttributes: [NSAttributedString.Key: Any]?
    public func shouldChangeText(inRanges: [NSValue], replacementStrings: [String]?) -> Bool { true }
    public func shouldChangeText(in r: NSRange, replacementString: String?) -> Bool { true }
    public func didChangeText() {}
    public func hasMarkedText() -> Bool { false }
    public func breakUndoCoalescing() {}
    public func scrollRangeToVisible(_ r: NSRange) {}
    public func setSelectedRange(_ r: NSRange) {}
    open func insertText(_ s: Any, replacementRange: NSRange) {}
    open func validateMenuItem(_ item: NSMenuItem) -> Bool { true }
    open func pasteAsPlainText(_ s: Any?) {}
    open func toggleContinuousSpellChecking(_ s: Any?) {}
    open func toggleGrammarChecking(_ s: Any?) {}
    open func toggleAutomaticSpellingCorrection(_ s: Any?) {}
    open func orderFrontSubstitutionsPanel(_ s: Any?) {}
    open func toggleSmartInsertDelete(_ s: Any?) {}
    open func toggleAutomaticQuoteSubstitution(_ s: Any?) {}
    open func toggleAutomaticDashSubstitution(_ s: Any?) {}
    open func toggleAutomaticLinkDetection(_ s: Any?) {}
    open func toggleAutomaticTextReplacement(_ s: Any?) {}
    open func startSpeaking(_ s: Any?) {}
    open func stopSpeaking(_ s: Any?) {}
    open func superscript(_ s: Any?) {}
    open func `subscript`(_ s: Any?) {}
    open func unscript(_ s: Any?) {}
    open func copyFont(_ s: Any?) {}
    open func pasteFont(_ s: Any?) {}
    open func alignJustified(_ s: Any?) {}
    open func orderFrontListPanel(_ s: Any?) {}
    open func orderFrontSpacingPanel(_ s: Any?) {}
    open func orderFrontTablePanel(_ s: Any?) {}
}
public class NSTextFinder: NSObject {
    public enum Action: Int { case showFindInterface = 1, nextMatch = 2, previousMatch = 3, setSearchString = 7, showReplaceInterface = 12 }
}

// MARK: - Menus
public class NSMenu: NSObject {
    public init(title: String) {}
    public func addItem(_ i: NSMenuItem) {}
    public var items: [NSMenuItem] { [] }
}
public class NSMenuItem: NSObject, NSUserInterfaceItemIdentification, NSValidatedUserInterfaceItem {
    public static func separator() -> NSMenuItem { NSMenuItem(title: "", action: nil, keyEquivalent: "") }
    public init(title: String, action: Selector?, keyEquivalent: String) {}
    public var identifier: NSUserInterfaceItemIdentifier?
    public var title = ""
    public var action: Selector?
    public weak var target: AnyObject?
    public var tag = 0
    public var representedObject: Any?
    public var image: NSImage?
    public var submenu: NSMenu?
    public var state: NSControl.StateValue = .off
    public var isEnabled = true
    public var keyEquivalentModifierMask: NSEvent.ModifierFlags = []
    public var isHidden = false
    public var allowsKeyEquivalentWhenHidden = false
}

// MARK: - Windows
public protocol NSWindowDelegate: AnyObject {}
open class NSWindow: NSResponder {
    public struct StyleMask: OptionSet { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let titled = StyleMask(rawValue: 1), closable = StyleMask(rawValue: 2), miniaturizable = StyleMask(rawValue: 4),
            resizable = StyleMask(rawValue: 8), utilityWindow = StyleMask(rawValue: 16) }
    public enum BackingStoreType { case buffered }
    public enum TabbingMode { case automatic }
    public static var allowsAutomaticWindowTabbing = true
    public init(contentRect: NSRect, styleMask: StyleMask, backing: BackingStoreType, defer: Bool) {}
    public weak var delegate: NSWindowDelegate?
    public var contentView: NSView?
    public var firstResponder: NSResponder? { nil }
    public var initialFirstResponder: NSView?
    public var minSize: NSSize = .zero
    public var tabbingMode: TabbingMode = .automatic
    public var title = ""
    public var sheetParent: NSWindow? { nil }
    public var attachedSheet: NSWindow? { nil }
    public var windowController: NSWindowController? { nil }
    @discardableResult public func makeFirstResponder(_ r: NSResponder?) -> Bool { true }
    public func setContentSize(_ s: NSSize) {}
    public func center() {}
    public func orderFront(_ s: Any?) {}
    public func orderOut(_ s: Any?) {}
    public func makeKeyAndOrderFront(_ s: Any?) {}
    public func beginSheet(_ w: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {}
    public func endSheet(_ w: NSWindow) {}
    public func performClose(_ s: Any?) {}
    public func performMiniaturize(_ s: Any?) {}
    public func performZoom(_ s: Any?) {}
    public func toggleFullScreen(_ s: Any?) {}
}
open class NSPanel: NSWindow {
    public var isFloatingPanel = false
    public var becomesKeyOnlyIfNeeded = false
    public var hidesOnDeactivate = false
}
open class NSWindowController: NSResponder {
    public init(window: NSWindow?) {}
    public required init?(coder: NSCoder) {}
    public var window: NSWindow?
    open var document: AnyObject?
    public var shouldCascadeWindows = true
    open func windowDidLoad() {}
    open func showWindow(_ s: Any?) {}
}
public class NSAlert: NSObject {
    public var messageText = ""
    public var informativeText = ""
    public var accessoryView: NSView?
    public var window: NSWindow { fatalError() }
    @discardableResult public func addButton(withTitle: String) -> NSButton { fatalError() }
    @discardableResult public func runModal() -> NSApplication.ModalResponse { .OK }
    public func beginSheetModal(for w: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {}
}
public class NSSavePanel: NSObject {
    public override init() {}
    public var allowedContentTypes: [UTType] = []
    public var canCreateDirectories = false
    public var nameFieldStringValue = ""
    public var url: URL? { nil }
    public func beginSheetModal(for w: NSWindow, completionHandler: @escaping (NSApplication.ModalResponse) -> Void) {}
}
public class NSOpenPanel: NSSavePanel {
    public var allowsMultipleSelection = false
    public var urls: [URL] { [] }
}

// MARK: - Application & documents
public protocol NSApplicationDelegate: AnyObject {}
public class NSApplication: NSResponder {
    public struct ModalResponse: Equatable { public static let OK = ModalResponse(), alertFirstButtonReturn = ModalResponse(),
        alertSecondButtonReturn = ModalResponse(), alertThirdButtonReturn = ModalResponse() }
    public struct AboutPanelOptionKey: Hashable { public static let applicationName = AboutPanelOptionKey(), credits = AboutPanelOptionKey() }
    public static let shared = NSApplication()
    public weak var delegate: NSApplicationDelegate?
    public var mainMenu: NSMenu?
    public var servicesMenu: NSMenu?
    public var windowsMenu: NSMenu?
    public var helpMenu: NSMenu?
    public var mainWindow: NSWindow? { nil }
    public var keyWindow: NSWindow? { nil }
    @discardableResult public func sendAction(_ a: Selector, to: Any?, from: Any?) -> Bool { true }
    public func orderFrontStandardAboutPanel(options: [AboutPanelOptionKey: Any]) {}
    public func terminate(_ s: Any?) {}
    public func hide(_ s: Any?) {}
    public func hideOtherApplications(_ s: Any?) {}
    public func unhideAllApplications(_ s: Any?) {}
    public func arrangeInFront(_ s: Any?) {}
    public func orderFrontCharacterPalette(_ s: Any?) {}
    public func orderFrontColorPanel(_ s: Any?) {}
}
public var NSApp: NSApplication! = NSApplication.shared
public class NSDocumentController: NSObject {
    public static let shared = NSDocumentController()
    public var documents: [NSDocument] { [] }
    public func newDocument(_ s: Any?) {}
    public func openDocument(_ s: Any?) {}
    public func clearRecentDocuments(_ s: Any?) {}
}
open class NSDocument: NSObject {
    public enum SaveOperationType { case saveOperation, saveAsOperation, saveToOperation, autosaveInPlaceOperation,
                                         autosaveElsewhereOperation, autosaveAsOperation }
    open func checkAutosavingSafety() throws {}
    open func save(to url: URL, ofType typeName: String, for saveOperation: SaveOperationType,
                   completionHandler: @escaping (Error?) -> Void) {}
    open func duplicate() throws -> NSDocument { self }
    @discardableResult open func presentError(_ error: Error) -> Bool { false }
    public var fileType: String?
    open class var autosavesInPlace: Bool { false }
    open func makeWindowControllers() {}
    public func addWindowController(_ wc: NSWindowController) {}
    public var windowControllers: [NSWindowController] { [] }
    public var undoManager: UndoManager?
    public var fileURL: URL?
    public var displayName: String! = ""
    public var printInfo: NSPrintInfo = NSPrintInfo()
    public var windowForSheet: NSWindow? { nil }
    open func read(from url: URL, ofType typeName: String) throws {}
    open func write(to url: URL, ofType typeName: String, for saveOperation: SaveOperationType, originalContentsURL: URL?) throws {}
    open func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation { fatalError() }
}

// MARK: - Printing
public class NSPrintInfo: NSObject, NSCopying {
    public enum PaperOrientation { case portrait, landscape }
    public enum PaginationMode { case clip }
    public enum JobDisposition { case save }
    public struct AttributeKey: RawRepresentable, Hashable { public var rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let jobSavingURL = AttributeKey(rawValue: "u") }
    public var orientation: PaperOrientation = .portrait
    public var paperSize: NSSize = .zero
    public var topMargin: CGFloat = 0
    public var bottomMargin: CGFloat = 0
    public var leftMargin: CGFloat = 0
    public var rightMargin: CGFloat = 0
    public var isHorizontallyCentered = false
    public var isVerticallyCentered = false
    public var horizontalPagination: PaginationMode = .clip
    public var verticalPagination: PaginationMode = .clip
    public var jobDisposition: JobDisposition = .save
    public func dictionary() -> NSMutableDictionary { NSMutableDictionary() }
    public func copy(with zone: NSZone? = nil) -> Any { self }
}
public class NSPrintPanel: NSObject {
    public struct Options: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let showsCopies = Options(rawValue: 1), showsPageRange = Options(rawValue: 2), showsPaperSize = Options(rawValue: 4),
            showsOrientation = Options(rawValue: 8), showsScaling = Options(rawValue: 16), showsPreview = Options(rawValue: 32) }
    public var options: Options = []
}
public class NSPrintOperation: NSObject {
    public init(view: NSView, printInfo: NSPrintInfo) {}
    public var showsPrintPanel = true
    public var showsProgressPanel = true
    public var printPanel: NSPrintPanel = NSPrintPanel()
    public var jobTitle: String?
    @discardableResult public func run() -> Bool { true }
}
open class UndoManager: NSObject {
    public func registerUndo<T: AnyObject>(withTarget target: T, handler: @escaping (T) -> Void) {}
    public func setActionName(_ s: String) {}
    public func removeAllActions() {}
}

extension NotificationCenter {
    public func addObserver(_ observer: Any, selector: Selector, name: NSNotification.Name?, object: Any?) {}
}
extension NSMutableAttributedString { public convenience init(_ dummy: Void = ()) { self.init(string: "") } }

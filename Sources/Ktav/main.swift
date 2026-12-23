import AppKit

// Programmatic entry point (Swift Package Manager cannot compile .xib/.storyboard files).
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)

// Run with swift crates/engine/examples/macos.swift [https-url | /absolute/file.pdf]
// Standalone native prototype. No account credentials or custom trust settings.
import AppKit
import WebKit
import PDFKit

final class App: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var window: NSWindow!
    var web: WKWebView?
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let input = CommandLine.arguments.dropFirst().first ?? "https://example.org"
        if input.hasPrefix("/") {
            let url = URL(fileURLWithPath: input)
            let view = PDFView(frame: window.contentView!.bounds)
            guard let document = PDFDocument(url: url) else {
                let alert = NSAlert()
                alert.messageText = "Unable to open PDF"
                alert.runModal()
                NSApp.terminate(nil)
                return
            }
            view.autoScales = true
            view.document = document
            window.contentView = view
        } else {
            guard let url = URL(string: input), url.scheme == "https" else {
                NSApp.terminate(nil)
                return
            }
            let view = WKWebView(frame: window.contentView!.bounds)
            view.navigationDelegate = self
            web = view
            window.contentView = view
            view.load(URLRequest(url: url))
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
let delegate = App()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()

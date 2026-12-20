import AppKit
import WebKit

final class HelpWindowController: NSObject, NSWindowDelegate {
    private static var shared: HelpWindowController?
    private var window: NSWindow?

    static func show() {
        if shared == nil { shared = HelpWindowController() }
        shared?.present()
    }

    private func present() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "MDEdit Help"
            w.minSize = NSSize(width: 520, height: 400)
            w.center()
            w.setFrameAutosaveName("MDEditHelpWindow")
            w.isReleasedWhenClosed = false
            w.delegate = self
            let web = WKWebView(frame: w.contentView?.bounds ?? .zero)
            web.autoresizingMask = [.width, .height]
            w.contentView = web
            if let url = Bundle.main.url(forResource: "help", withExtension: "html", subdirectory: "web") {
                web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            } else {
                web.loadHTMLString("<!DOCTYPE html><html lang='nl'><meta charset='utf-8'><body style='font:15px system-ui;padding:24px'><h1>MDEdit Help</h1><p>Het helpbestand is niet gevonden.</p></body></html>", baseURL: nil)
            }
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

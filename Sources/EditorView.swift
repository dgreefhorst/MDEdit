import SwiftUI
import UniformTypeIdentifiers
import WebKit

private let imageMimes: [String: String] = [
    "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
    "gif": "image/gif", "webp": "image/webp", "bmp": "image/bmp", "ico": "image/x-icon",
    "avif": "image/avif", "tif": "image/tiff", "tiff": "image/tiff", "heic": "image/heic"
]

private func imageMime(for url: URL) -> String? {
    imageMimes[url.pathExtension.lowercased()]
}

// Zet een pad uit een Markdown-afbeeldingsverwijzing om naar een bestands-URL,
// relatief aan de map van het document (of absoluut/file-URL).
private func resolveDocPath(_ raw: String, base: URL?) -> URL? {
    var p = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !p.isEmpty else { return nil }
    if let cut = p.firstIndex(where: { $0 == "#" || $0 == "?" }) { p = String(p[..<cut]) }
    if p.lowercased().hasPrefix("file:") || p.lowercased().hasPrefix("mdedit-img:") {
        if let u = URL(string: p) { return u.standardizedFileURL }
    }
    let decoded = p.removingPercentEncoding ?? p
    if decoded.hasPrefix("/") { return URL(fileURLWithPath: decoded).standardizedFileURL }
    guard let base = base else { return nil }
    return URL(fileURLWithPath: base.path + "/" + decoded).standardizedFileURL
}

// Serveert lokale afbeeldingen voor de editor via mdedit-img://doc/?p=<pad>.
final class DocImageSchemeHandler: NSObject, WKURLSchemeHandler {
    weak var coordinator: EditorView.Coordinator?
    private let lock = NSLock()
    private var active = [ObjectIdentifier: Bool]()

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "p" })?.value,
              let base = coordinator?.currentURL?.deletingLastPathComponent(),
              let file = resolveDocPath(raw, base: base),
              let mime = imageMime(for: file) else {
            urlSchemeTask.didFailWithError(NSError(domain: "MDEdit", code: 404))
            return
        }
        let key = ObjectIdentifier(urlSchemeTask as AnyObject)
        lock.lock()
        active[key] = false
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = try? Data(contentsOf: file)
            guard let self else { return }
            self.lock.lock()
            let wasStopped = self.active[key] ?? true
            self.active.removeValue(forKey: key)
            self.lock.unlock()
            guard !wasStopped else { return }
            if let data = data {
                let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil)
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
            } else {
                urlSchemeTask.didFailWithError(NSError(domain: "MDEdit", code: 404))
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        lock.lock()
        let key = ObjectIdentifier(urlSchemeTask as AnyObject)
        if active[key] != nil { active[key] = true }
        lock.unlock()
    }
}

// Maximaliseert het venster zodra het aan een scherm wordt gekoppeld.
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ZoomOnAppearView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class ZoomOnAppearView: NSView {
    private var applied = false
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !applied, let window = window else { return }
        applied = true
        DispatchQueue.main.async {
            if !window.isZoomed { window.zoom(nil) }
        }
    }
}

struct EditorView: NSViewRepresentable {
    @Binding var text: String
    var fileURL: URL?
    var folder: FolderModel

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "md")
        config.userContentController.add(context.coordinator, name: "export")
        config.userContentController.add(context.coordinator, name: "images")
        config.userContentController.add(context.coordinator, name: "imagepick")
        config.userContentController.add(context.coordinator, name: "links")
        config.userContentController.add(context.coordinator, name: "recent")
        config.userContentController.add(context.coordinator, name: "sidebar")
        let imageHandler = DocImageSchemeHandler()
        imageHandler.coordinator = context.coordinator
        context.coordinator.imageHandler = imageHandler
        config.setURLSchemeHandler(imageHandler, forURLScheme: "mdedit-img")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        context.coordinator.web = web
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "web") {
            // WKWebView cachet file-URL's; met de wijzigingstijd in de URL laadt een
            // nieuwe build altijd de nieuwe webpagina in plaats van een oude versie.
            var target = url
            if let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
               var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                comps.query = "v=\(Int(date.timeIntervalSince1970))"
                target = comps.url ?? url
            }
            web.loadFileURL(target, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.bindFolder(folder)
        context.coordinator.push(text)
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "md")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "export")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "images")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "imagepick")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "links")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "recent")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "sidebar")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        var parent: EditorView
        var folder: FolderModel
        weak var web: WKWebView?
        var imageHandler: DocImageSchemeHandler?
        var loaded = false
        var lastFromJS: String?
        var lastPushed: String?
        var lastKind: String?
        var lastName: String?
        private var cleanText: String?
        var modeObserver: NSObjectProtocol?
        var findObserver: NSObjectProtocol?
        var undoObserver: NSObjectProtocol?
        var pasteObserver: NSObjectProtocol?
        var insertObserver: NSObjectProtocol?
        var zoomObserver: NSObjectProtocol?
        var saveObserver: NSObjectProtocol?
        var saveAsObserver: NSObjectProtocol?
        var outlineObserver: NSObjectProtocol?
        var openFolderObserver: NSObjectProtocol?
        var toggleSidebarObserver: NSObjectProtocol?
        var lastOpen = Date.distantPast
        var swapInProgress = false
        private static var launchDocumentTaken = false
        private let isLaunchDocument: Bool
        private var initialPushDone = false

        init(_ parent: EditorView) {
            self.parent = parent
            self.folder = parent.folder
            self.isLaunchDocument = !Coordinator.launchDocumentTaken
            Coordinator.launchDocumentTaken = true
            super.init()
            parent.folder.openHandler = { [weak self] url in self?.openFromSidebar(url) }
            parent.folder.stateHandler = { [weak self] hasFolder, visible in
                self?.sendSidebarState(hasFolder: hasFolder, visible: visible)
            }
            modeObserver = NotificationCenter.default.addObserver(
                forName: .mdSetMode, object: nil, queue: .main
            ) { [weak self] note in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true,
                      let mode = note.object as? String else { return }
                web.evaluateJavaScript("document.querySelector('#modes [data-m=\"\(mode)\"]').click()", completionHandler: nil)
            }
            findObserver = NotificationCenter.default.addObserver(
                forName: .mdFind, object: nil, queue: .main
            ) { [weak self] note in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                let action = note.object as? String ?? "open"
                web.evaluateJavaScript("window.mdFind && window.mdFind('\(action)')", completionHandler: nil)
            }
            undoObserver = NotificationCenter.default.addObserver(
                forName: .mdUndo, object: nil, queue: .main
            ) { [weak self] note in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                let action = note.object as? String ?? "undo"
                web.evaluateJavaScript("window.mdUndo && window.mdUndo('\(action)')", completionHandler: nil)
            }
            pasteObserver = NotificationCenter.default.addObserver(
                forName: .mdPastePlain, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true,
                      let text = NSPasteboard.general.string(forType: .string),
                      !text.isEmpty else { return }
                web.callAsyncJavaScript("window.mdPastePlain && mdPastePlain(t)",
                                        arguments: ["t": text], in: nil, in: .page,
                                        completionHandler: nil)
            }
            insertObserver = NotificationCenter.default.addObserver(
                forName: .mdInsert, object: nil, queue: .main
            ) { [weak self] note in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                let kind = note.object as? String ?? ""
                web.evaluateJavaScript("window.mdInsert && window.mdInsert('\(kind)')", completionHandler: nil)
            }
            zoomObserver = NotificationCenter.default.addObserver(
                forName: .mdZoom, object: nil, queue: .main
            ) { [weak self] note in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                let action = note.object as? String ?? "reset"
                web.evaluateJavaScript("window.mdZoom && window.mdZoom('\(action)')", completionHandler: nil)
            }
            saveObserver = NotificationCenter.default.addObserver(
                forName: .mdSave, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                self.saveCurrentDocument { _ in }
            }
            saveAsObserver = NotificationCenter.default.addObserver(
                forName: .mdSaveAs, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                self.saveAsCurrentDocument()
            }
            outlineObserver = NotificationCenter.default.addObserver(
                forName: .mdOutline, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                web.evaluateJavaScript("window.mdOutline && window.mdOutline()", completionHandler: nil)
            }
            openFolderObserver = NotificationCenter.default.addObserver(
                forName: .mdOpenFolder, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                self.chooseFolder()
            }
            toggleSidebarObserver = NotificationCenter.default.addObserver(
                forName: .mdToggleSidebar, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self = self, let web = self.web,
                      web.window?.isKeyWindow == true else { return }
                self.toggleSidebar()
            }
        }

        func bindFolder(_ newFolder: FolderModel) {
            guard folder !== newFolder else { return }
            folder = newFolder
            newFolder.openHandler = { [weak self] url in self?.openFromSidebar(url) }
            newFolder.stateHandler = { [weak self] hasFolder, visible in
                self?.sendSidebarState(hasFolder: hasFolder, visible: visible)
            }
        }

        private func toggleSidebar() {
            guard folder.root != nil else { return }
            folder.setVisible(!folder.isVisible)
        }

        private func sendSidebarState(hasFolder: Bool, visible: Bool) {
            web?.callAsyncJavaScript("window.mdSidebarState && mdSidebarState(h,v)",
                                     arguments: ["h": hasFolder, "v": hasFolder && visible],
                                     in: nil, in: .page, completionHandler: nil)
        }

        deinit {
            if let observer = modeObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = findObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = undoObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = pasteObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = insertObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = zoomObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = saveObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = saveAsObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = outlineObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = openFolderObserver { NotificationCenter.default.removeObserver(observer) }
            if let observer = toggleSidebarObserver { NotificationCenter.default.removeObserver(observer) }
        }

        // Het document in dit venster is leidend: na het wisselen van document
        // (link in hetzelfde venster) loopt parent.fileURL achter.
        private var document: NSDocument? {
            guard let controller = web?.window?.windowController else { return nil }
            return controller.document as? NSDocument
        }

        fileprivate var currentURL: URL? {
            document?.fileURL ?? parent.fileURL
        }

        // Swift -> editor (nieuw document, terugzetten, wijziging op schijf):
        // tekst én soort (.md of .mmd) gaan in één call, zodat diagrammen nooit op de verkeerde tekst renderen
        func push(_ text: String) {
            guard loaded, !swapInProgress, text != lastFromJS else { return }
            let kind = (currentURL?.pathExtension ?? "").lowercased() == "mmd" ? "mmd" : "md"
            let name = currentURL?.lastPathComponent ?? ""
            guard !(text == lastPushed && kind == lastKind && name == lastName) else { return }
            lastPushed = text
            lastKind = kind
            lastName = name
            cleanText = text
            let allowStart = isLaunchDocument && !initialPushDone
            initialPushDone = true
            web?.callAsyncJavaScript("nativeSetDoc(k,n,t,s,r,v)",
                                     arguments: ["k": kind, "n": name, "t": text, "s": allowStart,
                                                 "r": allowStart ? recentItems() : [], "v": 1],
                                     in: nil, in: .page, completionHandler: nil)
        }

        // Editor -> Swift (elke wijziging of exportverzoek)
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "export" {
                guard let payload = message.body as? [String: Any],
                      let filename = payload["filename"] as? String else { return }
                if payload["kind"] as? String == "pdf" {
                    exportPDF(filename: filename,
                              width: payload["width"] as? Double ?? 800,
                              height: payload["height"] as? Double ?? 600)
                    return
                }
                if payload["kind"] as? String == "docpdf" {
                    let breaks = (payload["breaks"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
                    exportDocumentPDF(filename: filename,
                                      width: payload["width"] as? Double ?? 642,
                                      height: payload["height"] as? Double ?? 800,
                                      breaks: breaks)
                    return
                }
                let data: Data
                if let encoding = payload["encoding"] as? String, encoding == "base64",
                   let encoded = payload["data"] as? String, let decoded = Data(base64Encoded: encoded) {
                    data = decoded
                } else if let text = payload["text"] as? String {
                    data = Data(text.utf8)
                } else {
                    return
                }
                export(filename: filename, data: data)
                return
            }
            if message.name == "images" {
                guard let payload = message.body as? [String: Any],
                      let id = payload["id"] as? String,
                      let urls = payload["urls"] as? [String] else { return }
                fetchImages(id: id, urls: urls)
                return
            }
            if message.name == "imagepick" {
                guard let payload = message.body as? [String: Any],
                      let id = payload["id"] as? String else { return }
                pickImage(id: id)
                return
            }
            if message.name == "links" {
                if let payload = message.body as? [String: Any], let href = payload["href"] as? String {
                    handleLink(href, newWindow: (payload["mode"] as? String) == "new")
                } else if let href = message.body as? String {
                    handleLink(href, newWindow: true)
                }
                return
            }
            if message.name == "sidebar" {
                toggleSidebar()
                return
            }
            if message.name == "recent" {
                let payload = message.body as? [String: Any] ?? [:]
                switch payload["action"] as? String {
                case "open":
                    if let path = payload["path"] as? String {
                        openURLInNewDocument(URL(fileURLWithPath: path))
                    }
                case "openPanel":
                    openRecentPanel()
                case "openFolder":
                    chooseFolder()
                case "clear":
                    NSDocumentController.shared.clearRecentDocuments(nil)
                    sendRecentFiles()
                default:
                    sendRecentFiles()
                }
                return
            }
            guard let string = message.body as? String else { return }
            lastFromJS = string
            lastPushed = nil
            if parent.text != string { parent.text = string }
        }

        // Recente bestanden voor het startscherm
        private func recentItems() -> [[String: String]] {
            NSDocumentController.shared.recentDocumentURLs.compactMap { url in
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return ["name": url.lastPathComponent, "path": url.path]
            }
        }

        private func sendRecentFiles() {
            web?.callAsyncJavaScript("window.mdRecentFiles ? mdRecentFiles(r) : null",
                                     arguments: ["r": recentItems()], in: nil, in: .page, completionHandler: nil)
        }

        private func openRecentPanel() {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.allowedContentTypes = [.markdownDoc, .mermaidDiagram, .plainText]
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self, response == .OK, let url = panel.url else { return }
                self.openURLInNewDocument(url)
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        private func chooseFolder() {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = false
            panel.prompt = "Open map"
            if let root = folder.root { panel.directoryURL = root }
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self, response == .OK, let url = panel.url else { return }
                self.setFolder(url)
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        private func setFolder(_ url: URL) {
            let root = url.standardizedFileURL
            folder.setRoot(root)
            if let current = currentURL?.standardizedFileURL {
                let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
                if current.path.hasPrefix(prefix) { folder.selected = current }
            }
            web?.evaluateJavaScript("window.mdHideStart && window.mdHideStart()", completionHandler: nil)
        }

        private func openFromSidebar(_ url: URL) {
            let target = url.standardizedFileURL
            guard isEditableDocument(target) else { return }
            guard FileManager.default.fileExists(atPath: target.path) else {
                notify("Bestand niet gevonden: " + target.lastPathComponent)
                return
            }
            if let current = currentURL?.standardizedFileURL, current.path == target.path {
                folder.selected = target
                return
            }
            swapInThisWindow(target)
        }

        private func openURLInNewDocument(_ url: URL) {
            guard FileManager.default.fileExists(atPath: url.path) else {
                notify("Bestand niet gevonden: " + url.lastPathComponent)
                sendRecentFiles()
                return
            }
            let current = document
            let blankUntitled = current?.fileURL == nil && !(current?.isDocumentEdited ?? true)
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { [weak self] doc, _, error in
                guard let self else { return }
                if let error {
                    self.notify("Kan bestand niet openen: " + error.localizedDescription)
                    return
                }
                if blankUntitled, let current, current !== doc, !current.isDocumentEdited {
                    current.close()
                }
                self.sendRecentFiles()
            }
        }

        // Exportbestand opslaan via het standaard macOS-opslaanpaneel
        private func export(filename: String, data: Data) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = filename
            panel.canCreateDirectories = true
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                do {
                    try data.write(to: url)
                    self?.notify("Geëxporteerd: " + url.lastPathComponent)
                } catch {
                    self?.notify("Exporteren mislukt")
                }
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        // Diagram -> vector-PDF op het formaat van het diagram (via WKWebView.createPDF,
        // asynchroon, zodat de hoofdthread niet blokkeert)
        private func exportPDF(filename: String, width: Double, height: Double) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = filename
            panel.canCreateDirectories = true
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let web = self?.web else { return }
                guard response == .OK, let url = panel.url else { self?.finishPDF(); return }
                let config = WKPDFConfiguration()
                config.rect = CGRect(x: 0, y: 0, width: max(24, width), height: max(24, height))
                web.createPDF(configuration: config) { [weak self] result in
                    defer { self?.finishPDF() }
                    switch result {
                    case .success(let data):
                        do {
                            try data.write(to: url)
                            self?.notify("Geëxporteerd: " + url.lastPathComponent)
                        } catch {
                            self?.notify("PDF opslaan mislukt")
                        }
                    case .failure:
                        self?.notify("PDF maken mislukt")
                    }
                }
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        // Heel document -> A4-PDF. De editor zet tijdelijk de klasse 'docpdf' op de
        // pagina (alleen inhoud, licht thema, vaste breedte) en stuurt de breekpunten
        // mee. WebKit's printfaciliteit is hier niet bruikbaar, dus maken we eerst één
        // PDF van de volledige inhoud (createPDF) en knippen die in pagina's.
        private func exportDocumentPDF(filename: String, width: Double, height: Double, breaks: [Double]) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = filename
            panel.canCreateDirectories = true
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self = self, let web = self.web else { return }
                guard response == .OK, let url = panel.url else { self.finishPDF(); return }
                let config = WKPDFConfiguration()
                config.rect = CGRect(x: 0, y: 0, width: max(24, width), height: max(24, height))
                web.createPDF(configuration: config) { [weak self] result in
                    guard let self = self else { return }
                    defer { self.finishPDF() }
                    guard case .success(let data) = result,
                          let pdf = self.paginateDocumentPDF(data, breaks: breaks) else {
                        self.notify("PDF maken mislukt")
                        return
                    }
                    do {
                        try pdf.write(to: url)
                        self.notify("Geëxporteerd: " + url.lastPathComponent)
                    } catch {
                        self.notify("PDF opslaan mislukt")
                    }
                }
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        // Eén lange PDF-pagina opdelen in A4-pagina's op de aangeleverde breekpunten
        private func paginateDocumentPDF(_ data: Data, breaks: [Double]) -> Data? {
            guard let provider = CGDataProvider(data: data as CFData),
                  let source = CGPDFDocument(provider),
                  let page = source.page(at: 1) else { return nil }
            let box = page.getBoxRect(.mediaBox)
            guard box.width > 1, box.height > 1 else { return nil }
            let pageSize = CGSize(width: 595.28, height: 841.89)
            let margin: CGFloat = 56
            let usable = CGSize(width: pageSize.width - 2 * margin, height: pageSize.height - 2 * margin)
            let scale = min(usable.width / box.width, 72.0 / 96.0)
            var cuts = breaks.filter { $0 > 0.5 && $0 < Double(box.height) - 0.5 }.sorted()
            if cuts.isEmpty {
                let sliceHeight = Double(usable.height / scale)
                cuts = stride(from: sliceHeight, to: Double(box.height), by: sliceHeight).map { $0 }
            }
            let output = NSMutableData()
            guard let consumer = CGDataConsumer(data: output as CFMutableData) else { return nil }
            var mediaBox = CGRect(origin: .zero, size: pageSize)
            guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
            var start: CGFloat = 0
            for cut in (cuts.map { CGFloat($0) } + [box.height]) {
                guard cut > start + 0.5 else { continue }
                context.beginPDFPage(nil)
                context.saveGState()
                context.clip(to: CGRect(x: margin, y: margin, width: usable.width, height: usable.height))
                let drawWidth = box.width * scale
                let x = margin + (usable.width - drawWidth) / 2
                let top = box.height - start
                context.translateBy(x: x, y: margin + usable.height - top * scale)
                context.scaleBy(x: scale, y: scale)
                context.drawPDFPage(page)
                context.restoreGState()
                context.endPDFPage()
                start = cut
            }
            context.closePDF()
            return output as Data
        }

        // Editor laten weten dat de PDF-export klaar is (herstelt de normale weergave)
        private func finishPDF() {
            web?.callAsyncJavaScript("window.__pdfDone && __pdfDone()", arguments: [:], in: nil, in: .page, completionHandler: nil)
        }

        // Afbeelding kiezen via het systeem-openpaneel; binnen de documentmap
        // leveren we een relatief pad, anders een absoluut pad.
        private func pickImage(id: String) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.allowedContentTypes = [.image]
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self else { return }
                var result: Any = NSNull()
                if response == .OK, let url = panel.url {
                    result = self.imageReference(for: url) ?? url.path
                }
                self.web?.callAsyncJavaScript("window.__imagePickResult(id, p)",
                                              arguments: ["id": id, "p": result], in: nil, in: .page,
                                              completionHandler: nil)
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        private func imageReference(for file: URL) -> String? {
            let target = file.standardizedFileURL
            guard let base = currentURL?.deletingLastPathComponent().standardizedFileURL else { return nil }
            let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
            guard target.path.hasPrefix(basePath) else { return nil }
            let rel = String(target.path.dropFirst(basePath.count))
            return rel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rel
        }

        // Afbeeldingen downloaden voor de docx-export (omzeilt CORS)
        private func fetchImages(id: String, urls: [String]) {
            let session = URLSession(configuration: .ephemeral)
            let lock = NSLock()
            var results = [[String: Any]](repeating: ["ok": false], count: urls.count)
            let group = DispatchGroup()
            let base = currentURL?.deletingLastPathComponent()
            for (index, value) in urls.enumerated() {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: trimmed),
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    group.enter()
                    session.dataTask(with: url) { data, response, error in
                        defer { group.leave() }
                        guard let data = data, error == nil else { return }
                        let mime = response?.mimeType ?? "application/octet-stream"
                        lock.lock()
                        results[index] = ["ok": true, "mime": mime, "data": data.base64EncodedString()]
                        lock.unlock()
                    }.resume()
                    continue
                }
                guard let file = resolveDocPath(trimmed, base: base),
                      let mime = imageMime(for: file) else { continue }
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { group.leave() }
                    guard let data = try? Data(contentsOf: file) else { return }
                    lock.lock()
                    results[index] = ["ok": true, "mime": mime, "data": data.base64EncodedString()]
                    lock.unlock()
                }
            }
            group.notify(queue: .main) { [weak self] in
                _ = session
                self?.web?.callAsyncJavaScript("__imagesResult(id, r)", arguments: ["id": id, "r": results], in: nil, in: .page, completionHandler: nil)
            }
        }

        private func notify(_ text: String) {
            web?.callAsyncJavaScript("__toast(t)", arguments: ["t": text], in: nil, in: .page, completionHandler: nil)
        }

        // Klik op een link: webadressen gaan naar de standaardapp, bestanden worden
        // geopend ten opzichte van de map van het document — maar alleen als ze bestaan.
        // Zonder Cmd vervangt een document het huidige document in dit venster.
        private func handleLink(_ rawHref: String, newWindow: Bool) {
            let href = rawHref.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty, !href.hasPrefix("#") else { return }
            lastOpen = Date()

            if let url = URL(string: href), let scheme = url.scheme?.lowercased(), !scheme.isEmpty {
                switch scheme {
                case "http", "https", "mailto":
                    NSWorkspace.shared.open(url)
                case "file":
                    openTarget(url, newWindow: newWindow)
                default:
                    if !NSWorkspace.shared.open(url) { notify("Kan deze link niet openen") }
                }
                return
            }

            guard let base = currentURL?.deletingLastPathComponent() else {
                notify("Sla het document eerst op om relatieve links te openen")
                return
            }
            let path = href.split(separator: "#", maxSplits: 1)[0].split(separator: "?", maxSplits: 1)[0]
            let decoded = path.removingPercentEncoding ?? String(path)
            guard !decoded.isEmpty else { return }
            openTarget(URL(fileURLWithPath: decoded, relativeTo: base), newWindow: newWindow)
        }

        private func openTarget(_ url: URL, newWindow: Bool) {
            let target = url.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else {
                notify("Bestand niet gevonden: " + (target.lastPathComponent.isEmpty ? target.path : target.lastPathComponent))
                return
            }
            if !newWindow, !isDirectory.boolValue, canOpenInEditor(target) {
                swapInThisWindow(target)
            } else if !NSWorkspace.shared.open(target) {
                notify("Kan bestand niet openen")
            }
        }

        /// Alleen de soorten die deze editor zelf aankan komen in hetzelfde venster.
        private func canOpenInEditor(_ url: URL) -> Bool {
            isEditableDocument(url)
        }

        private func documentType(for url: URL) -> String {
            switch url.pathExtension.lowercased() {
            case "mmd": return UTType.mermaidDiagram.identifier
            case "txt": return UTType.plainText.identifier
            default: return UTType.markdownDoc.identifier
            }
        }

        /// Vervangt het document in dit venster: eerst het huidige document opslaan
        /// (of navragen), dan de inhoud van het doel laden en het document daarheen verhuizen.
        private func swapInThisWindow(_ target: URL) {
            let target = target.standardizedFileURL
            guard let doc = document,
                  let text = try? String(contentsOf: target, encoding: .utf8) else {
                if !NSWorkspace.shared.open(target) { notify("Kan bestand niet openen") }
                return
            }
            confirmChanges(destination: target.lastPathComponent) { [weak self] in
                guard let self else { return }
                // Tijdens het opslaan kan SwiftUI al een push afvuren met de nieuwe tekst,
                // maar dan is de fileURL van het document nog niet bijgewerkt en zouden
                // relatieve afbeeldingen tegen de oude map (of nil) worden opgelost.
                self.swapInProgress = true
                self.parent.text = text
                let type = self.documentType(for: target)
                doc.save(to: target, ofType: type, for: .saveAsOperation) { error in
                    self.swapInProgress = false
                    if let error {
                        self.notify("Wisselen van document mislukt: " + error.localizedDescription)
                        return
                    }
                    self.folder.selected = target
                    self.cleanText = text
                    self.lastFromJS = nil
                    self.lastPushed = nil
                    self.lastKind = nil
                    self.lastName = nil
                    self.push(self.parent.text)
                }
            }
        }

        /// Vraagt de editor om uitgestelde wijzigingen eerst te verwerken en geeft
        /// de actuele bron terug. Zonder eigen wijzigingen blijft die gelijk aan de
        /// schone tekst waarmee het document geladen is.
        private func currentEditorText(_ completion: @escaping (String?) -> Void) {
            guard let web = self.web else { completion(nil); return }
            web.evaluateJavaScript("window.mdFlush ? window.mdFlush() : null") { result, _ in
                completion(result as? String)
            }
        }

        /// Vraagt om wijzigingen te bewaren voordat er genavigeerd wordt.
        private func confirmChanges(destination: String, proceed: @escaping () -> Void) {
            currentEditorText { [weak self] current in
                guard let self else { return }
                let baseline = self.cleanText ?? self.parent.text
                guard let current else { proceed(); return }
                if current == baseline { proceed(); return }
                if let url = self.currentURL,
                   let onDisk = try? String(contentsOf: url, encoding: .utf8),
                   onDisk == current {
                    proceed(); return
                }
                self.presentConfirmChanges(destination: destination, proceed: proceed)
            }
        }

        private func presentConfirmChanges(destination: String, proceed: @escaping () -> Void) {
            let name = currentURL?.lastPathComponent ?? "Het document"
            let alert = NSAlert()
            alert.messageText = "Wijzigingen opslaan?"
            alert.informativeText = "\(name) is gewijzigd. Als je zonder opslaan naar \(destination) gaat, gaan die wijzigingen verloren."
            alert.addButton(withTitle: "Opslaan")
            alert.addButton(withTitle: "Niet opslaan")
            alert.addButton(withTitle: "Annuleren")
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self else { return }
                switch response {
                case .alertFirstButtonReturn:
                    self.saveCurrentDocument { saved in if saved { proceed() } }
                case .alertSecondButtonReturn:
                    proceed()
                default:
                    break
                }
            }
            if let window = web?.window {
                alert.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(alert.runModal())
            }
        }

        /// Zorgt dat de editor zijn uitgestelde wijzigingen eerst naar de bron en de app laat schrijven.
        private func flushEditorText(_ completion: @escaping () -> Void) {
            guard let web = self.web else { completion(); return }
            web.evaluateJavaScript("window.mdFlush ? window.mdFlush() : null") { [weak self] result, _ in
                guard let self = self else { completion(); return }
                if let text = result as? String, text != self.parent.text {
                    self.lastFromJS = text
                    self.lastPushed = nil
                    self.parent.text = text
                }
                DispatchQueue.main.async { completion() }
            }
        }

        /// Schrijft het document naar een nieuwe naam of locatie en gaat daar verder.
        /// Het originele bestand blijft ongewijzigd; dit is de echte "Opslaan als".
        private func saveAsCurrentDocument() {
            flushEditorText { [weak self] in self?.saveAsCurrentDocumentNow() }
        }

        private func saveAsCurrentDocumentNow() {
            guard let doc = document else {
                notify("Geen document om op te slaan")
                return
            }
            let isDiagram = (currentURL?.pathExtension ?? "").lowercased() == "mmd"
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.allowedContentTypes = isDiagram ? [.mermaidDiagram] : [.markdownDoc, .plainText]
            panel.nameFieldStringValue = currentURL?.lastPathComponent ?? (isDiagram ? "diagram.mmd" : "document.md")
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard let self, response == .OK, let url = panel.url else { return }
                let ext = url.pathExtension.lowercased()
                let type = ext == "mmd" ? UTType.mermaidDiagram.identifier
                         : ext == "txt" ? UTType.plainText.identifier
                         : UTType.markdownDoc.identifier
                doc.save(to: url, ofType: type, for: .saveAsOperation) { error in
                    if let error {
                        self.notify("Opslaan als mislukt: " + error.localizedDescription)
                    } else {
                        self.cleanText = self.parent.text
                        self.notify("Opgeslagen als " + url.lastPathComponent)
                    }
                }
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        /// Schrijft het huidige document weg; vraagt eerst om een bestandsnaam als het nog geen bestand is.
        private func saveCurrentDocument(completion: @escaping (Bool) -> Void) {
            flushEditorText { [weak self] in self?.saveCurrentDocumentNow(completion: completion) }
        }

        private func saveCurrentDocumentNow(completion: @escaping (Bool) -> Void) {
            guard let doc = document else {
                completion(false)
                return
            }
            let type = doc.fileType ?? "net.daringfireball.markdown"
            if let url = doc.fileURL {
                doc.save(to: url, ofType: type, for: .saveOperation) { [weak self] error in
                    if error == nil { self?.cleanText = self?.parent.text }
                    completion(error == nil)
                }
                return
            }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "document.md"
            panel.canCreateDirectories = true
            let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard response == .OK, let url = panel.url else {
                    completion(false)
                    return
                }
                doc.save(to: url, ofType: type, for: .saveAsOperation) { [weak self] error in
                    if error == nil { self?.cleanText = self?.parent.text }
                    completion(error == nil)
                }
            }
            if let window = web?.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            push(parent.text)
            sendSidebarState(hasFolder: folder.root != nil, visible: folder.isVisible)
            DispatchQueue.main.async { webView.window?.makeFirstResponder(webView) }
        }


        // Klik op een link: nooit in de webweergave zelf navigeren. De editor stuurt
        // de ruwe href via de brug; deze route is de vangnet-variant.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard navigationAction.navigationType == .linkActivated,
                  let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if url.scheme == "file" && url.path == webView.url?.path { return }
            guard Date().timeIntervalSince(lastOpen) > 0.75 else { return }
            if ["http", "https", "mailto"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { NSWorkspace.shared.open(url) }
            return nil
        }

        // Bestandskiezer voor <input type="file"> (bijv. een afbeelding invoegen)
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            let handle: (NSApplication.ModalResponse) -> Void = { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
            if let window = webView.window {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }

        // prompt()/confirm()/alert() van de editor als native dialogen
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.runModal()
            completionHandler()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Annuleren")
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            let alert = NSAlert()
            alert.messageText = prompt
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Annuleren")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 640, height: 24))
            field.stringValue = defaultText ?? ""
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.cell?.wraps = false
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }
}

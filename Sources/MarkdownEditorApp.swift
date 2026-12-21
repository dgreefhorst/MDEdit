import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let markdownDoc = UTType(importedAs: "net.daringfireball.markdown")
    static let mermaidDiagram = UTType(importedAs: "nl.mdedit.mermaid")
}

extension Notification.Name {
    static let mdSetMode = Notification.Name("mdSetMode")
    static let mdFind = Notification.Name("mdFind")
    static let mdUndo = Notification.Name("mdUndo")
    static let mdPastePlain = Notification.Name("mdPastePlain")
    static let mdZoom = Notification.Name("mdZoom")
    static let mdSave = Notification.Name("mdSave")
    static let mdSaveAs = Notification.Name("mdSaveAs")
    static let mdInsert = Notification.Name("mdInsert")
    static let mdOutline = Notification.Name("mdOutline")
    static let mdOpenFolder = Notification.Name("mdOpenFolder")
    static let mdToggleSidebar = Notification.Name("mdToggleSidebar")
}

struct MarkdownDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.markdownDoc, .mermaidDiagram, .plainText] }
    static var writableContentTypes: [UTType] { [.markdownDoc, .mermaidDiagram, .plainText] }

    var text: String

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let string = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = string
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

// Het systeemmenu toont "Bewaar" en "Bewaar als…" en trekt die titels zelf
// (via het menu-item) weer recht; een aangepaste title/attributedTitle wordt
// niet zichtbaar. Daarom vervangen we die twee items door eigen items met
// dezelfde functie, zodat "Opslaan" en "Opslaan als…" onder elkaar staan.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        replaceLaunchOpenPanelIfNeeded()
        for delay in [0.05, 0.2, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.replaceLaunchOpenPanelIfNeeded()
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.replaceLaunchOpenPanelIfNeeded() }
        }
        installSaveMenuItems()
        for delay in [0.05, 0.3, 1.0, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.installSaveMenuItems()
            }
        }
        // SwiftUI bouwt de menu's soms opnieuw op; na zo'n rebuild herstellen we het.
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didAddItemNotification, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.installSaveMenuItems() }
        }
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.installSaveMenuItems()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        installSaveMenuItems()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.installSaveMenuItems()
        }
    }

    private var didReplaceLaunchPanel = false

    // DocumentGroup toont bij het opstarten het systeem-Open-paneel. Vervang dat
    // door een leeg document, zodat het editor-startscherm met recente bestanden verschijnt.
    private func replaceLaunchOpenPanelIfNeeded() {
        guard !didReplaceLaunchPanel else { return }
        let visible = NSApp.windows.filter { $0.isVisible }
        guard visible.count == 1, let panel = visible.first as? NSOpenPanel else {
            if visible.contains(where: { !($0 is NSOpenPanel) }) { didReplaceLaunchPanel = true }
            return
        }
        didReplaceLaunchPanel = true
        panel.cancel(nil)
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(NSDocumentController.newDocument(_:)), to: nil, from: nil)
        }
    }

    @objc private func saveDocumentFromMenu(_ sender: Any?) {
        NotificationCenter.default.post(name: .mdSave, object: nil)
    }

    @objc private func saveDocumentAsFromMenu(_ sender: Any?) {
        NotificationCenter.default.post(name: .mdSaveAs, object: nil)
    }

    private func installSaveMenuItems() {
        guard let main = NSApp.mainMenu else { return }
        let saveAction = #selector(saveDocumentFromMenu(_:))
        let saveAsAction = #selector(saveDocumentAsFromMenu(_:))
        let systemSave = NSSelectorFromString("saveDocument:")
        let systemSaveAs = NSSelectorFromString("saveDocumentAs:")
        for top in main.items {
            guard let menu = top.submenu else { continue }
            let hasOurs = menu.items.contains(where: { $0.action == saveAction || $0.action == saveAsAction })
            guard let oldSave = menu.items.first(where: { $0.action == systemSave }),
                  let oldSaveAs = menu.items.first(where: { $0.action == systemSaveAs }) else {
                if hasOurs { return }
                continue
            }
            guard let saveIndex = menu.items.firstIndex(of: oldSave) else { return }
            // Dupliceer is de Option-variant van "Bewaar als…". Maak er een
            // zelfstandig item van nu het bijbehorende systeemitem verdwijnt.
            if let saveAsIndex = menu.items.firstIndex(of: oldSaveAs),
               saveAsIndex + 1 < menu.items.count,
               menu.items[saveAsIndex + 1].isAlternate {
                let duplicate = menu.items[saveAsIndex + 1]
                duplicate.isAlternate = false
                duplicate.keyEquivalent = ""
                duplicate.keyEquivalentModifierMask = []
            }
            if !hasOurs {
                let saveItem = NSMenuItem(title: "Opslaan", action: saveAction, keyEquivalent: "s")
                saveItem.target = self
                let saveAsItem = NSMenuItem(title: "Opslaan als…", action: saveAsAction, keyEquivalent: "s")
                saveAsItem.keyEquivalentModifierMask = [.command, .shift]
                saveAsItem.target = self
                menu.insertItem(saveAsItem, at: saveIndex)
                menu.insertItem(saveItem, at: saveIndex)
            }
            menu.removeItem(oldSave)
            menu.removeItem(oldSaveAs)
            return
        }
    }
}

@main
struct MarkdownEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        DocumentGroup(newDocument: MarkdownDocument()) { file in
            DocumentWindowView(text: file.$document.text, fileURL: file.fileURL)
                .frame(minWidth: 600, minHeight: 400)
                .background(WindowAccessor())
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open map…") { NotificationCenter.default.post(name: .mdOpenFolder, object: nil) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            // Ongedaan maken/opnieuw lopen via de eigen geschiedenis van de editor:
            // de standaard undo van WebKit is onbruikbaar omdat de editor de DOM
            // bij elke wijziging opnieuw opbouwt.
            CommandGroup(replacing: .undoRedo) {
                Button("Ongedaan maken") { NotificationCenter.default.post(name: .mdUndo, object: "undo") }
                    .keyboardShortcut("z", modifiers: [.command])
                Button("Opnieuw") { NotificationCenter.default.post(name: .mdUndo, object: "redo") }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(after: .pasteboard) {
                Button("Plakken zonder opmaak") { NotificationCenter.default.post(name: .mdPastePlain, object: nil) }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Editor") { NotificationCenter.default.post(name: .mdSetMode, object: "wysiwyg") }
                    .keyboardShortcut("1", modifiers: [.command, .option])
                Button("Gesplitst") { NotificationCenter.default.post(name: .mdSetMode, object: "split") }
                    .keyboardShortcut("2", modifiers: [.command, .option])
                Button("Markdown-bron") { NotificationCenter.default.post(name: .mdSetMode, object: "source") }
                    .keyboardShortcut("3", modifiers: [.command, .option])
                Button("Documentoverzicht") { NotificationCenter.default.post(name: .mdOutline, object: nil) }
                    .keyboardShortcut("o", modifiers: [.command, .option])
                Button("Zijbalk") { NotificationCenter.default.post(name: .mdToggleSidebar, object: nil) }
                    .keyboardShortcut("b", modifiers: [.command, .option])
                Divider()
                Button("Groter") { NotificationCenter.default.post(name: .mdZoom, object: "in") }
                    .keyboardShortcut("=", modifiers: [.command])
                Button("Kleiner") { NotificationCenter.default.post(name: .mdZoom, object: "out") }
                    .keyboardShortcut("-", modifiers: [.command])
                Button("Standaardgrootte") { NotificationCenter.default.post(name: .mdZoom, object: "reset") }
                    .keyboardShortcut("0", modifiers: [.command])
            }
            CommandMenu("Zoeken") {
                Button("Zoeken…") { NotificationCenter.default.post(name: .mdFind, object: "open") }
                    .keyboardShortcut("f", modifiers: [.command])
                Button("Vervangen…") { NotificationCenter.default.post(name: .mdFind, object: "replace") }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Volgende treffer") { NotificationCenter.default.post(name: .mdFind, object: "next") }
                    .keyboardShortcut("g", modifiers: [.command])
                Button("Vorige treffer") { NotificationCenter.default.post(name: .mdFind, object: "prev") }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
            }
            CommandMenu("Invoegen") {
                Button("Link…") { NotificationCenter.default.post(name: .mdInsert, object: "link") }
                    .keyboardShortcut("k", modifiers: [.command])
                Button("Afbeelding…") { NotificationCenter.default.post(name: .mdInsert, object: "image") }
                Button("Tabel…") { NotificationCenter.default.post(name: .mdInsert, object: "table") }
                Button("Diagram…") { NotificationCenter.default.post(name: .mdInsert, object: "diagram") }
                Button("Voetnoot") { NotificationCenter.default.post(name: .mdInsert, object: "footnote") }
                Button("Front matter") { NotificationCenter.default.post(name: .mdInsert, object: "frontmatter") }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Divider()
                Menu("Kop") {
                    Button("Kop 1") { NotificationCenter.default.post(name: .mdInsert, object: "h1") }
                    Button("Kop 2") { NotificationCenter.default.post(name: .mdInsert, object: "h2") }
                    Button("Kop 3") { NotificationCenter.default.post(name: .mdInsert, object: "h3") }
                    Button("Kop 4") { NotificationCenter.default.post(name: .mdInsert, object: "h4") }
                    Button("Kop 5") { NotificationCenter.default.post(name: .mdInsert, object: "h5") }
                    Button("Kop 6") { NotificationCenter.default.post(name: .mdInsert, object: "h6") }
                }
                Button("Citaat") { NotificationCenter.default.post(name: .mdInsert, object: "quote") }
                Button("Codeblok") { NotificationCenter.default.post(name: .mdInsert, object: "codeblock") }
                Button("Inline code") { NotificationCenter.default.post(name: .mdInsert, object: "code") }
                Button("Opsomming") { NotificationCenter.default.post(name: .mdInsert, object: "ul") }
                Button("Genummerde lijst") { NotificationCenter.default.post(name: .mdInsert, object: "ol") }
                Button("Takenlijst") { NotificationCenter.default.post(name: .mdInsert, object: "task") }
                Divider()
                Button("Horizontale lijn") { NotificationCenter.default.post(name: .mdInsert, object: "hr") }
            }
            CommandGroup(replacing: .help) {
                Button("MDEdit Help") { HelpWindowController.show() }
                    .keyboardShortcut("?", modifiers: [.command])
            }
        }
    }
}

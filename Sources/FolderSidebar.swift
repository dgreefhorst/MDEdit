import AppKit
import SwiftUI

func isEditableDocument(_ url: URL) -> Bool {
    ["md", "markdown", "mmd", "txt"].contains(url.pathExtension.lowercased())
}

struct FolderRow: Identifiable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isEditable: Bool
    let depth: Int
    let isExpanded: Bool

    var id: String { url.path }
}

final class FolderModel: ObservableObject {
    @Published private(set) var rows: [FolderRow] = []
    @Published var root: URL?
    @Published var selected: URL?
    @Published var isVisible = true
    var openHandler: ((URL) -> Void)?

    private final class Node {
        let url: URL
        let name: String
        let isDirectory: Bool
        var children: [Node] = []

        init(url: URL, name: String, isDirectory: Bool) {
            self.url = url
            self.name = name
            self.isDirectory = isDirectory
        }
    }

    private var topNodes: [Node] = []
    private var nodes: [String: Node] = [:]
    private var expanded = Set<String>()

    func setRoot(_ url: URL) {
        let rootURL = url.standardizedFileURL
        root = rootURL
        selected = nil
        expanded = []
        nodes = [:]
        topNodes = loadChildren(of: rootURL)
        rows = flatten()
        isVisible = true
    }

    func toggle(_ row: FolderRow) {
        guard row.isDirectory else { return }
        let path = row.url.path
        if expanded.contains(path) {
            expanded.remove(path)
        } else {
            expanded.insert(path)
            if let node = nodes[path] {
                node.children = loadChildren(of: row.url)
            }
        }
        rows = flatten()
    }

    func open(_ url: URL) {
        guard isEditableDocument(url) else { return }
        openHandler?(url)
    }

    private func loadChildren(of url: URL) -> [Node] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let list = items.compactMap { item -> Node? in
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDirectory = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            if !isDirectory {
                let ext = item.pathExtension.lowercased()
                guard ext == "md" || ext == "mmd" else { return nil }
            }
            let node = Node(url: item.standardizedFileURL, name: item.lastPathComponent, isDirectory: isDirectory)
            nodes[node.url.path] = node
            return node
        }
        return list.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func flatten() -> [FolderRow] {
        var out: [FolderRow] = []
        func visit(_ list: [Node], depth: Int) {
            for node in list {
                let isExpanded = node.isDirectory && expanded.contains(node.url.path)
                out.append(FolderRow(
                    url: node.url,
                    name: node.name,
                    isDirectory: node.isDirectory,
                    isEditable: !node.isDirectory && isEditableDocument(node.url),
                    depth: depth,
                    isExpanded: isExpanded
                ))
                if isExpanded {
                    visit(node.children, depth: depth + 1)
                }
            }
        }
        visit(topNodes, depth: 0)
        return out
    }
}

struct DocumentWindowView: View {
    @Binding var text: String
    var fileURL: URL?
    @StateObject private var folder = FolderModel()

    private var showSidebar: Bool {
        folder.root != nil && folder.isVisible
    }

    var body: some View {
        HStack(spacing: 0) {
            if showSidebar {
                FolderSidebarView(folder: folder)
                    .frame(width: 240)
                Divider()
            }
            EditorView(text: $text, fileURL: fileURL, folder: folder)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    folder.isVisible.toggle()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(folder.isVisible ? "Zijbalk verbergen" : "Zijbalk tonen")
                .disabled(folder.root == nil)
            }
        }
    }
}

struct FolderSidebarView: View {
    @ObservedObject var folder: FolderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .foregroundColor(.secondary)
                Text(folder.root?.lastPathComponent ?? "")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder.root?.path ?? "")
                Spacer(minLength: 0)
                Button {
                    folder.isVisible = false
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.plain)
                .help("Zijbalk verbergen")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if folder.rows.isEmpty {
                        Text("Geen bestanden")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(folder.rows) { row in
                            FileRowView(row: row, selected: folder.selected?.path == row.url.path) {
                                if row.isDirectory {
                                    folder.toggle(row)
                                } else if row.isEditable {
                                    folder.open(row.url)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct FileRowView: View {
    let row: FolderRow
    let selected: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if row.isDirectory {
                Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 12)
            } else {
                Color.clear.frame(width: 12, height: 1)
            }
            Image(systemName: iconName)
                .font(.system(size: 12))
                .foregroundColor(iconColor)
                .frame(width: 16)
            Text(row.name)
                .font(.system(size: 13))
                .foregroundColor(row.isDirectory || row.isEditable ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(row.depth) * 14 + 8)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(background)
        )
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .help(row.url.path)
    }

    private var background: Color {
        selected ? Color.accentColor.opacity(0.22) : Color.clear
    }

    private var iconName: String {
        if row.isDirectory { return row.isExpanded ? "folder.fill" : "folder" }
        return row.isEditable ? "doc.text" : "doc"
    }

    private var iconColor: Color {
        if row.isDirectory { return .accentColor }
        return row.isEditable ? .secondary : Color.secondary.opacity(0.6)
    }
}

import SwiftUI
import UniformTypeIdentifiers

// The center control presents an action. It must never replace the current tab or stack.
struct LibraryDock: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingChoices = false
    @State private var choosingFiles = false
    @State private var creatingFolder = false
    @State private var choice: AddChoice?
    @State private var destination: Int64?
    private enum AddChoice { case upload, local, folder }
    private var selection: Tab { desk.tab == .links ? .files : desk.tab }

    var body: some View {
        VStack(spacing:0) {
            Divider()
            HStack(spacing:0) {
                tab(.home,"Recents",asset:"Recent")
                tab(.files,"Files",asset:"Files")
                Button {
                    if desk.online {
                        choice = nil
                        showingChoices = true
                    } else {
                        destination = nil
                        choosingFiles = true
                    }
                } label: {
                    Glyph("Plus",20).foregroundStyle(Color.white)
                        .frame(width:48,height:44)
                        .background(Color.addFill,in:.rect(cornerRadius:15))
                        .frame(maxWidth:.infinity,minHeight:56)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(desk.online ? "Add files or create a folder" : "Import files to this device")
                tab(.starred,"Starred",asset:"Star")
                tab(.profile,"Account",asset:"Account")
            }
            .frame(maxWidth:570).padding(.horizontal,8).padding(.vertical,5).controlBand()
        }
        .background(Color.page)
        .sensoryFeedback(.selection,trigger:selection)
        .sheet(isPresented:$showingChoices,onDismiss:performChoice) {
            Panel("Add files") {
                ActionRow("Upload to My drive",icon:"DriveMark",detail:"Save a copy on this device and in the cloud.") { choose(.upload) }
                Divider()
                ActionRow("Import to this device",icon:"DeviceMark",detail:"Keep a local copy without uploading.") { choose(.local) }
                Divider()
                ActionRow("New folder",icon:"FolderMark",detail:"Create a folder in My drive.") { choose(.folder) }
            }
        }
        .sheet(isPresented:$creatingFolder) {
            NewFolderPanel(parent:0)
        }
        .fileImporter(isPresented:$choosingFiles,allowedContentTypes:[.data],allowsMultipleSelection:true) { result in
            let target = destination
            switch result {
            case .success(let urls): Task { await desk.importFiles(urls,uploadTo:target) }
            case .failure(let error): desk.report(error)
            }
        }
    }
    private func tab(_ key: Tab,_ label: String,asset: String) -> some View {
        let active = selection == key
        return Button { desk.tab = key } label: {
            VStack(spacing:4) {
                Glyph(asset + (active ? "Active" : "Tab"),key == .files ? 25 : 23)
                    .frame(height:26)
                    .offset(y:active && !reduceMotion ? -1 : 0)
                    .animation(reduceMotion ? nil : .snappy(duration:0.2),value:active)
                if !type.isAccessibilitySize {
                    Text(label).font(.caption.weight(active ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.78)
                }
            }
            .foregroundStyle(active ? Color.action : Color.muted)
            .frame(maxWidth:.infinity,minHeight:56).contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityAddTraits(active ? .isSelected : [])
    }
    private func choose(_ value: AddChoice) {
        choice = value
        showingChoices = false
    }
    private func performChoice() {
        defer { choice = nil }
        guard desk.online, desk.path.isEmpty, desk.preview == nil, desk.guide == nil, let choice else { return }
        switch choice {
        case .folder: creatingFolder = true
        case .local, .upload:
            destination = choice == .upload ? 0 : nil
            choosingFiles = true
        }
    }
}

// No file data or saved URLs. Only opaque references to entries in the current workspace.
@MainActor @Observable final class FileStars {
    private let key: String
    private var ids: [String]
    init(scope: String) {
        key = scope + ".starred.v1"
        ids = UserDefaults.standard.stringArray(forKey:scope + ".starred.v1") ?? []
    }
    private func token(_ item: Entry) -> String {
        // A newly imported file with a reused name is a different item.
        let stamp = item.local != nil ? String(item.date?.timeIntervalSince1970 ?? 0) : ""
        return digest(item.id + "|" + stamp)
    }
    func contains(_ item: Entry) -> Bool { ids.contains(token(item)) }
    func toggle(_ item: Entry) {
        let id = token(item)
        if ids.contains(id) { ids.removeAll { $0 == id } }
        else { ids.insert(id,at:0) }
        UserDefaults.standard.set(ids,forKey:key)
    }
    func remove(_ item: Entry) {
        if contains(item) { toggle(item) }
    }
    func entries(in desk: Desk) -> [Entry] {
        guard !ids.isEmpty else { return [] }
        let wanted = Set(ids)
        var matches = [String:Entry]()
        for group in [desk.devices,desk.transfers.offline,desk.inventory] {
            for item in group {
                let id = token(item)
                if wanted.contains(id) { matches[id] = item }
            }
        }
        return ids.compactMap { matches[$0] }
    }
}

struct StarControl: View {
    let item: Entry
    var compact = false
    @Environment(FileStars.self) private var stars
    var body: some View {
        let on = stars.contains(item)
        let label = on ? "Remove from Starred" : "Add to Starred"
        Button { stars.toggle(item) } label: {
            HStack(spacing:12) {
                Glyph(on ? "StarActive" : "StarTab",21).foregroundStyle(on ? Color.action : Color.muted)
                if !compact {
                    Text(label).font(.body.weight(.medium))
                    Spacer()
                }
            }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(label + ", " + item.name)
            .sensoryFeedback(.selection,trigger:on)
    }
}

enum FileOrder: String, CaseIterable {
    case recent = "Newest first", reverse = "Oldest first", name = "Name (A–Z)", size = "Largest first"
    func apply(_ items: [Entry]) -> [Entry] {
        switch self {
        case .recent: return items
        case .reverse: return Array(items.reversed())
        case .name: return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return items.sorted { ($0.size ?? -1) > ($1.size ?? -1) }
        }
    }
}
struct OrderButton: View {
    @Binding var order: FileOrder
    @State private var choosing = false
    var body: some View {
        Button { choosing = true } label: {
            HStack(spacing:8) {
                Glyph("List",17)
                Text(order.rawValue).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
            }.foregroundStyle(Color.muted).frame(minHeight:44).contentShape(Rectangle())
        }.accessibilityLabel("Sort files").accessibilityValue(order.rawValue)
            .sheet(isPresented:$choosing) {
                Panel("Sort by") {
                    ForEach(FileOrder.allCases,id:\.self) { option in
                        Button {
                            order = option
                            choosing = false
                        } label: {
                            HStack {
                                Text(option.rawValue)
                                Spacer()
                                if order == option { Glyph("Check",18).foregroundStyle(Color.action) }
                            }.frame(minHeight:44).contentShape(Rectangle())
                        }.accessibilityAddTraits(order == option ? .isSelected : [])
                    }
                }
            }
    }
}

struct StarredView: View {
    @Environment(Desk.self) private var desk
    @Environment(FileStars.self) private var stars
    @State private var search = ""
    @State private var order = FileOrder.recent
    @State private var pendingOnly = false
    @State private var options: Entry?
    var body: some View {
        let saved = desk.tab == .starred ? stars.entries(in:desk) : []
        let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let shown = order.apply(saved.filter {
            (!pendingOnly || (!$0.folder && desk.record.proof[$0.id] == nil)) &&
            (query.isEmpty || $0.name.localizedStandardContains(query))
        })
        VStack(spacing:10) {
            HStack(spacing:10) {
                Glyph("Search",20).foregroundStyle(Color.muted)
                TextField("Search starred files",text:$search).autocorrectionDisabled().submitLabel(.search)
                if !search.isEmpty { Tap("Close","Clear search") { search = "" } }
            }.padField()
            if !saved.isEmpty {
                HStack(spacing:10) {
                    OrderButton(order:$order)
                    Spacer(minLength:0)
                    Button { pendingOnly.toggle() } label: {
                        HStack(spacing:6) {
                            if pendingOnly { Glyph("Check",13) }
                            Text("To review").font(.subheadline.weight(.medium))
                        }.padding(.horizontal,11).padding(.vertical,7)
                            .background(pendingOnly ? Color.soft : Color.well,in:.rect(cornerRadius:9))
                            .foregroundStyle(pendingOnly ? Color.action : Color.ink)
                    }.frame(minHeight:44).accessibilityAddTraits(pendingOnly ? .isSelected : [])
                }
                Divider()
            }
            ScrollView {
                LazyVStack(spacing:2) {
                    if saved.isEmpty {
                        Notice("No starred files","Open a file’s more menu and choose Add to Starred. Your stars stay on this device.",
                               image:"StarTab",caption:"Browse files") { desk.tab = .files }
                    } else if shown.isEmpty {
                        Notice(query.isEmpty ? "Nothing left to review" : "No matching files",
                               caption:"Show all starred files") { search = ""; pendingOnly = false }
                    }
                    ForEach(shown) { entry in
                        if entry.id != shown.first?.id { Divider() }
                        FileLine(item:entry,open:{
                            if let node = entry.node, entry.folder { desk.push(.drive(node,entry.name)) }
                            else { desk.show(entry,in:shown) }
                        },more:{ options = entry })
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
            if let first = shown.first(where:{ !$0.folder }) {
                MainAction("Review \(shown.filter { !$0.folder }.count) " + (shown.filter { !$0.folder }.count == 1 ? "file" : "files"),secondary:true) {
                    desk.show(first,in:shown)
                }.controlBand()
            }
        }.gutters().frame(maxWidth:760).frame(maxWidth:.infinity).padding(.vertical,12)
            .sheet(item:$options) { item in
                if item.local?.hasPrefix("Offline/") == true { OfflineActions(item:item) }
                else { ItemActions(item:item) }
            }
    }
}

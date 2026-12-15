import SwiftUI
import UniformTypeIdentifiers

// The center control presents an action. It must never replace the current tab or stack.
struct LibraryDock: View {
    let addRequest: Int
    @Environment(Desk.self) private var desk
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var indicator
    @State private var showingChoices = false
    @State private var choosingFiles = false
    @State private var creatingFolder = false
    @State private var choice: AddChoice?
    @State private var destination: Int64?
    private enum AddChoice: Equatable { case upload, local, folder }
    private var selection: Tab { desk.tab == .links ? .files : desk.tab }

    var body: some View {
        HStack(spacing:0) {
            tab(.home,"Recents",asset:"Recent")
            tab(.files,"Files",asset:"Files")
            Button(action:openAdd) {
                Glyph("Plus",20).foregroundStyle(Color.white)
                    .frame(width:48,height:48)
                    .background(Color.action,in:.circle)
                    .rotationEffect(.degrees(showingChoices && !reduceMotion ? 45 : 0))
                    .animation(reduceMotion ? nil : .snappy(duration:0.24),value:showingChoices)
                    .frame(maxWidth:.infinity,minHeight:56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(desk.online ? "Add files or create a folder" : "Import files to this device")
            tab(.starred,"Starred",asset:"Star")
            tab(.profile,"Account",asset:"Account")
        }
        .animation(reduceMotion ? nil : .snappy(duration:0.26),value:selection)
        .padding(.horizontal,7).padding(.vertical,6)
        .frame(maxWidth:548)
        .background(Color.paper,in:.rect(cornerRadius:34))
        .shadow(color:Color.ink.opacity(0.075),radius:12,y:3)
        .padding(.horizontal,12).padding(.top,6).padding(.bottom,4)
        .controlBand()
        .sensoryFeedback(.selection,trigger:selection)
        .onChange(of:addRequest) { _,_ in openAdd() }
        .sheet(isPresented:$showingChoices,onDismiss:performChoice) {
            Panel("Add to Stow") {
                ActionRow("Upload to My drive",icon:"DriveMark",detail:"Keep a copy here and in the cloud.") { choose(.upload) }
                Divider()
                ActionRow("Import to this device",icon:"DeviceMark",detail:"Keep the file on this device only.") { choose(.local) }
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
        return Button {
            desk.tab = key
        } label: {
            VStack(spacing:4) {
                Glyph(asset + (active ? "Active" : "Tab"),key == .files ? 23 : 21)
                    .frame(height:23)
                    .offset(y:active && !reduceMotion ? -1 : 0)
                    .animation(reduceMotion ? nil : .snappy(duration:0.2),value:active)
                if !type.isAccessibilitySize {
                    Text(label).font(.caption2.weight(active ? .bold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.78)
                }
            }
            .foregroundStyle(active ? Color.action : Color.muted)
            .frame(maxWidth:.infinity,minHeight:56)
            .background {
                if active {
                    Color.leaf.clipShape(.rect(cornerRadius:26))
                        .matchedGeometryEffect(id:"location",in:indicator)
                }
            }.contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityAddTraits(active ? .isSelected : [])
    }
    private func openAdd() {
        if desk.online {
            choice = nil
            showingChoices = true
        } else {
            destination = nil
            choosingFiles = true
        }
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
    private var membership: Set<String>
    init(scope: String) {
        let storageKey = scope + ".starred.v1"
        let stored = UserDefaults.standard.stringArray(forKey:storageKey) ?? []
        key = storageKey
        ids = stored
        membership = Set(stored)
    }
    private func token(_ item: Entry) -> String {
        // Cloud and offline IDs are stable. Local IDs include filenames and can be reused.
        guard item.local?.hasPrefix("Local/") == true else { return item.id }
        return digest(item.id + "|" + String(item.date?.timeIntervalSince1970 ?? 0))
    }
    var hasReferences: Bool { !ids.isEmpty }
    func contains(_ item: Entry) -> Bool { membership.contains(token(item)) }
    func toggle(_ item: Entry) {
        let id = token(item)
        if membership.remove(id) != nil { ids.removeAll { $0 == id } }
        else { membership.insert(id); ids.insert(id,at:0) }
        UserDefaults.standard.set(ids,forKey:key)
    }
    func remove(_ item: Entry) {
        if contains(item) { toggle(item) }
    }
    func entries(in desk: Desk) -> [Entry] {
        guard !ids.isEmpty else { return [] }
        var matches = [String:Entry]()
        for group in [desk.devices,desk.transfers.offline,desk.inventory] {
            for item in group {
                let id = token(item)
                if membership.contains(id) { matches[id] = item }
            }
        }
        return ids.compactMap { matches[$0] }
    }
}

struct StarControl: View {
    let item: Entry
    var compact = false
    @Environment(FileStars.self) private var stars
    @State private var feedback = false
    var body: some View {
        let on = stars.contains(item)
        let label = on ? "Remove from Starred" : "Add to Starred"
        Button {
            stars.toggle(item)
            feedback.toggle()
        } label: {
            HStack(spacing:12) {
                Glyph(on ? "StarActive" : "StarTab",21).foregroundStyle(on ? Color.coral : Color.muted)
                if !compact {
                    Text(label).font(.body.weight(.medium))
                    Spacer()
                }
            }.frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(label + ", " + item.name)
            .sensoryFeedback(.selection,trigger:feedback)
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
    var compact = false
    @State private var choosing = false
    var body: some View {
        Button { choosing = true } label: {
            HStack(spacing:8) {
                Glyph("List",17)
                if !compact { Text(order.rawValue).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading) }
            }.foregroundStyle(Color.action).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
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
    let opening: Bool
    @Environment(Desk.self) private var desk
    @Environment(FileStars.self) private var stars
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var searching: Bool
    @State private var search = ""
    @State private var order = FileOrder.recent
    @State private var pendingOnly = false
    @State private var grid = true
    @State private var options: Entry?
    var body: some View {
        let saved = stars.entries(in:desk)
        Group {
            if saved.isEmpty {
                EmptyPage {
                    if desk.online && stars.hasReferences && !desk.verified {
                        if opening && desk.lastIssue == nil {
                            ProgressView().accessibilityLabel("Loading starred files")
                        } else {
                            Notice("Couldn’t check starred files",image:"StarTab") { Task { await desk.refreshHome() } }
                        }
                    } else {
                        EmptyState("EmptyStar","No starred files","Tap the star on a file to keep it here.",
                                   featured:true,caption:"Browse files") { desk.tab = .files }
                    }
                }
            } else {
                library(saved)
            }
        }
        .onChange(of:desk.tab) { _, tab in if tab != .starred { searching = false } }
        .onChange(of:saved.isEmpty) { _, empty in
            if empty {
                searching = false
                search = ""
                pendingOnly = false
            }
        }
        .sheet(item:$options) { item in
            if item.local?.hasPrefix("Offline/") == true { OfflineActions(item:item) }
            else { ItemActions(item:item) }
        }
    }
    private func library(_ saved: [Entry]) -> some View {
        let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
        let shown = order.apply(saved.filter {
            (!pendingOnly || (!$0.folder && desk.record.proof[$0.id] == nil)) &&
            (query.isEmpty || $0.name.localizedStandardContains(query))
        })
        let reviewFiles = shown.filter { !$0.folder }
        let tiles = grid && !type.isAccessibilitySize
        return VStack(spacing:12) {
            HStack(spacing:8) {
                HStack(spacing:10) {
                    Glyph("Search",18).foregroundStyle(Color.muted)
                    TextField("Search starred files",text:$search).focused($searching)
                        .font(.callout).autocorrectionDisabled().submitLabel(.search)
                    if !search.isEmpty { Tap("Close","Clear search") { search = "" } }
                }.padField()
                if !type.isAccessibilitySize {
                    Tap(tiles ? "List" : "Grid",tiles ? "Show list" : "Show grid") { grid.toggle() }
                        .background(Color.paper,in:.circle)
                }
            }.controlBand()
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:2))
                                                          : AnyLayout(HStackLayout(spacing:8))
                    layout {
                        Button { pendingOnly = false } label: {
                            Text("All").optionLabel(selected:!pendingOnly)
                        }.accessibilityAddTraits(pendingOnly ? [] : .isSelected)
                        Button { pendingOnly.toggle() } label: {
                            Text("To review").optionLabel(selected:pendingOnly)
                        }.accessibilityAddTraits(pendingOnly ? .isSelected : [])
                        if type < .xxLarge { Spacer(minLength:0) }
                        OrderButton(order:$order,compact:type < .xxLarge)
                    }.controlBand()
                    if shown.isEmpty {
                        EmptyState(query.isEmpty ? "EmptyNotes" : "EmptyFind",
                                   query.isEmpty ? "All caught up" : "No matching files",
                                   query.isEmpty ? "No starred files are waiting for review." : "Try a different name or filter.",
                                   caption:"Show all starred files") {
                            search = ""
                            searching = false
                            pendingOnly = false
                        }
                    } else if tiles {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:133,maximum:246),spacing:12)],spacing:19) {
                            ForEach(shown) { entry in
                                FileTile(item:entry,open:{ open(entry,in:shown) },more:{ options = entry })
                            }
                        }
                    } else {
                        LazyVStack(spacing:0) {
                            ForEach(shown) { entry in
                                if entry.id != shown.first?.id { Divider() }
                                FileLine(item:entry,open:{ open(entry,in:shown) },more:{ options = entry })
                            }
                        }.paperGroup()
                    }
                }.padding(.bottom,10)
            }.scrollDismissesKeyboard(.interactively)
            if let first = reviewFiles.first, !searching {
                MainAction(reviewFiles.count == 1 ? "Review 1 file" : "Review \(reviewFiles.count) files") {
                    desk.show(first,in:reviewFiles)
                }.controlBand()
            }
        }.gutters().frame(maxWidth:760).frame(maxWidth:.infinity).padding(.top,12).padding(.bottom,6)
    }
    private func open(_ entry: Entry, in items: [Entry]) {
        searching = false
        if let node = entry.node, entry.folder { desk.push(.drive(node,entry.name)) }
        else { desk.show(entry,in:items) }
    }
}

struct FileTile: View {
    let item: Entry
    let open: () -> Void
    let more: () -> Void
    @Environment(Desk.self) private var desk
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            ZStack(alignment:.topTrailing) {
                Button(action:open) { Thumb(item:item,large:true).contentShape(Rectangle()) }
                    .accessibilityLabel("Open " + item.name)
                StarControl(item:item,compact:true)
                    .background { Color.page.clipShape(.circle).padding(6) }
            }
            HStack(alignment:.top,spacing:0) {
                Button(action:open) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.name).font(.subheadline.weight(.semibold))
                            .lineLimit(2).truncationMode(.middle).fixedSize(horizontal:false,vertical:true)
                        Text(desk.record.proof[item.id]?.decision ?? (item.folder ? "Folder" : bytes(item.size)))
                            .font(.caption).foregroundStyle(Color.muted)
                    }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).multilineTextAlignment(.leading)
                }
                Tap("More","More actions for " + item.name,action:more)
                    .foregroundStyle(Color.muted)
            }
        }
    }
}

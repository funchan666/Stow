import SwiftUI
import UniformTypeIdentifiers

struct FolderPath: View {
    let name: String
    var body: some View {
        HStack(spacing:7) {
            PrintArt("PineFolder").frame(width:24)
            Text(name).font(.footnote).lineLimit(2).truncationMode(.middle)
        }.foregroundStyle(Color.muted).frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityElement(children:.combine).accessibilityLabel("Current folder, " + name)
    }
}

struct Browser: View {
    let parent: Int64?
    let title: String
    @Environment(Desk.self) private var desk
    @Environment(\.dynamicTypeSize) private var type
    @State private var grid = false
    @State private var filter = ""
    @State private var cloud: [Entry] = []
    @State private var loading = true
    @State private var error: String?
    @State private var item: Entry?
    @State private var newFolder = false
    @State private var choosing = false
    @State private var multi = false
    @State private var chosen = Set<String>()
    @State private var upload = false
    var items: [Entry] {
        if parent != nil { return cloud.map(desk.resolve) }
        return desk.devices.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
    }
    var body: some View {
        let visible = items
        let tiles = grid && !type.isAccessibilitySize && !multi
        VStack(spacing:10) {
            BackBar(title) {
                HStack {
                    Glyph("Search",20)
                    TextField("Filter files",text:$filter).autocorrectionDisabled().submitLabel(.search)
                    if !filter.isEmpty { Tap("Close","Clear search") { filter = "" } }
                }.padField()
                if !type.isAccessibilitySize && !multi && !visible.isEmpty {
                    Tap(tiles ? "List" : "Grid",tiles ? "Show list" : "Show grid") { grid.toggle() }
                }
            }
            if let parent, parent != 0 {
                FolderPath(name:desk.inventory.contains(where:{ $0.node == parent }) ? desk.breadcrumb(parent) : title).gutters()
            }
            HStack(spacing:3) {
                if type < .xxLarge && !visible.isEmpty {
                    Text(visible.count == 1 ? "1 item" : "\(visible.count) items")
                        .foregroundStyle(Color.muted).font(.footnote.weight(.medium))
                }
                Spacer(minLength:0)
                if let parent {
                    if !visible.isEmpty || !filter.isEmpty {
                        Tap("Links","Share files") { desk.push(.outgoing(parent,title)) }
                    }
                    Tap("Plus","New folder") { newFolder = true }
                }
                Tap("Transfer","Transfers") { desk.push(.transfers) }
                if multi || !visible.isEmpty {
                    Button { multi.toggle(); chosen = [] } label: {
                        Text(multi ? "Cancel" : "Select").optionLabel(selected:multi)
                    }
                }
            }.gutters().controlBand()
            Group {
                if !loading && error == nil && visible.isEmpty {
                    EmptyPage {
                        if !filter.isEmpty {
                            EmptyState("EmptyFind","No matching files","Try a different file name.",
                                       caption:"Clear search") { filter = "" }
                        } else {
                            EmptyState("EmptyDirectory",parent == nil ? "No local files" : "This folder is empty",
                                       parent == nil ? "Import files to keep a copy on this device." :
                                           "Upload files or create a folder to get started.",featured:true)
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing:8) {
                            if loading { ProgressView() }
                            if let error { Notice(error) { Task { await load() } } }
                            if tiles {
                                LazyVGrid(columns:[GridItem(.adaptive(minimum:133,maximum:246),spacing:12)],spacing:19) {
                                    ForEach(visible) { file in
                                        FileTile(item:file,open:{ open(file) },more:{ item = file })
                                    }
                                }
                            } else if !visible.isEmpty {
                                LazyVStack(spacing:0) {
                                    ForEach(visible) { file in
                                        if file.id != visible.first?.id { Divider().padding(.leading,type.isAccessibilitySize ? 0 : 53) }
                                        HStack(spacing:0) {
                                            FileLine(item:file,open:{ open(file) },more:multi ? nil : { item = file })
                                            if multi && !file.folder {
                                                Button { choose(file) } label: { SelectionDot(on:chosen.contains(file.id)) }
                                                    .accessibilityLabel(file.name)
                                                    .accessibilityAddTraits(chosen.contains(file.id) ? .isSelected : [])
                                            }
                                        }
                                    }
                                }.paperGroup()
                            }
                        }.gutters().frame(maxWidth:820).frame(maxWidth:.infinity)
                    }
                }
            }.refreshable { await load() }.scrollDismissesKeyboard(.interactively)
        }.safeAreaInset(edge:.bottom) {
            actionBar.gutters().padding(.vertical,6).background(Color.page).controlBand()
        }
        .onChange(of:items.map(\.id)) { _, visible in
            if multi { chosen.formIntersection(visible) }
        }
        .task(id:filter + "#\(desk.revision)") {
            if !filter.isEmpty { do { try await Task.sleep(for:.milliseconds(250)) } catch { return } }
            await load()
        }.sheet(item:$item) { selected in ItemActions(item:selected).environment(desk) }
        .sheet(isPresented:$newFolder) {
            if let parent { NewFolderPanel(parent:parent) }
        }
        .sheet(isPresented:$upload) {
            FolderPicker(title:"Upload to",button:"Upload",desk:desk) { target in
                try await desk.scheduleUploads(items.filter { chosen.contains($0.id) },to:target)
                chosen = []; multi = false; upload = false
                desk.push(.transfers)
            }
        }
        .fileImporter(isPresented:$choosing,allowedContentTypes:[.data],allowsMultipleSelection:true) { result in
            switch result {
            case .success(let urls): Task { await desk.importFiles(urls,uploadTo:parent) }
            case .failure(let error): desk.report(error)
            }
        }
    }
    @ViewBuilder var actionBar: some View {
        if multi {
            HStack {
                MainAction(chosen.isEmpty ? "Review" : "Review (\(chosen.count))",secondary:true) {
                    let batch = items.filter { chosen.contains($0.id) }
                    if let first = batch.first { desk.show(first,in:batch) }
                }.disabled(chosen.isEmpty)
                if parent == nil && desk.online {
                    MainAction("Upload") { upload = true }.disabled(chosen.isEmpty)
                }
            }
        } else {
            MainAction(parent == nil ? "Import files" : "Upload files") { choosing = true }
        }
    }
    func choose(_ file: Entry) { if !chosen.insert(file.id).inserted { chosen.remove(file.id) } }
    func open(_ file: Entry) {
        if let node = file.node, file.folder { desk.push(.drive(node,file.name)) }
        else if multi { choose(file) }
        else { desk.show(file,in:items) }
    }
    func load() async {
        guard let parent else { desk.reloadDevice(); loading = false; return }
        loading = true
        error = nil
        let query = filter
        defer { if filter == query { loading = false } }
        do {
            let result = try await desk.api.tree(query.isEmpty ? parent : nil,filter:query.isEmpty ? nil : query)
            guard query == filter else { return }
            cloud = result
            chosen.formIntersection(result.map(\.id))
            try await desk.reloadInventory()
        } catch is CancellationError {} catch {
            if query == filter { self.error = (error as? Issue)?.description ?? "Could not load this folder" }
        }
    }
}

struct NewFolderPanel: View {
    let parent: Int64
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var issue: String?
    var body: some View {
        Panel("New folder") {
            FolderPath(name:desk.breadcrumb(parent))
            TextField("Folder name",text:$name).padField().onSubmit(create)
            if let issue { Text(issue).foregroundStyle(Color.risk) }
            MainAction("Create folder",action:create).disabled(desk.busyWrite)
        }
    }
    func create() {
        guard !desk.busyWrite else { return }
        Task {
            do { try await desk.change("folder",title:name,parent:parent); dismiss() }
            catch { issue = error.localizedDescription }
        }
    }
}

struct FolderPicker: View {
    let title: String
    let button: String
    let desk: Desk
    var excluding: Int64? = nil
    let complete: (Int64) async throws -> Void
    @State private var target: Int64 = 0
    @State private var issue: String?
    @State private var busy = false
    @Environment(\.dismiss) var dismiss
    var choices: [Entry] {
        desk.inventory.filter { item in
            guard item.personal else { return false }
            var pointer = item.node, chain = Set<Int64>()
            while let id = pointer, id > 0 {
                if id == excluding || !chain.insert(id).inserted { return false }
                pointer = desk.inventory.first(where:{ $0.node == id })?.parent
            }
            return true
        }
    }
    var body: some View {
        Panel(title) {
            row("My drive",0)
            ForEach(choices) { item in
                if let id = item.node { row(desk.breadcrumb(id),id) }
            }
            if let issue { Text(issue).foregroundStyle(Color.risk) }
            MainAction(button) {
                busy = true
                Task {
                    defer { busy = false }
                    do { try await complete(target); dismiss() }
                    catch { issue = error.localizedDescription }
                }
            }.disabled(busy)
        }
    }
    func row(_ name: String,_ id: Int64) -> some View {
        Button { target = id } label: {
            HStack(spacing:12) { PrintArt("PineFolder").frame(width:36); Text(name); Spacer(); SelectionDot(on:target == id) }
        }
    }
}

extension Desk {
    func breadcrumb(_ id: Int64) -> String {
        var path = [String](), current = id, seen = Set<Int64>()
        while current > 0, seen.insert(current).inserted, let file = inventory.first(where: { $0.node == current }) {
            path.insert(file.name,at:0)
            current = file.parent ?? 0
        }
        return (["My drive"] + path).joined(separator:" / ")
    }
    func show(_ item: Entry,in list: [Entry]) {
        let files = list.filter { !$0.folder }
        guard let i = files.firstIndex(where: { $0.id == item.id }) else { return }
        preview = PreviewQueue(items:files,index:i)
    }
}
struct ItemActions: View {
    let item: Entry
    @Environment(Desk.self) private var desk
    @Environment(FileStars.self) private var stars
    @Environment(\.dismiss) var dismiss
    @State private var mode = ""
    @State private var title = ""
    @State private var issue: String?
    @State private var export: URL?
    var body: some View {
        Panel(item.name) {
            HStack(spacing:12) {
                Thumb(item:item).frame(width:49)
                Text(item.subtitle).font(.footnote).foregroundStyle(Color.muted)
                Spacer()
            }
            .paperGroup()
            if let issue { Text(issue).foregroundStyle(Color.risk) }
            switch mode {
            case "delete":
                Text(item.local == nil ? "Permanently delete this item from My drive?" : "Permanently delete this copy from your device?")
                MainAction("Delete",destructive:true) { perform("delete") }
                MainAction("Cancel",secondary:true) { dismiss() }
            case "rename":
                TextField("Name",text:$title).padField().onSubmit { perform("rename") }
                MainAction("Rename") { perform("rename") }
            default:
                StarControl(item:item)
                Divider()
                if let parent = item.parent, item.node != nil {
                    if !item.folder {
                        ActionRow("Save offline",icon:"DeviceMark") {
                            do {
                                _ = try desk.granted(item)
                                desk.transfers.enqueue(item,desk:desk)
                                dismiss()
                                desk.push(.transfers)
                            } catch { issue = error.localizedDescription }
                        }
                    }
                    ActionRow("Share",icon:"Links") {
                        desk.sharing.preselection = item.id
                        dismiss()
                        desk.push(.outgoing(parent,desk.breadcrumb(parent)))
                    }
                    ActionRow("Rename",icon:"Edit") { title = item.name; mode = "rename" }
                    ActionRow("Move to folder",icon:"FolderMark") { mode = "move" }
                } else if item.local != nil {
                    if desk.online && item.local?.hasPrefix("Local/") == true { ActionRow("Upload to My drive",icon:"DriveMark") { mode = "upload" } }
                    if item.local?.hasSuffix("m3u8") != true {
                        ActionRow("Export a copy",icon:"Upload") {
                            do { export = try desk.localURL(item) } catch { issue = error.localizedDescription }
                        }
                    }
                }
                if item.local == nil || item.local?.hasPrefix("Local/") == true {
                    MainAction("Delete",destructive:true) { mode = "delete" }
                }
            }
        }
        .sheet(isPresented:Binding(get:{mode == "move" || mode == "upload"},set:{if !$0 { mode = "" }})) {
            let moving = mode == "move"
            FolderPicker(title:moving ? "Move to" : "Upload to",button:moving ? "Move" : "Upload",desk:desk,excluding:item.node) { target in
                if moving { try await desk.change("move",item:item,parent:target) }
                else { try await desk.scheduleUploads([item],to:target); desk.message("Added to transfers") }
                dismiss()
            }
        }.sheet(isPresented:Binding(get:{export != nil},set:{if !$0 { export = nil }})) {
            if let export { SharePanel(items:[export]) }
        }
    }
    func perform(_ action: String) {
        Task {
            do {
                try await desk.change(action,item:item,title:title)
                if action == "delete" { stars.remove(item) }
                dismiss()
            }
            catch { issue = error.localizedDescription }
        }
    }
}

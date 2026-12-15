import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    let opening: Bool
    let addFiles: () -> Void
    @Environment(Desk.self) private var desk
    @Environment(\.dynamicTypeSize) private var type
    @State private var options: Entry?
    @State private var order = FileOrder.recent
    @State private var picking = false
    @State private var scope = Scope.all

    private enum Scope: String, CaseIterable {
        case all = "All", drive = "Drive", device = "Device"
        func includes(_ file: Entry) -> Bool {
            switch self {
            case .all: return true
            case .drive: return file.local == nil
            case .device: return file.local != nil
            }
        }
    }

    var body: some View {
        let pool = desk.recentItems
        let items = order.apply(pool.filter { !desk.online || scope.includes($0) })
        let last = pool.first { !$0.folder && desk.record.recents.contains($0.id) && (!desk.online || scope.includes($0)) }
        VStack(spacing:0) {
            if desk.online {
                HStack(spacing:12) {
                    SearchEntry()
                    Button { desk.push(.plus) } label: {
                        Text("Plus").font(.callout.bold()).foregroundStyle(Color.action)
                            .padding(.horizontal,15).frame(minHeight:48)
                            .background(Color.leaf,in:.rect(cornerRadius:18))
                    }.accessibilityLabel("Stow Plus")
                }.gutters().frame(maxWidth:680).padding(.top,12).controlBand()
            }
            if pool.isEmpty && desk.collections.isEmpty && !desk.collectionIssue && desk.transfers.pending == 0 {
                EmptyPage {
                    if let issue = desk.lastIssue {
                        retry(issue)
                    } else if desk.online && !desk.verified {
                        if opening { ProgressView().accessibilityLabel("Loading files") }
                        else { retry("Couldn’t check My drive") }
                    } else {
                        EmptyState("EmptyRecent","No recent files","Files you open will appear here.",
                                   featured:true,caption:"Add files",action:addFiles)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:15) {
                        if let last { feature(last,in:pool) }
                        if desk.transfers.pending > 0 { TransferLink().paperGroup() }
                        if let issue = desk.lastIssue { retry(issue) }
                        if !pool.isEmpty {
                            toolbar(hasItems:!items.isEmpty)
                            if items.isEmpty {
                                EmptyState("EmptyFind","No files in this view","Try a different location.",
                                           caption:"Show all files") { scope = .all }
                            } else {
                                LazyVStack(spacing:0) {
                                    ForEach(items) { entry in
                                        if entry.id != items.first?.id { Divider().padding(.leading,type.isAccessibilitySize ? 0 : 53) }
                                        FileLine(item:entry,open:{
                                            if entry.folder, let node = entry.node { desk.push(.drive(node,entry.name)) }
                                            else { desk.show(entry,in:items) }
                                        },more:{ options = entry })
                                    }
                                }.paperGroup()
                            }
                        }
                        if desk.collectionIssue {
                            Notice("Couldn’t load collections",image:"FolderMark") { Task { await desk.loadCollections() } }
                        } else if !desk.collections.isEmpty {
                            Text("Shared collections").stamp().padding(.top,12)
                            ForEach(desk.collections) { item in
                                FileLine(item:item,open:{ if let code = item.source { desk.push(.incoming(code)) } })
                            }
                        }
                    }.gutters().frame(maxWidth:680).frame(maxWidth:.infinity).padding(.top,15).padding(.bottom,22)
                }
            }
        }.refreshable { await desk.refreshHome() }
            .sheet(item:$options) { item in ItemActions(item:item).environment(desk) }
            .fileImporter(isPresented:$picking,allowedContentTypes:[.data],allowsMultipleSelection:true) { result in
                if case .success(let files) = result { Task { await desk.importFiles(files,uploadTo:0) } }
            }
    }

    private func retry(_ message: String) -> some View {
        Notice(message,image:"DriveMark") { Task { await desk.refreshHome() } }
    }

    private func feature(_ last: Entry, in pool: [Entry]) -> some View {
        Button { desk.show(last,in:pool) } label: {
            Postcard("PostCourier") {
                VStack(alignment:.leading,spacing:7) {
                    Text("Pick up again").stamp()
                    Text(last.name)
                        .font(.book).lineLimit(type.isAccessibilitySize ? 4 : 2).truncationMode(.middle)
                    HStack(spacing:6) {
                        Text("Open file").font(.footnote.bold())
                        Glyph("Back",11).rotationEffect(.degrees(180))
                    }.foregroundStyle(Color.action)
                }
            }
        }.controlBand()
    }

    @ViewBuilder private var scopes: some View {
        if desk.online {
            HStack(spacing:4) {
                ForEach(Scope.allCases,id:\.self) { choice in
                    Button { scope = choice } label: {
                        Text(choice.rawValue).optionLabel(selected:scope == choice)
                    }.accessibilityAddTraits(scope == choice ? .isSelected : [])
                }
            }
        } else { Text("On this device").stamp() }
    }
    private func actions(hasItems: Bool,compact: Bool) -> some View {
        HStack(spacing:0) {
            if hasItems { OrderButton(order:$order,compact:compact) }
            if desk.transfers.pending == 0 { Tap("Transfer","Transfers") { desk.push(.transfers) } }
            if desk.online { Tap("Upload","Upload to My drive") { picking = true } }
        }
    }
    private func toolbar(hasItems: Bool) -> some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:1) {
                scopes.fixedSize()
                Spacer(minLength:0)
                actions(hasItems:hasItems,compact:desk.online).fixedSize()
            }
            VStack(alignment:.leading,spacing:0) {
                ScrollView(.horizontal,showsIndicators:false) { scopes }
                actions(hasItems:hasItems,compact:type.isAccessibilitySize)
                    .frame(maxWidth:.infinity,alignment:.trailing)
            }
        }.controlBand()
    }
}

private struct SearchEntry: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        HStack(spacing:10) {
            Button { desk.push(.search) } label: {
                HStack(spacing:10) {
                    Glyph("Search",18)
                    if !size.isAccessibilitySize { Text("Search files").font(.callout).lineLimit(1).minimumScaleFactor(0.86) }
                    Spacer(minLength:0)
                }.foregroundStyle(Color.muted).frame(minHeight:46).contentShape(Rectangle())
            }.accessibilityLabel("Search shared files")
            Divider().frame(height:20)
            Button("Paste") {
                desk.paste = UIPasteboard.general.string ?? ""
                desk.push(.search)
            }.font(.subheadline.bold()).foregroundStyle(Color.action).frame(minHeight:46)
        }.padField()
    }
}

private struct LocationsRow: View {
    @Environment(Desk.self) var desk
    @Environment(\.dynamicTypeSize) var size

    var body: some View {
        let paired = desk.online && size < .xxLarge
        let layout = paired ? AnyLayout(HStackLayout(alignment:.top,spacing:20)) : AnyLayout(VStackLayout(alignment:.leading,spacing:18))
        let count = desk.devices.count
        return layout {
            if desk.online {
                let free = desk.verified ? desk.storage.available : nil
                let detail = desk.verified && desk.inventory.isEmpty ? "Empty" : (free.map { bytes($0) + " free" } ?? "Cloud storage")
                location("PineFolder","My drive",detail,.drive(0,"My drive"),paired)
            }
            location("SunFolder","On this device",count == 0 ? "Empty" : count == 1 ? "1 file" : "\(count) files",.device,paired)
        }.controlBand()
    }
    private func location(_ image: String,_ title: String,_ detail: String,_ page: Page,_ paired: Bool) -> some View {
        let layout = paired ? AnyLayout(VStackLayout(alignment:.leading,spacing:12))
                            : AnyLayout(HStackLayout(alignment:.center,spacing:18))
        return Button { desk.push(page) } label: {
            layout {
                PrintArt(image).frame(maxWidth:paired ? 155 : 90)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(.headline,design:.serif,weight:.semibold))
                    Text(detail).font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
                }.padding(.leading,paired ? 8 : 0)
            }.multilineTextAlignment(.leading)
                .frame(maxWidth:.infinity,minHeight:66,alignment:paired ? .center : .leading)
                .contentShape(Rectangle())
        }.frame(maxWidth:.infinity)
    }
}

struct TransferLink: View {
    @Environment(Desk.self) var desk
    var body: some View {
        let count = desk.transfers.pending
        ActionRow("Transfers",icon:"Transfer",detail:count > 0 ? "\(count) in progress" : nil) { desk.push(.transfers) }
    }
}

struct Locations: View {
    let opening: Bool
    @Environment(Desk.self) var desk
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                if desk.online { SearchEntry() }
                LocationsRow().padding(.vertical,4)
                VStack(spacing:0) {
                    TransferLink()
                    Divider().padding(.leading,43)
                    ActionRow("Reviews",icon:"Edit",detail:desk.record.proof.isEmpty ? nil : "Read notes or export a CSV.") { desk.push(.proof) }
                    if desk.online {
                        Divider().padding(.leading,43)
                        ActionRow("Shared by me",icon:"Links") { desk.tab = .links }
                    }
                }.paperGroup()
                if desk.online { StorageInfo(opening:opening,compact:true) }
            }.padding(.vertical,14).gutters().frame(maxWidth:640).frame(maxWidth:.infinity)
        }
    }
}

struct Lookup: View {
    @Environment(Desk.self) private var desk
    @State private var text = ""
    @State private var original = ""
    @State private var page: SearchPage?
    @State private var files: [Entry] = []
    @State private var activity = false
    @State private var problem: String?
    @State private var ticket = UUID()
    @State private var begun = false
    @FocusState private var focus: Bool
    var body: some View {
        VStack(spacing:12) {
            BackBar("Find shared files") {
                HStack {
                    Glyph("Search",20)
                    TextField("Search files",text:$text,axis:.vertical).focused($focus).lineLimit(1...4)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.search).onSubmit { start(text) }
                    if !text.isEmpty { Tap("Close","Clear") { text = "" } }
                }.padField()
            }
            HStack {
                Button("Paste") { text = UIPasteboard.general.string ?? ""; start(text) }.foregroundStyle(Color.action)
                Spacer()
                Button("Search") { start(text) }.font(.headline).foregroundStyle(Color.action).disabled(text.isEmpty)
            }.frame(minHeight:44).gutters()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    if original.isEmpty {
                        if desk.record.searches.isEmpty {
                            EmptyState("EmptyFind","Find shared files","Enter a file name or paste a shared URL.")
                        } else {
                            HStack {
                                Text("Recent searches").font(.footnote).foregroundStyle(Color.muted)
                                Spacer()
                                Button("Clear") { desk.record.searches = [] }.foregroundStyle(Color.action)
                            }
                        }
                        ForEach(desk.record.searches,id:\.self) { key in
                            Button { text = key; start(key) } label: {
                                Text(key).lineLimit(2).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                            }
                        }
                    } else {
                        ForEach(files) { item in
                            FileLine(item:item,open:{ if let code = item.source { desk.push(.incoming(code)) } })
                        }
                        if activity { ProgressView().frame(maxWidth:.infinity) }
                        else if let problem { Notice(problem) { load(original,after:page) } }
                        else if files.isEmpty { EmptyState("EmptyFind","No results","Try another file name or paste a shared URL.") }
                        else if page?.next != nil { MainAction("Show more",secondary:true) { load(original,after:page) } }
                    }
                }.gutters()
            }.scrollDismissesKeyboard(.interactively)
        }.onChange(of:text) { _, new in
            if new != original { ticket = UUID(); original = ""; files = []; page = nil; activity = false; problem = nil }
        }.onAppear {
            guard !begun else { return }
            begun = true
            text = desk.paste
            desk.paste = ""
            if text.isEmpty { focus = true } else { start(text) }
        }
    }
    func start(_ value: String) {
        guard !value.isEmpty else { return }
        focus = false
        original = value
        page = nil
        files = []
        if !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            desk.record.searches = [value] + Array(desk.record.searches.filter { $0 != value }.prefix(14))
        }
        load(value,after:nil)
    }
    func load(_ value: String,after prior: SearchPage?) {
        let request = UUID()
        ticket = request
        activity = true
        problem = nil
        Task {
            defer { if ticket == request { activity = false } }
            do {
                let batch = try await desk.api.search(value,after:prior)
                guard ticket == request else { return }
                page = batch
                for hit in batch.entries where !files.contains(where:{ $0.id == hit.id }) { files.append(hit) }
            } catch { if ticket == request { problem = "Couldn’t load search results" } }
        }
    }
}

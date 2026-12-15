import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(Desk.self) private var desk
    @State private var options: Entry?
    @State private var order = FileOrder.recent
    @State private var picking = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:13) {
                if desk.online {
                    HStack(spacing:14) {
                        SearchEntry()
                        Button("Plus") { desk.push(.plus) }.font(.headline).foregroundStyle(Color.action)
                            .frame(minWidth:44,minHeight:44)
                    }
                }
                LocationsRow().padding(.vertical,6)
                if desk.transfers.pending > 0 { TransferLink() }
                if let issue = desk.lastIssue {
                    Button { Task { await desk.refreshHome() } } label: { Text(issue + " Retry").font(.subheadline).foregroundStyle(Color.action) }
                }
                Divider()
                HStack(spacing:6) {
                    if !desk.recentItems.isEmpty { OrderButton(order:$order) }
                    Spacer()
                    if desk.transfers.pending == 0 { Tap("Transfer","Transfers") { desk.push(.transfers) } }
                    if desk.online { Tap("Upload","Upload to My drive") { picking = true } }
                }
                if desk.recentItems.isEmpty {
                    Notice("No recent files","Use the plus button to add files or browse this device.",image:"RecentTab",caption:"Browse this device") { desk.push(.device) }
                } else {
                    let items = order.apply(desk.recentItems)
                    LazyVStack(spacing:1) {
                        ForEach(items) { entry in
                            if entry.id != items.first?.id { Divider() }
                            FileLine(item:entry,open:{
                                if entry.folder, let node = entry.node { desk.push(.drive(node,entry.name)) }
                                else { desk.show(entry,in:items) }
                            },more:{options = entry})
                        }
                    }
                }
                if desk.collectionIssue {
                    Notice("Couldn’t load collections",image:"FolderMark") { Task { await desk.loadCollections() } }
                } else if !desk.collections.isEmpty {
                    Text("Shared collections").font(.footnote.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(desk.collections) { item in
                        FileLine(item:item,open:{ if let code = item.source { desk.push(.incoming(code)) } })
                    }
                }
            }.gutters().frame(maxWidth:820).frame(maxWidth:.infinity).padding(.top,12).padding(.bottom,22)
        }.refreshable { await desk.refreshHome() }
            .sheet(item:$options) { item in ItemActions(item:item).environment(desk) }
            .fileImporter(isPresented:$picking,allowedContentTypes:[.data],allowsMultipleSelection:true) { result in
                if case .success(let files) = result { Task { await desk.importFiles(files,uploadTo:0) } }
            }
    }
}

private struct SearchEntry: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        HStack(spacing:10) {
            Button { desk.push(.search) } label: {
                HStack(spacing:10) {
                    Glyph("Search",20)
                    if !size.isAccessibilitySize { Text("Search files") }
                    Spacer(minLength:0)
                }.foregroundStyle(Color.muted).frame(minHeight:46).contentShape(Rectangle())
            }.accessibilityLabel("Search shared files")
            Divider().frame(height:22)
            Button("Paste") {
                desk.paste = UIPasteboard.general.string ?? ""
                desk.push(.search)
            }.fontWeight(.semibold).foregroundStyle(Color.action).frame(minHeight:46)
        }.padField()
    }
}

struct LocationsRow: View {
    @Environment(Desk.self) var desk
    @Environment(\.dynamicTypeSize) var size
    var body: some View {
        if desk.online && size < .xxLarge {
            HStack(alignment:.top,spacing:20) {
                drive
                Divider()
                device
            }.fixedSize(horizontal:false,vertical:true)
        } else {
            VStack(alignment:.leading,spacing:20) {
                if desk.online { drive }
                device
            }
        }
    }
    private var drive: some View {
        let free = desk.verified ? desk.storage.available : nil
        return location("DriveMark","My drive",free.map { bytes($0) + " free" } ?? "Cloud storage",.drive(0,"My drive"))
    }
    private var device: some View {
        let count = desk.devices.count
        return location("DeviceMark","On this device",count == 1 ? "1 file" : "\(count) files",.device)
    }
    private func location(_ image: String,_ title: String,_ detail: String,_ page: Page) -> some View {
        let stacked = desk.online && size < .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment:.leading,spacing:9))
                             : AnyLayout(HStackLayout(alignment:.center,spacing:14))
        return Button { desk.push(page) } label: {
            layout {
                Glyph(image,48).foregroundStyle(page == .device ? Color.ink : Color.coral)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.headline)
                    Text(detail).font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
                }
            }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
                .contentShape(Rectangle())
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
struct TransferLink: View {
    @Environment(Desk.self) var desk
    var body: some View {
        Button { desk.push(.transfers) } label: {
            HStack {
                Glyph("Transfer")
                Text("Transfers").font(.headline)
                Spacer()
                if desk.transfers.pending > 0 { Text("\(desk.transfers.pending) in progress").font(.footnote).foregroundStyle(Color.action) }
                Glyph("Back",14).rotationEffect(.degrees(180)).foregroundStyle(Color.muted)
            }.frame(minHeight:52).contentShape(Rectangle())
        }
    }
}
struct Locations: View {
    @Environment(Desk.self) var desk
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if desk.online { SearchEntry() }
                LocationsRow().padding(.vertical,10)
                Divider()
                TransferLink()
                Divider()
                ActionRow("Reviews",icon:"Edit",detail:"Read your notes or export a CSV.") { desk.push(.proof) }
                if desk.online {
                    Divider()
                    ActionRow("Shared by me",icon:"Links") { desk.tab = .links }
                    Divider()
                    StorageInfo()
                }
            }.padding(.vertical,16).gutters().frame(maxWidth:760).frame(maxWidth:.infinity)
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
                        if !desk.record.searches.isEmpty {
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
                        else if files.isEmpty { Notice("No results","Try another file name or paste a shared URL.",image:"Search") }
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

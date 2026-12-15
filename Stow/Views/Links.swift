import SwiftUI

struct HistoryView: View {
    let returnTo: Tab
    @Environment(Desk.self) var desk
    @State private var selection = Set<String>()
    @State private var confirm = false
    @State private var detail: SharedLink?
    @State private var failure: String?
    var shelf: LinkShelf { desk.sharing }
    var all: Set<String> { Set(shelf.history.map(\.id)) }
    var body: some View {
        VStack(spacing:10) {
            HStack(spacing:6) {
                Tap("Back","Back") {
                    selection = []
                    desk.tab = returnTo
                }
                if desk.online {
                    if desk.member == false {
                        Text("\(shelf.activeCount) of \(desk.limits.links) active").font(.subheadline).foregroundStyle(Color.muted)
                    } else if !shelf.history.isEmpty {
                        Text("\(shelf.activeCount) active").font(.subheadline).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength:0)
                    Tap("Upload","Share files") { desk.push(.outgoing(0,"My drive")) }
                    Button(selection == all && !all.isEmpty ? "Clear" : "All") { selection = selection == all ? [] : all }
                        .disabled(all.isEmpty).foregroundStyle(all.isEmpty ? Color.muted : Color.action)
                        .font(.headline).frame(minWidth:44,minHeight:44)
                } else { Spacer() }
            }.gutters().padding(.top,6).controlBand()
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    if !desk.online { Notice("Sign in to share files","You can share items from My drive.",image:"DriveMark") }
                    else if shelf.working && shelf.history.isEmpty { ProgressView().frame(maxWidth:.infinity) }
                    else if let issue = shelf.errorText { Notice(issue,image:"Links") { Task { await refresh() } } }
                    else if shelf.history.isEmpty {
                        Notice("Nothing shared yet","Choose files or folders from My drive.",image:"FolderMark",caption:"Share files") {
                            desk.push(.outgoing(0,"My drive"))
                        }
                    }
                    LazyVStack(spacing:0) {
                        ForEach(shelf.history) { link in
                            linkRow(link)
                            Divider()
                        }
                    }
                }.gutters().frame(maxWidth:820).frame(maxWidth:.infinity)
            }.refreshable { await refresh() }
        }
        .safeAreaInset(edge:.bottom) {
            if !selection.isEmpty {
                HStack {
                    Button("Cancel") { selection = [] }.frame(minHeight:48)
                    MainAction(selection.count == 1 ? "Stop sharing" : "Stop sharing (\(selection.count))",destructive:true) {
                        failure = nil; confirm = true
                    }
                }.gutters().controlBand()
            }
        }
        .onChange(of:selection) { _, selected in shelf.editing = !selected.isEmpty }
        .task(id:desk.tab) { if desk.tab == .links { await refresh() } }
        .sheet(item:$detail) { link in LinkResult(link:link,created:false) }
        .sheet(isPresented:$confirm) { confirmation }
    }
    private func linkRow(_ link: SharedLink) -> some View {
        let count = link.count == 1 ? "1 file" : "\(link.count) files"
        let date = link.created?.formatted(.dateTime.month(.abbreviated).day()) ?? link.url.host ?? ""
        return HStack {
            Button { if selection.isEmpty { detail = link } else { toggle(link.id) } } label: {
                HStack(spacing:14) {
                    Glyph("Links",20).foregroundStyle(Color.muted).frame(width:28)
                    VStack(alignment:.leading,spacing:5) {
                        Text(link.title).font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle)
                        Text(link.usable ? "\(count)  ·  \(date)" : "Inactive")
                            .font(.footnote).foregroundStyle(Color.muted)
                    }.multilineTextAlignment(.leading)
                    Spacer()
                }.frame(minHeight:64).contentShape(Rectangle())
            }
            Button { toggle(link.id) } label: { SelectionDot(on:selection.contains(link.id)) }
                .accessibilityLabel((selection.contains(link.id) ? "Deselect " : "Select ") + link.title)
        }
    }
    private var confirmation: some View {
        Panel("Stop sharing?") {
            Text("Anyone using the selected links will lose access. Your files will stay in My drive.")
            if let failure { Text(failure).foregroundStyle(Color.risk) }
            MainAction("Stop sharing",destructive:true) {
                Task {
                    do { try await shelf.remove(selection,api:desk.api); confirm = false }
                    catch { failure = "Some files are still shared. Check the remaining selection." }
                    selection.formIntersection(all)
                }
            }.disabled(shelf.working)
            MainAction("Cancel",secondary:true) { confirm = false }
        }
    }
    func refresh() async { if desk.online { await shelf.refresh(desk.api); selection.formIntersection(all) } }
    func toggle(_ key: String) { if !selection.insert(key).inserted { selection.remove(key) } }
}

struct PublisherView: View {
    let parent: Int64
    let title: String
    @Environment(Desk.self) var desk
    @State private var items = [Entry]()
    @State private var selected = Set<String>()
    @State private var grid = false
    @State private var ascending = true
    @State private var waiting = true
    @State private var issue: String?
    @State private var created: SharedLink?
    @State private var finished = false
    @State private var loaded = false
    var all: Set<String> { Set(items.map(\.id)) }
    var ordered: [Entry] { items.sorted { $0.name.localizedStandardCompare($1.name) == (ascending ? .orderedAscending : .orderedDescending) } }
    var body: some View {
        VStack(spacing:12) {
            BackBar(title) {
                Button(ascending ? "Name (A–Z)" : "Name (Z–A)") { ascending.toggle() }
                    .font(.subheadline).foregroundStyle(Color.muted).frame(minHeight:44)
                Spacer(minLength:0)
                Tap(grid ? "List" : "Grid","Change layout") { grid.toggle() }
                Button(selected == all && !all.isEmpty ? "Clear" : "All") { selected = selected == all ? [] : all }
                    .foregroundStyle(Color.action).frame(minWidth:44,minHeight:44)
            }
            ScrollView {
                VStack(spacing:14) {
                    if parent != 0 {
                        FolderPath(name:desk.inventory.contains(where:{ $0.node == parent }) ? desk.breadcrumb(parent) : title)
                    }
                    if waiting { ProgressView() }
                    if let issue { Notice(issue, image:"Links") { Task { await load() } } }
                    else if !waiting && items.isEmpty { Notice("This folder is empty","Upload a file to share it.") }
                    AdaptiveFiles(items:ordered,grid:grid,selected:selected,open:{ item in
                        if item.folder, let node = item.node { desk.push(.outgoing(node,item.name)) }
                        else { toggle(item) }
                    },select:toggle)
                }.gutters()
            }.refreshable { await load() }
        }.safeAreaInset(edge:.bottom) {
            VStack(spacing:10) {
                if desk.member == false && desk.sharing.activeCount >= desk.limits.links {
                    Button("Sharing limit reached · View Plus plans") { desk.push(.plus) }.foregroundStyle(Color.action)
                }
                Text("Anyone with the link can open the selected items.").foregroundStyle(Color.muted).font(.footnote)
                MainAction(desk.sharing.working ? "Preparing…" : selected.isEmpty ? "Share" : "Share (\(selected.count))") {
                    Task {
                        do {
                            created = try await desk.sharing.publish(items.filter { selected.contains($0.id) },desk:desk)
                            finished = true
                        } catch { issue = error.localizedDescription }
                    }
                }.disabled(desk.sharing.working || waiting || selected.isEmpty || issue != nil)
            }.gutters().padding(.vertical,8).background(Color.page).controlBand()
        }.task { if !loaded { await load() } }
        .sheet(item:$created,onDismiss:{
            if finished {
                while case .some(.outgoing(_, _)) = desk.path.last { desk.pop() }
                desk.tab = .links
            }
        }) { link in LinkResult(link:link,created:true) }
    }
    func toggle(_ item: Entry) { if !selected.insert(item.id).inserted { selected.remove(item.id) } }
    func load() async {
        waiting = true
        defer { waiting = false }
        do {
            items = try await desk.api.tree(parent)
            if !loaded, let id = desk.sharing.preselection {
                selected = [id]
                desk.sharing.preselection = nil
            }
            loaded = true
            selected.formIntersection(all)
            issue = nil
            await desk.sharing.refresh(desk.api)
        } catch { issue = "Could not load the folder" }
    }
}

struct LinkResult: View {
    let link: SharedLink
    let created: Bool
    @Environment(\.dismiss) var dismiss
    @State private var copied = false
    @State private var share = false
    var body: some View {
        Panel(created ? "Ready to share" : link.title) {
            if link.usable {
                Text(copied ? "Copied to clipboard" : "Anyone with this link can open the shared files.").font(.subheadline).foregroundStyle(Color.muted)
                HStack {
                    Glyph("Links",21).foregroundStyle(Color.action)
                    Text(link.url.absoluteString).lineLimit(2).truncationMode(.middle).font(.subheadline)
                    Spacer()
                    Tap("Copy","Copy link") { UIPasteboard.general.string = link.url.absoluteString; copied = true }
                }.padField()
                MainAction("Share…") { share = true }
            } else { Text("These files are no longer shared.") }
            MainAction("Done",secondary:true) { dismiss() }
        }.sheet(isPresented:$share) { SharePanel(items:[link.url]) }
    }
}

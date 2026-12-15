import SwiftUI

struct HistoryView: View {
    let returnTo: Tab
    @Environment(Desk.self) var desk
    @State private var selection = Set<String>()
    @State private var loadedHistory = false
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
                }.background(Color.well,in:.circle)
                if desk.online && !shelf.history.isEmpty {
                    if desk.member == false {
                        Text("\(shelf.activeCount) of \(desk.limits.links) active").font(.subheadline).foregroundStyle(Color.muted)
                    } else {
                        Text("\(shelf.activeCount) active").font(.subheadline).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength:0)
                    Tap("Upload","Share files") { desk.push(.outgoing(0,"My drive")) }
                    Button(selection == all ? "Clear" : "All") { selection = selection == all ? [] : all }
                        .foregroundStyle(Color.action)
                        .font(.headline).frame(minWidth:44,minHeight:44)
                } else {
                    Spacer()
                    if desk.online && shelf.errorText != nil {
                        Tap("Upload","Share files") { desk.push(.outgoing(0,"My drive")) }
                    }
                }
            }.gutters().padding(.top,6).controlBand()
            Group {
                if shelf.history.isEmpty {
                    EmptyPage {
                        if !desk.online {
                            Notice("Sign in to share files","You can share items from My drive.",image:"DriveMark")
                        } else if !loadedHistory || shelf.working {
                            ProgressView().accessibilityLabel("Loading shared files")
                        } else if let issue = shelf.errorText {
                            Notice(issue,image:"Links") { Task { await refresh() } }
                        } else {
                            EmptyState("EmptyFlight","Nothing shared yet","Choose files or folders from My drive.",
                                       featured:true,caption:"Share files") { desk.push(.outgoing(0,"My drive")) }
                        }
                    }
                } else {
                    ScrollView {
                        if let issue = shelf.errorText { Notice(issue,image:"Links") { Task { await refresh() } } }
                        LazyVStack(spacing:0) {
                            ForEach(shelf.history) { link in
                                if link.id != shelf.history.first?.id { Divider() }
                                linkRow(link)
                            }
                        }.paperGroup().gutters().frame(maxWidth:820).frame(maxWidth:.infinity)
                    }
                }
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
        .task(id:desk.tab) {
            if desk.tab == .links {
                await refresh()
                loadedHistory = true
            }
        }
        .sheet(item:$detail) { link in LinkResult(link:link,created:false) }
        .sheet(isPresented:$confirm) { confirmation }
    }
    private func linkRow(_ link: SharedLink) -> some View {
        let count = link.count == 1 ? "1 file" : "\(link.count) files"
        let date = link.created?.formatted(.dateTime.month(.abbreviated).day()) ?? link.url.host ?? ""
        return HStack {
            Button { if selection.isEmpty { detail = link } else { toggle(link.id) } } label: {
                HStack(spacing:14) {
                    Glyph("Links",18).foregroundStyle(link.usable ? Color.action : Color.muted)
                        .frame(width:36,height:36).background(link.usable ? Color.leaf : Color.well,in:.circle)
                    VStack(alignment:.leading,spacing:5) {
                        Text(link.title).font(.callout.weight(.semibold)).lineLimit(2).truncationMode(.middle)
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
                if items.isEmpty {
                    Spacer()
                } else {
                    Button(ascending ? "Name (A–Z)" : "Name (Z–A)") { ascending.toggle() }
                        .font(.subheadline).foregroundStyle(Color.muted).frame(minHeight:44)
                    Spacer(minLength:0)
                    Tap(grid ? "List" : "Grid","Change layout") { grid.toggle() }
                    Button(selected == all ? "Clear" : "All") { selected = selected == all ? [] : all }
                        .foregroundStyle(Color.action).frame(minWidth:44,minHeight:44)
                }
            }
            if parent != 0 {
                FolderPath(name:desk.inventory.contains(where:{ $0.node == parent }) ? desk.breadcrumb(parent) : title).gutters()
            }
            Group {
                if loaded && !waiting && issue == nil && items.isEmpty {
                    EmptyPage {
                        EmptyState("EmptyDirectory","This folder is empty","Upload a file before sharing it.",
                                   featured:true,caption:"Open folder") { desk.push(.drive(parent,title)) }
                    }
                } else {
                    ScrollView {
                        VStack(spacing:14) {
                            if waiting { ProgressView() }
                            if let issue { Notice(issue, image:"Links") { Task { await load() } } }
                            AdaptiveFiles(items:ordered,grid:grid,selected:selected,open:{ item in
                                if item.folder, let node = item.node { desk.push(.outgoing(node,item.name)) }
                                else { toggle(item) }
                            },select:toggle)
                        }.gutters()
                    }
                }
            }.refreshable { await load() }
        }.safeAreaInset(edge:.bottom) {
            if !items.isEmpty {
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
            }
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
                MainAction("Share") { share = true }
            } else { Text("These files are no longer shared.") }
            MainAction("Done",secondary:true) { dismiss() }
        }.sheet(isPresented:$share) { SharePanel(items:[link.url]) }
    }
}

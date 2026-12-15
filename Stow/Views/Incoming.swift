import SwiftUI

struct Incoming: View {
    let code: String
    @Environment(Desk.self) var desk
    @State private var name = "Shared files"
    @State private var items: [Entry] = []
    @State private var excluded = Set<String>()
    @State private var target: Int64 = 0
    @State private var grid = true
    @State private var loading = true
    @State private var busy = false
    @State private var loaded = false
    @State private var failure: String?
    @State private var modal: Step?
    @State private var quote: Quote?
    @State private var intended: Entry?
    @State private var writeIssue: String?
    @State private var recheck = false
    @State private var committing = false
    enum Step: String, Identifiable { case prompt, target, capacity; var id: String { rawValue } }
    var selected: [Entry] { items.filter { !excluded.contains($0.id) } }
    var ids: Set<String> { Set(selected.map(\.id)) }
    var body: some View {
        let canSelect = loaded && failure == nil && !items.isEmpty
        VStack(spacing:8) {
            BackBar(name) {
                if canSelect {
                    Text("\(selected.count) selected").font(.subheadline).foregroundStyle(Color.muted)
                }
                Spacer(minLength:0)
                if canSelect {
                    Tap(grid ? "List" : "Grid","Change layout") { grid.toggle() }
                    Button(selected.count == items.count ? "Clear" : "All") {
                        excluded = selected.count == items.count ? Set(items.map(\.id)) : []
                        intended = nil
                    }.foregroundStyle(Color.action).fontWeight(.medium).frame(minWidth:44,minHeight:44)
                }
            }
            if !loading && failure == nil && !name.isEmpty && name != "Shared files" {
                FolderPath(name:name).gutters()
            }
            Group {
                if loaded && !loading && failure == nil && items.isEmpty {
                    EmptyPage {
                        EmptyState("EmptyDirectory","This folder is empty","There’s nothing to save yet.",
                                   featured:true,caption:"Refresh") { Task { await load() } }
                    }
                } else {
                    ScrollView {
                        VStack(alignment:.leading,spacing:16) {
                            if loading { ProgressView().frame(maxWidth:.infinity).padding() }
                            if let failure {
                                Notice(failure) { Task { await load() } }
                            } else if !loading {
                                if items.count == 1 && items.first?.video == true {
                                    Text("Save this video to My drive to watch it.").foregroundStyle(Color.muted)
                                }
                                AdaptiveFiles(items:items,grid:grid,selected:ids,open:open,select:{ entry in
                                    intended = nil
                                    if !excluded.insert(entry.id).inserted { excluded.remove(entry.id) }
                                })
                            }
                        }.gutters()
                    }
                }
            }.refreshable { if !busy { await load() } }
        }
        .safeAreaInset(edge:.bottom) {
            if canSelect {
                VStack(alignment:.leading,spacing:8) {
                    Text("Save to").stamp()
                    Button { modal = .target } label: {
                        HStack {
                            PrintArt("PineFolder").frame(width:47)
                            VStack(alignment:.leading,spacing:3) {
                                Text(desk.breadcrumb(target)).font(.headline).lineLimit(2).truncationMode(.middle)
                                Text("\(bytes(try? sumBytes(selected.map(\.size)))) required  ·  \(bytes(desk.storage.available)) available")
                                    .font(.footnote).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Glyph("Back",14).rotationEffect(.degrees(180))
                        }.multilineTextAlignment(.leading).padding(.vertical,6).paperGroup()
                    }
                    if let writeIssue { Text(writeIssue).font(.footnote).foregroundStyle(Color.risk) }
                    MainAction(busy ? "Checking space…" : selected.isEmpty ? "Save" : "Save (\(selected.count))") { intended = nil; prepare() }
                        .disabled(selected.isEmpty || busy)
                }.padding(.vertical,8).gutters().background(Color.page).controlBand()
            }
        }
        .disabled(busy && modal == nil)
        .sheet(item:$modal) { step in
            switch step {
            case .target:
                FolderPicker(title:"Save to",button:"Choose folder",desk:desk) { id in target = id; modal = nil }
            case .prompt:
                if let intended {
                    Panel("Save to open this file") {
                        Thumb(item:intended,large:true).frame(maxHeight:145)
                        Text(intended.name).font(.headline)
                        MainAction("Save to My drive") { modal = nil; prepare() }
                        if desk.member == false { MainAction("View Plus plans",secondary:true) { modal = nil; desk.push(.plus) } }
                        MainAction("Cancel",secondary:true) { modal = nil }
                    }
                }
            case .capacity: if let quote { capacityPanel(quote) }
            }
        }.task {
            if !loaded { await load() }
            else if recheck { recheck = false; prepare() }
        }
    }
    func capacityPanel(_ offer: Quote) -> some View {
        Panel(offer.fits ? "Ready to save" : "More space needed") {
            Text("\(bytes(offer.total)) required  ·  \(bytes(offer.available)) available")
            if desk.member == false {
                Text("Plus includes 10 TB, faster transfers and no ads.").foregroundStyle(Color.muted)
                MainAction("View Plus plans") { recheck = true; modal = nil; desk.push(.plus) }
            }
            if offer.fits {
                MainAction("Save files",secondary:true) { modal = nil; save(offer) }
            } else {
                if desk.ads.canReward {
                    MainAction("Watch an ad for \(bytes(desk.limits.reward))",secondary:true) {
                        modal = nil
                        Task {
                            try? await Task.sleep(for:.milliseconds(480))
                            await desk.ads.reward()
                            if desk.path.last == .incoming(code) { prepare() }
                        }
                    }
                    Text("Temporary space resets at 04:00 UTC.").font(.footnote)
                }
                Button("Check space again") { modal = nil; prepare() }.frame(minHeight:44)
            }
            MainAction("Cancel",secondary:true) { modal = nil }
        }
    }
    func load() async {
        loading = true
        defer { loading = false }
        do {
            (name,items) = try await desk.api.incoming(code)
            failure = nil
            loaded = true
            try await desk.reloadInventory()
        } catch is CancellationError {} catch { failure = (error as? Issue)?.description ?? "Could not open the share" }
    }
    func open(_ file: Entry) {
        if file.folder {
            if let link = file.source { desk.push(.incoming(link)) }
            else { desk.report(Issue.invalid) }
        } else if (try? desk.granted(file)) != nil { desk.show(file,in:items) }
        else {
            intended = file
            modal = .prompt
        }
    }
    func prepare() {
        guard !busy else { return }
        busy = true
        writeIssue = nil
        let candidates = intended.map { [$0] } ?? selected
        Task {
            defer { if !committing { busy = false } }
            do {
                if desk.member == nil { await desk.updateProfile() }
                let result = try await desk.plan(candidates,target:target)
                guard desk.path.last == .incoming(code) else { return }
                quote = result
                if desk.member == true && result.fits { save(result) }
                else { modal = .capacity }
            } catch { writeIssue = error.localizedDescription }
        }
    }
    func save(_ result: Quote) {
        guard !committing else { return }
        busy = true
        committing = true
        Task {
            defer { busy = false; committing = false }
            do {
                try await desk.commit(result) { file in
                    for item in items where item.virtual == file.virtual { excluded.insert(item.id) }
                }
                if let intended, desk.path.last == .incoming(code), (try? desk.granted(intended)) != nil {
                    desk.show(intended,in:items)
                }
                intended = nil
            } catch { writeIssue = error.localizedDescription }
        }
    }
}

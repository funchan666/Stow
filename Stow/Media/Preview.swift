import SwiftUI
import AVKit
import QuickLook
import ImageIO

enum LocalPhoto {
    static func decode(_ url: URL, pixels: Int) async -> UIImage? {
        guard url.isFileURL, !Task.isCancelled else { return nil }
        let task = Task.detached(priority:pixels > 1024 ? .userInitiated : .utility) { () -> UIImage? in
            guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }
            let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:pixels,kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceShouldCacheImmediately:true]
            guard !Task.isCancelled, let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
            return UIImage(cgImage:image)
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: { task.cancel() }
    }
}

struct PreviewQueue: Identifiable {
    let id = UUID()
    let items: [Entry]
    let index: Int
}

struct PreviewScreen: View {
    let queue: PreviewQueue
    @State private var index: Int
    @State private var asset: URL?
    @State private var picture: UIImage?
    @State private var requestID = UUID()
    @GestureState private var pull: CGFloat = 0
    @Namespace private var pocket
    @State private var stream: Loopback?
    @State private var player: AVPlayer?
    @State private var activeID: String?
    @State private var problem: String?
    @State private var note = false
    @State private var uiVisible = true
    @State private var hint: String?
    @State private var teaching = false
    @State private var peek: CGFloat = 0
    @State private var invited = false
    @State private var played = false
    @State private var prompt = false
    @State private var loadedAt = Date()
    @Environment(Desk.self) var desk
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) var voiceOver
    @Environment(\.accessibilityReduceMotion) var reduce
    // The initial selection seeds a new presentation only. Paging owns it afterwards.
    init(queue: PreviewQueue) { self.queue = queue; self.index = queue.index }
    var file: Entry { queue.items[index] }
    private var direction: Int {
        if pull != 0 { return pull > 0 ? 1 : -1 }
        return index + 1 < queue.items.count ? 1 : -1
    }
    private var destination: Entry? {
        guard (pull != 0 || teaching), queue.items.indices.contains(index + direction) else { return nil }
        return queue.items[index + direction]
    }
    private var document: Bool { asset != nil && picture == nil && player == nil }

    var body: some View {
        GeometryReader { geometry in
            let threshold = turnDistance(geometry.size)
            let ready = destination != nil && abs(pull) >= threshold
            ZStack {
                Color.page.ignoresSafeArea()
                stage.offset(y:stageTravel(threshold))
                    .animation(reduce || pull != 0 ? nil : .snappy(duration:0.24),value:pull == 0)
                if let hint, pull == 0 && !teaching {
                    Text(hint).font(.callout.bold()).padding().background(Color.paper,in:.rect(cornerRadius:10))
                        .frame(maxHeight:.infinity,alignment:.top).padding(.top,12).allowsHitTesting(false)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay(alignment:direction == 1 ? .top : .bottom) {
                    if let destination, !voiceOver {
                        FilePocket(item:destination, pocket:pocket, down:direction == 1, edgeOnly:document, ready:ready,
                                   progress:reduce ? 1 : pull == 0 ? peek : min(1,abs(pull)/threshold))
                            .id(destination.id)
                            .padding(.horizontal,12)
                            .offset(y:invitationTravel(threshold))
                            .opacity(reduce || pull != 0 ? 1 : min(1,peek * 3))
                            .controlBand()
                            .transition(.opacity)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .animation(reduce || pull != 0 ? nil : .easeOut(duration:0.16),value:destination?.id)
                .sensoryFeedback(.selection,trigger:ready) { wasReady, isReady in !wasReady && isReady }
                .contentShape(Rectangle())
                .clipped()
                .simultaneousGesture(paging(in:geometry.size))
                .onChange(of:pull != 0) { _, moving in
                    if moving { teaching = false; hint = nil; loadedAt = Date() }
                }
                .simultaneousGesture(TapGesture().onEnded { teaching = false; uiVisible = true; loadedAt = Date() })
        }
        .safeAreaInset(edge:.top,spacing:0) {
            if uiVisible || voiceOver || player == nil {
                HStack(spacing:4) {
                    Tap("Close","Close preview") { dismiss() }.background(Color.well,in:.circle)
                    VStack(alignment:.leading,spacing:3) {
                        Text(file.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        Text("\(index+1) / \(queue.items.count)").monospacedDigit().font(.caption).foregroundStyle(Color.muted)
                    }
                    .padding(.leading,7)
                    Spacer(minLength:0)
                    if file.node != nil || file.local != nil {
                        StarControl(item:file,compact:true)
                    }
                    Tap("Edit","Review file") { teaching = false; player?.pause(); note = true }
                        .foregroundStyle(Color.action).background(Color.leaf,in:.circle)
                }.gutters().padding(.vertical,4).background(Color.page).controlBand()
            }
        }
        .safeAreaInset(edge:.bottom,spacing:0) {
            if uiVisible || voiceOver || player == nil {
                HStack(spacing:8) {
                    Tap("Back","Previous") { step(-1) }
                        .background(Color.well,in:.circle).disabled(index == 0).opacity(index == 0 ? 0.4 : 1)
                    Spacer(minLength:0)
                    Button {
                        teaching = false
                        player?.pause()
                        note = true
                    } label: {
                        Text(desk.record.proof[file.id]?.decision ?? "Review file")
                            .optionLabel(selected:desk.record.proof[file.id] == nil)
                    }
                    Spacer(minLength:0)
                    Tap("Back","Next") { step(1) }.rotationEffect(.degrees(180))
                        .background(Color.well,in:.circle)
                        .disabled(index == queue.items.count-1).opacity(index == queue.items.count-1 ? 0.4 : 1)
                }.padding(.vertical,8).gutters().frame(maxWidth:580)
                    .frame(maxWidth:.infinity).background(Color.page).controlBand()
            }
        }.foregroundStyle(Color.ink).background(Backdrop()).preferredColorScheme(.light)
        .task(id:file.id) { await prepare() }
        .task(id:teaching) {
            guard teaching else { return }
            do {
                try await Task.sleep(for:.milliseconds(180))
                withAnimation(reduce ? nil : .smooth(duration:0.58)) { peek = 0.9 }
                try await Task.sleep(for:.milliseconds(1850))
                desk.record.tutorial = true
                withAnimation(reduce ? nil : .easeIn(duration:0.28)) { peek = 0 }
                try await Task.sleep(for:.milliseconds(300))
                teaching = false
            } catch { return }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(400)) } catch { break }
                guard let player else { continue }
                if player.timeControlStatus == .playing {
                    if file.video && !played { played = true; desk.ads.queueInterstitial() }
                    inviteTurn()
                    if Date().timeIntervalSince(loadedAt) > 3 && !voiceOver && pull == 0 && !teaching { uiVisible = false }
                } else { uiVisible = true }
                if player.currentItem?.status == .failed { problem = "This file could not be played."; stop() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.AVPlayerItemDidPlayToEndTime)) { notification in
            guard let player, let ended = notification.object as? AVPlayerItem, player.currentItem === ended else { return }
            player.seek(to:.zero)
            if desk.record.loop { player.play() }
        }
        .onDisappear { requestID = UUID(); stop() }
        .sheet(isPresented:$note) { ReviewEditor(item:file).environment(desk) }
    }
    @ViewBuilder var stage: some View {
        if prompt {
            VStack(spacing:16) {
                Thumb(item:file,large:true).frame(maxHeight:200)
                Text("Save this file to My drive to open it.").font(.headline)
                MainAction("Return to shared files") { dismiss() }
            }.gutters()
        } else if let problem {
            Notice(problem) { Task { await prepare() } }
        } else if let player {
            NativePlayer(player:player)
        } else if let asset {
            if let picture {
                Image(uiImage:picture).resizable().scaledToFit()
            } else if QLPreviewController.canPreview(asset as NSURL) {
                DocumentPreview(url:asset).id(asset)
            } else { Notice("Preview unavailable for this file type") }
        } else {
            VStack(spacing:14) {
                PocketFile(item:file,pocket:pocket)
                    .frame(width:128,height:96)
                if let task = desk.transfers.rows.first(where: { !$0.uploading && $0.item.id == file.id && $0.state == .running }),
                   let total = task.total, total > 0 {
                    ProgressView(value:Double(min(total,task.transferred)),total:Double(total)).frame(maxWidth:180)
                    Text("\(bytes(task.transferred)) of \(bytes(total))").font(.footnote.monospacedDigit())
                } else {
                    ProgressView().accessibilityLabel("Opening file")
                }
            }
            .id(file.id)
        }
    }
    private func inviteTurn() {
        guard queue.items.count > 1, !desk.record.tutorial, !invited, !note, !voiceOver, pull == 0 else { return }
        invited = true
        teaching = true
    }
    private func turnDistance(_ size: CGSize) -> CGFloat { min(88,max(52,size.height * 0.12)) }
    private func stageTravel(_ threshold: CGFloat) -> CGFloat {
        guard !reduce, pull != 0 else { return 0 }
        let stretch = min(1.38,abs(pull)/threshold)
        return CGFloat(direction) * stretch * threshold * (destination == nil ? 0.24 : 0.82)
    }
    private func invitationTravel(_ threshold: CGFloat) -> CGFloat {
        if reduce { return CGFloat(direction) * 8 }
        let fraction = pull == 0 ? peek : min(1,abs(pull)/threshold)
        return CGFloat(direction) * (fraction * 44 - 30)
    }
    private func paging(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance:18)
            .updating($pull) { drag, offset, _ in
                guard canTurn(drag,in:size) else { return }
                offset = drag.translation.height
            }
            .onEnded { drag in
                guard canTurn(drag,in:size), abs(drag.translation.height) >= turnDistance(size) else { return }
                if queue.items.indices.contains(index + (drag.translation.height > 0 ? 1 : -1)) {
                    desk.record.tutorial = true
                }
                step(drag.translation.height > 0 ? 1 : -1)
            }
    }
    private func canTurn(_ drag: DragGesture.Value,in size: CGSize) -> Bool {
        guard queue.items.count > 1, !note, !voiceOver,
              abs(drag.translation.height) > abs(drag.translation.width) * 1.6 else { return false }
        if player != nil && drag.startLocation.y > size.height - min(110,size.height * 0.3) { return false }
        if document {
            return min(drag.startLocation.x,size.width-drag.startLocation.x) <= 48
        }
        return true
    }
    func flash(_ label: String) {
        hint = label
        Task { try? await Task.sleep(for:.seconds(2)); if hint == label { hint = nil; teaching = false } }
    }
    func step(_ offset: Int) {
        let next = index + offset
        guard queue.items.indices.contains(next) else { flash(offset > 0 ? "Last file" : "First file"); return }
        requestID = UUID()
        stop()
        asset = nil
        picture = nil
        invited = true
        teaching = false
        hint = nil
        problem = nil
        prompt = false
        uiVisible = true
        withAnimation(reduce ? nil : .snappy(duration:0.27)) { index = next }
    }
    func stop() {
        if let player, let activeID {
            let time = player.currentTime().seconds
            if time.isFinite && time >= 0 { desk.record.progress[activeID] = time }
            player.pause()
            player.replaceCurrentItem(with:nil)
        }
        player = nil
        stream?.stop()
        stream = nil
        activeID = nil
    }
    func prepare() async {
        let request = UUID()
        requestID = request
        let entry = file
        problem = nil
        prompt = false
        do {
            let address: URL
            var localServer: Loopback?
            if entry.local != nil {
                let local = try desk.localURL(entry)
                if local.pathExtension == "m3u8", entry.local?.hasPrefix("Offline/") == true {
                    let server = try Loopback(manifest:local)
                    localServer = server
                    address = try await server.playURL()
                } else { address = local }
            } else {
                try await desk.reloadInventory()
                guard requestID == request, !Task.isCancelled else { return }
                if entry.node == nil, (try? desk.granted(entry)) == nil { prompt = true; return }
                let source = try await desk.media(entry)
                if (source.video || source.audio), let media = source.stream ?? source.file { address = media }
                else { address = try await desk.transfers.cached(source,desk:desk) }
                _ = try desk.granted(entry)
            }
            try Task.checkCancellation()
            guard file.id == entry.id, requestID == request else { return }
            stream = localServer
            activeID = entry.id
            desk.mark(entry)
            if entry.video || entry.audio {
                try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
                let av = AVPlayer(url:address)
                av.defaultRate = desk.record.speed
                if let time = desk.record.progress[entry.id], time > 1 { av.seek(to:CMTime(seconds:time,preferredTimescale:600)) }
                player = av
                loadedAt = Date()
                av.play()
            } else {
                if entry.photo {
                    let photo = await LocalPhoto.decode(address,pixels:3072)
                    guard requestID == request, !Task.isCancelled else { return }
                    picture = photo
                }
                asset = address
                if picture != nil || QLPreviewController.canPreview(address as NSURL) { inviteTurn() }
            }
        } catch {
            if file.id == entry.id && requestID == request && !Task.isCancelled { problem = (error as? Issue)?.description ?? "Could not open this file" }
        }
    }
}
private struct PocketFile: View {
    let item: Entry
    let pocket: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Group {
            if reduce { artwork }
            else { artwork.matchedGeometryEffect(id:item.id,in:pocket) }
        }.accessibilityHidden(true)
    }
    private var artwork: some View { Thumb(item:item) }
}
// The invitation and the live gesture share the very same destination and artwork.
// No second player or file transfer is started until the gesture is committed.
private struct FilePocket: View {
    let item: Entry
    let pocket: Namespace.ID
    let down: Bool
    let edgeOnly: Bool
    let ready: Bool
    let progress: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var type

    private var instruction: String {
        if ready { return "Release to open" }
        if edgeOnly { return down ? "Swipe down at the edge" : "Swipe up at the edge" }
        return down ? "Swipe down for next" : "Swipe up for previous"
    }
    var body: some View {
        HStack(spacing:10) {
            if !type.isAccessibilitySize {
                ZStack {
                    PocketFile(item:item,pocket:pocket)
                        .frame(width:43,height:39)
                        .rotationEffect(.degrees(Double(progress) * (down ? 9 : -9)))
                        .offset(x:16 * progress,y:(down ? 1 : -1) * 8 * progress)
                    PrintArt("SunFolder").frame(width:38)
                        .offset(x:-23 * progress,y:(down ? -1 : 1) * 6 * progress)
                }.frame(width:80,height:55).accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:3) {
                Text(instruction).font(.footnote.bold()).foregroundStyle(Color.action)
                    .contentTransition(.opacity).animation(reduce ? nil : .easeOut(duration:0.14),value:ready)
                Text(item.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }.layoutPriority(1)
        }
        .padding(.horizontal,16).padding(.vertical,8)
        .background(ready ? Color.leaf : Color.paper,in:.rect(cornerRadius:20))
        .shadow(color:Color.ink.opacity(0.10),radius:10,y:3)
        .frame(maxWidth:400)
    }
}
struct NativePlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let view = AVPlayerViewController()
        view.overrideUserInterfaceStyle = .light
        view.player = player
        view.allowsPictureInPicturePlayback = true
        view.videoGravity = .resizeAspect
        view.view.backgroundColor = UIColor(Color.page)
        return view
    }
    func updateUIViewController(_ controller: AVPlayerViewController,context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
struct DocumentPreview: UIViewControllerRepresentable {
    let url: URL
    final class Source: NSObject,QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController,previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
    func makeCoordinator() -> Source { Source(url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let view = QLPreviewController()
        view.overrideUserInterfaceStyle = .light
        view.dataSource = context.coordinator
        view.view.backgroundColor = UIColor(Color.page)
        return view
    }
    func updateUIViewController(_ controller: QLPreviewController,context: Context) {}
}
struct ReviewEditor: View {
    let item: Entry
    @Environment(Desk.self) var desk
    @Environment(\.dismiss) var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var decision = "Keep"
    @State private var text = ""
    var body: some View {
        Panel("Review file") {
            Text(item.name).lineLimit(2).truncationMode(.middle).foregroundStyle(Color.muted)
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(spacing:5)) : AnyLayout(HStackLayout(spacing:5))
            layout {
                ForEach(["Keep","Revise","Hold"],id:\.self) { label in
                    Button { decision = label } label: {
                        Text(label).frame(maxWidth:.infinity).optionLabel(selected:decision == label)
                    }.accessibilityAddTraits(decision == label ? .isSelected : [])
                }
            }
            TextField("Add a note (optional)",text:$text,axis:.vertical).lineLimit(2...6).padField()
            MainAction("Save review") {
                desk.record.proof[item.id] = Proof(title:item.name,decision:decision,comment:text)
                dismiss()
            }
            if desk.record.proof[item.id] != nil {
                Button("Delete review") { desk.record.proof[item.id] = nil; dismiss() }.foregroundStyle(Color.risk)
            }
        }.onAppear { if let entry = desk.record.proof[item.id] { decision = entry.decision; text = entry.comment } }
    }
}
struct ReviewList: View {
    @Environment(Desk.self) var desk
    @State private var key = "All"
    @State private var export: URL?
    var body: some View {
        VStack {
            if desk.record.proof.isEmpty {
                BackBar("Reviews") { Spacer() }
                EmptyPage {
                    EmptyState("EmptyNotes","No reviews yet","Open a file and choose Review file to add a note or decision.",
                               featured:true,caption:"Browse files") {
                        desk.path = []
                        desk.tab = .files
                    }
                }
            } else {
                BackBar("Reviews") {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:5) {
                            ForEach(["All","Keep","Revise","Hold"],id:\.self) { value in
                                Button { key = value } label: {
                                    Text(value).optionLabel(selected:key == value)
                                }
                                    .accessibilityAddTraits(key == value ? .isSelected : [])
                            }
                        }
                    }
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        let ids = desk.record.proof.keys.filter { key == "All" || desk.record.proof[$0]?.decision == key }.sorted()
                        let pool = desk.devices + desk.inventory + desk.transfers.offline
                        let files = ids.compactMap { id in pool.first(where:{ $0.id == id }) }
                        if ids.isEmpty {
                            EmptyState("EmptyNotes","No matching reviews","Try a different decision.",
                                       caption:"Show all reviews") { key = "All" }
                        }
                        ForEach(ids,id:\.self) { id in
                            if let decision = desk.record.proof[id] {
                                Button {
                                    if let item = files.first(where:{ $0.id == id }) { desk.show(item,in:files) }
                                    else { desk.message("The original file is unavailable.") }
                                } label: {
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(decision.decision).stamp()
                                        Text(decision.title).font(.book).lineLimit(2).truncationMode(.middle)
                                        if !decision.comment.isEmpty { Text(decision.comment).font(.callout).foregroundStyle(Color.muted) }
                                    }.frame(maxWidth:.infinity,alignment:.leading).multilineTextAlignment(.leading).padding(.vertical,10).paperGroup()
                                }
                            }
                        }
                    }.gutters()
                }
                MainAction("Export all reviews (.csv)") {
                    do { export = try desk.exportProof() } catch { desk.report(error) }
                }.gutters().controlBand()
            }
        }.sheet(isPresented:Binding(get:{export != nil},set:{if !$0 { export = nil }})) {
            if let export { SharePanel(items:[export]) }
        }
    }
}

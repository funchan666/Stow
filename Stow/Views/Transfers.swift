import SwiftUI
import Photos
import AVFoundation

struct TransfersView: View {
    @Environment(Desk.self) private var desk
    @State private var offline = false
    @State private var selected: Entry?
    private var queue: TransferQueue { desk.transfers }
    var body: some View {
        VStack(spacing:14) {
            BackBar("Transfers") {
                Button { offline = false } label: {
                    Text("Transfers").frame(maxWidth:.infinity).optionLabel(selected:!offline)
                }.accessibilityAddTraits(offline ? [] : .isSelected)
                Button { offline = true } label: {
                    Text("Offline").frame(maxWidth:.infinity).optionLabel(selected:offline)
                }.accessibilityAddTraits(offline ? .isSelected : [])
            }
            let empty = offline ? queue.offline.isEmpty : queue.rows.isEmpty
            if empty {
                EmptyPage {
                    if offline {
                        EmptyState("EmptyDirectory","No offline files",
                                   desk.online ? "In My drive, open a file’s menu and choose Save offline." :
                                       "Sign in to save files from My drive for offline use.",
                                   featured:true,caption:"Browse files") {
                            desk.path = []
                            desk.tab = .files
                        }
                    } else {
                        EmptyState("EmptyFlight","No transfers yet","Uploads and downloads will appear here.",
                                   featured:true,caption:"Browse files") {
                            desk.path = []
                            desk.tab = .files
                        }
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:14) {
                        if !offline && queue.rows.contains(where:{ $0.state == .complete }) {
                            Button("Clear completed") { queue.clear() }.foregroundStyle(Color.action)
                                .frame(maxWidth:.infinity,minHeight:44,alignment:.trailing)
                        }
                        if desk.member == false {
                            Button { desk.push(.plus) } label: {
                                HStack {
                                    Text("Speed up transfers with Plus").font(.subheadline.weight(.medium))
                                    Spacer()
                                    Glyph("Back",18).rotationEffect(.degrees(180))
                                }.foregroundStyle(Color.action).frame(minHeight:44).paperGroup()
                            }
                        }
                        if offline {
                            ForEach(queue.offline) { item in
                                FileLine(item:item,open:{ desk.show(item,in:queue.offline) },more:{ selected = item }).paperGroup()
                            }
                        } else {
                            ForEach(Array(queue.rows.reversed())) { job in taskView(job).paperGroup() }
                        }
                    }.gutters().frame(maxWidth:820).frame(maxWidth:.infinity)
                }
            }
        }.sheet(item:$selected) { item in OfflineActions(item:item).environment(desk) }
    }
    func taskView(_ job: Transfer) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:12) {
                Thumb(item:job.item).frame(width:43)
                VStack(alignment:.leading,spacing:4) {
                    Text(job.item.name).lineLimit(2).truncationMode(.middle).font(.callout.weight(.semibold))
                    Text((job.uploading ? "Upload" : "Download") + "  ·  " + job.state.rawValue.capitalized)
                        .font(.footnote).foregroundStyle(Color.muted)
                }
                Spacer()
                if job.state == .queued || job.state == .running {
                    Button("Cancel") { queue.cancel(job.id) }.frame(minHeight:44)
                } else if job.state != .complete && desk.online {
                    Button("Try again") { queue.retry(job.id,desk:desk) }.foregroundStyle(Color.action).frame(minHeight:44)
                } else if let item = job.output {
                    Button("Open") {
                        if (try? desk.localURL(item)) != nil { desk.show(item,in:queue.offline) }
                        else if desk.online { queue.retry(job.id,desk:desk) }
                        else { desk.report(Issue.access) }
                    }.frame(minHeight:44)
                }
            }
            if job.state == .running {
                if let total = job.total, total > 0 {
                    ProgressView(value:min(1,Double(job.transferred)/Double(total))).tint(Color.action)
                    Text(bytes(job.transferred) + " / " + bytes(total)).font(.caption).monospacedDigit()
                } else { Text(bytes(job.transferred)).font(.caption) }
            }
            if let reason = job.reason { Text(reason).foregroundStyle(Color.risk).font(.footnote) }
        }.padding(.vertical,6)
    }
}

struct OfflineActions: View {
    var item: Entry
    @Environment(Desk.self) var desk
    @Environment(\.dismiss) var dismiss
    @Environment(FileStars.self) private var stars
    @State private var errorText: String?
    @State private var confirm = false
    @State private var busy = false
    var body: some View {
        Panel(item.name) {
            if let errorText { Text(errorText).foregroundStyle(Color.risk) }
            if confirm {
                Text("This removes the offline copy. The file in My drive won’t change.")
                MainAction("Remove offline copy",destructive:true) {
                    do {
                        if let url = try? desk.localURL(item) { try FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
                        desk.transfers.removeOffline(item)
                        stars.remove(item)
                        dismiss()
                    } catch { errorText = error.localizedDescription }
                }
                MainAction("Cancel",secondary:true) { confirm = false }
            } else {
                StarControl(item:item)
                Divider()
                if item.video, item.local?.hasSuffix(".m3u8") != true, desk.online {
                    if desk.member == true {
                        MainAction("Save to Photos") { Task { await addVideo() } }.disabled(busy)
                    } else {
                        MainAction("Save to Photos with Plus") { dismiss(); desk.push(.plus) }
                    }
                }
                MainAction("Remove offline copy",destructive:true) { confirm = true }
            }
        }
    }
    func addVideo() async {
        busy = true
        defer { busy = false }
        do {
            await desk.updateProfile()
            guard desk.member == true, let original = desk.inventory.first(where:{ "offline:"+$0.id == item.id }) else { throw Issue.access }
            _ = try desk.granted(original)
            let file = try desk.localURL(item)
            guard UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(file.path) else { throw Issue("This video cannot be exported to Photos.") }
            let auth = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            guard auth == .authorized || auth == .limited else { throw Issue("Allow access to add videos in Settings.") }
            try desk.api.check()
            guard desk.member == true else { throw Issue.access }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL:file)
            }
            dismiss()
            desk.message("Saved to Photos")
        } catch { errorText = error.localizedDescription }
    }
}

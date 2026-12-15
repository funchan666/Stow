import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension Color {
    static func pigment(_ rgb: UInt32) -> Color {
        Color(.sRGB,red:Double(rgb >> 16)/255,green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)
    }
    static let page = Color("PageTone")
    static let paper = Color.white
    static let ink = pigment(0x272123)
    static let muted = pigment(0x6A6561)
    static let action = pigment(0xAD391E)
    static let coral = pigment(0xD44D28)
    static let addFill = pigment(0xCA4523)
    static let soft = pigment(0xFBECE5)
    static let well = pigment(0xF0EFEB)
    static let selectedInk = Color.white
    static let risk = pigment(0xAF1926)
}
struct Backdrop: View {
    var body: some View { Color.page.ignoresSafeArea() }
}
struct Glyph: View {
    let name: String
    var size: CGFloat
    init(_ name: String,_ size: CGFloat = 25) { self.name = name; self.size = size }
    var body: some View {
        Image(name).renderingMode(.template).resizable().scaledToFit()
            .frame(width:size,height:size).flipsForRightToLeftLayoutDirection(name == "Back").accessibilityHidden(true)
    }
}
struct Tap: View {
    var asset: String
    var label: String
    var action: () -> Void
    init(_ asset: String,_ label: String,action: @escaping () -> Void) { self.asset = asset; self.label = label; self.action = action }
    var body: some View {
        Button(action:action) { Glyph(asset,asset == "More" ? 20 : 22).frame(width:44,height:44).contentShape(Rectangle()) }.accessibilityLabel(Text(label))
    }
}
struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.68 : 1)
            .scaleEffect(configuration.isPressed && !reduce ? 0.975 : 1)
            .animation(reduce ? nil : .easeOut(duration:0.13),value:configuration.isPressed)
    }
}
struct ActionRow: View {
    let label: String
    let icon: String
    let detail: String?
    let action: () -> Void
    init(_ label: String, icon: String, detail: String? = nil, action: @escaping () -> Void) {
        self.label = label; self.icon = icon; self.detail = detail; self.action = action
    }
    var body: some View {
        Button(action:action) {
            HStack(spacing:13) {
                Glyph(icon,23).foregroundStyle(Color.ink).frame(width:27)
                VStack(alignment:.leading,spacing:4) {
                    Text(label).font(.body.weight(.medium))
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Color.muted) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength:6)
                Glyph("Back",14).rotationEffect(.degrees(180)).foregroundStyle(Color.muted)
            }.frame(minHeight:50).contentShape(Rectangle())
        }
    }
}
struct MainAction: View {
    var title: String
    var secondary: Bool
    var destructive: Bool
    var action: () -> Void
    @Environment(\.isEnabled) var enabled
    init(_ title: String, secondary: Bool = false, destructive: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.secondary = secondary; self.destructive = destructive; self.action = action
    }
    var body: some View {
        let plain = secondary || destructive || !enabled
        Button(action:action) {
            Text(title).font(.headline).multilineTextAlignment(.center)
                .frame(maxWidth:.infinity,minHeight:24).padding(.vertical,13).padding(.horizontal,12)
                .foregroundStyle(!enabled ? Color.muted : destructive ? Color.risk : plain ? Color.ink : Color.selectedInk)
                .background(destructive && enabled ? Color.soft : plain ? Color.well : Color.action,in:.rect(cornerRadius:14))
                .contentShape(.rect(cornerRadius:14))
        }.buttonStyle(Press())
    }
}
// Keep the destination available to VoiceOver without a visible title row.
struct BackBar<T: View>: View {
    let context: String
    let tools: T
    @Environment(Desk.self) private var desk
    init(_ context: String,@ViewBuilder tools: () -> T) {
        self.context = context; self.tools = tools()
    }
    var body: some View {
        HStack(spacing:6) {
            Tap("Back","Back") { desk.pop() }
            tools
        }.padding(.vertical,6).gutters().controlBand()
            .accessibilityElement(children:.contain).accessibilityLabel(Text(context))
    }
}
struct Notice: View {
    var title: String
    var detail: String
    var image: String?
    var action: (() -> Void)?
    var caption: String
    init(_ title: String,_ detail: String = "",image: String? = nil,caption: String = "Try again", action: (() -> Void)? = nil) {
        self.title = title; self.detail = detail; self.image = image; self.action = action; self.caption = caption
    }
    var body: some View {
        VStack(spacing:10) {
            if let image { Glyph(image,30).foregroundStyle(Color.muted).padding(.bottom,3) }
            Text(title).font(.headline)
            if !detail.isEmpty { Text(detail).foregroundStyle(Color.muted).font(.subheadline) }
            if let action { Button(caption,action:action).foregroundStyle(Color.action).bold().frame(minHeight:44) }
        }.multilineTextAlignment(.center).padding(24).frame(maxWidth:.infinity)
    }
}
struct Thumb: View {
    let item: Entry
    var large = false
    @Environment(Desk.self) private var desk
    @State private var photo: UIImage?
    var body: some View {
        let resolved = desk.resolve(item)
        (large ? Color.well : Color.clear).aspectRatio(large ? 16/9 : 4/3,contentMode:.fit).overlay {
            if item.photo, item.local != nil {
                Group {
                    if let photo { Image(uiImage:photo).resizable().scaledToFill() }
                    else { fallback }
                }.task(id:item.id) {
                    photo = nil
                    guard let url = try? desk.localURL(item) else { return }
                    let image = await LocalPhoto.decode(url,pixels:large ? 768 : 192)
                    if !Task.isCancelled { photo = image }
                }
            } else if resolved.video, let cover = resolved.cover, desk.online, item.local == nil {
                AsyncImage(url:cover) { phase in
                    if let photo = phase.image { photo.resizable().scaledToFill() }
                    else { fallback }
                }.id(cover)
            } else { fallback }
        }.clipShape(.rect(cornerRadius:large ? 9 : 5)).accessibilityHidden(true)
    }
    @ViewBuilder private var fallback: some View {
        if item.folder {
            Glyph("FolderMark",large ? 40 : 28).foregroundStyle(Color.coral)
        } else if let label = item.formatLabel {
            Text(verbatim:label)
                .font(.system(large ? .title3 : .footnote,design:.monospaced,weight:.semibold))
                .foregroundStyle(formatInk).lineLimit(1).minimumScaleFactor(0.65)
                .padding(.horizontal,2)
                .frame(maxWidth:.infinity,alignment:large ? .center : .leading)
        } else {
            Glyph("SheetMark",large ? 38 : 25).foregroundStyle(Color.muted)
        }
    }
    private var formatInk: Color {
        switch item.ext {
        case "pdf": return .action
        case "xlsx", "xls", "csv", "numbers": return .pigment(0x356550)
        default: return .muted
        }
    }
}
struct SelectionDot: View {
    var on: Bool
    var body: some View {
        Glyph("Check",15).foregroundStyle(on ? Color.selectedInk : Color.clear)
            .frame(width:21,height:21).background(on ? Color.action : Color.page,in:.circle)
            .padding(1.2).background(on ? Color.action : Color.muted,in:.circle)
            .padding(2).background(Color.page,in:.circle)
            .frame(width:44,height:44).contentShape(Rectangle())
            .accessibilityLabel(on ? "Selected" : "Not selected")
    }
}
struct FileLine: View {
    let item: Entry
    var caption: String? = nil
    let open: () -> Void
    var more: (() -> Void)? = nil
    @Environment(FileStars.self) private var stars
    var body: some View {
        HStack(spacing:4) {
            Button(action:open) {
                HStack(spacing:16) {
                    Thumb(item:item).frame(width:48)
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.name).font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle)
                        let detail = caption ?? item.subtitle
                        if !detail.isEmpty { Text(detail).font(.footnote).monospacedDigit().foregroundStyle(Color.muted) }
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength:0)
                }.frame(minHeight:60).contentShape(Rectangle())
            }
            if let more {
                if stars.contains(item) { StarControl(item:item,compact:true) }
                Tap("More","More actions for " + item.name,action:more).foregroundStyle(Color.muted)
            }
        }
    }
}
struct AdaptiveFiles: View {
    let items: [Entry]
    let grid: Bool
    let selected: Set<String>
    let open: (Entry)->Void
    let select: (Entry)->Void
    @Environment(\.dynamicTypeSize) var textSize
    var body: some View {
        if grid && !textSize.isAccessibilitySize {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:143,maximum:300),spacing:14)],alignment:.leading,spacing:18) {
                ForEach(items) { item in
                    ZStack(alignment:.topTrailing) {
                        Button { open(item) } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Thumb(item:item,large:true)
                                Text(item.name).font(.subheadline.bold()).lineLimit(1).truncationMode(.middle)
                                Text(bytes(item.size)).font(.footnote).foregroundStyle(Color.muted)
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }
                        toggle(item)
                    }
                }
            }
        } else {
            LazyVStack(spacing:8) {
                ForEach(items) { item in
                    HStack { FileLine(item:item,open:{ open(item) }); toggle(item) }
                }
            }
        }
    }
    func toggle(_ item: Entry) -> some View {
        Button { select(item) } label: { SelectionDot(on:selected.contains(item.id)) }
            .accessibilityLabel((selected.contains(item.id) ? "Deselect " : "Select ") + item.name)
    }
}
struct SharePanel: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems:items,applicationActivities:nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController,context: Context) {}
}
struct Panel<Content: View>: View {
    let title: String
    let content: Content
    @Environment(\.dismiss) var dismiss
    init(_ title: String,@ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                HStack { Text(title).font(.headline); Spacer(); Tap("Close","Close") { dismiss() } }
                content
            }.padding(.vertical,20).gutters()
        }.scrollDismissesKeyboard(.interactively).foregroundStyle(Color.ink).buttonStyle(Press())
            .presentationBackground(Color.page).presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
    }
}
extension View {
    @ViewBuilder func gutters() -> some View {
        #if STOW_SDK_27_1
        if #available(iOS 27.1,*) { self.contentMargins(for:.container,edges:.horizontal) }
        else { self.padding(.horizontal,20) }
        #else
        self.padding(.horizontal,20)
        #endif
    }
    func controlBand() -> some View { modifier(ControlBand()) }
    func padField() -> some View { padding(.horizontal,14).frame(minHeight:48).background(Color.well,in:.rect(cornerRadius:10)) }
}

// Only move controls intersecting an active reserved region. The unshifted band
// measures itself; scrolling documents and navigation state remain untouched.
private struct ControlBand: ViewModifier {
    @State private var side = EdgeInsets()
    func body(content: Content) -> some View {
        #if STOW_SDK_27_1
        if #available(iOS 27.1,*) {
            content.padding(side).onGeometryChange(for: EdgeInsets.self) { proxy in
                var result = EdgeInsets()
                let bounds = CGRect(origin:.zero,size:proxy.size)
                let regions = proxy.reservedRegions(kind:.division) + proxy.reservedRegions(kind:.occlusion)
                for region in regions where region.isActive {
                    let rect = bounds.intersection(region.frame)
                    guard !rect.isNull, rect.width > 0, rect.height > 0 else { continue }
                    if rect.width > bounds.width * 0.8 {
                        if rect.midY < bounds.midY { result.top = max(result.top,rect.maxY) }
                        else { result.bottom = max(result.bottom,bounds.maxY-rect.minY) }
                    } else if rect.midX < bounds.midX {
                        result.leading = max(result.leading,rect.maxX)
                    } else { result.trailing = max(result.trailing,bounds.maxX-rect.minX) }
                }
                return result
            } action: { side = $0 }
        } else { content }
        #else
        content
        #endif
    }
}

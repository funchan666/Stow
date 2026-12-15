import SwiftUI
import UniformTypeIdentifiers
import UIKit

extension Color {
    static func pigment(_ rgb: UInt32) -> Color {
        Color(.sRGB,red:Double(rgb >> 16)/255,green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)
    }
    static let page = Color("PageTone")
    static let paper = Color.white
    static let ink = pigment(0x283831)
    static let muted = pigment(0x606B63)
    static let action = pigment(0x304F42)
    static let coral = pigment(0xA95032)
    static let soft = pigment(0xF4E9E1)
    static let leaf = pigment(0xE8EDE6)
    static let wheat = pigment(0xF1EDE3)
    static let well = pigment(0xEFEFEA)
    static let selectedInk = Color.white
    static let risk = pigment(0x9E3025)
}

extension Font {
    static let book = Font.system(.title2,design:.serif,weight:.semibold)
    static let imprint = Font.system(.caption,design:.rounded,weight:.bold)
}

struct PrintArt: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Image(name).renderingMode(.original).resizable().scaledToFit().accessibilityHidden(true)
    }
}

// The empty part of each print is reserved for live content. Allow the whole
// line to wrap at larger sizes instead of typesetting over the illustration.
struct Postcard<Content: View>: View {
    let art: String
    let content: Content
    @Environment(\.dynamicTypeSize) private var type
    init(_ art: String,@ViewBuilder content: () -> Content) {
        self.art = art
        self.content = content()
    }
    var body: some View {
        Group {
            if type >= .xxLarge {
                content.frame(maxWidth:.infinity,alignment:.leading).padding(18)
                    .background(art == "PostCottage" ? Color.leaf : Color.wheat)
            } else {
                PrintLayout {
                    content.fixedSize(horizontal:false,vertical:true)
                }
                .background { Image(art).resizable().saturation(0.38).accessibilityHidden(true) }
            }
        }.clipShape(.rect(cornerRadius:24)).multilineTextAlignment(.leading)
    }
}

// Each banner has live text on the left and a clear illustration area on the right.
// Measure the copy first so a second line expands the band instead of overlapping it.
private struct PrintLayout: Layout {
    private func textProposal(_ width: CGFloat) -> ProposedViewSize {
        ProposedViewSize(width:max(1,width * 0.59 - 19),height:nil)
    }
    func sizeThatFits(proposal: ProposedViewSize,subviews: Subviews,cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by:CGSize(width:360,height:0)).width
        guard width.isFinite else { return CGSize(width:680,height:224) }
        let height = subviews.first?.sizeThatFits(textProposal(width)).height ?? 0
        return CGSize(width:width,height:max(116,width / 3.06,height + 26))
    }
    func placeSubviews(in bounds: CGRect,proposal: ProposedViewSize,subviews: Subviews,cache: inout ()) {
        subviews.first?.place(at:CGPoint(x:bounds.minX + 18,y:bounds.midY),
                              anchor:.leading,proposal:textProposal(bounds.width))
    }
}

extension View {
    func paperGroup() -> some View {
        padding(.horizontal,16).padding(.vertical,5)
            .background(Color.paper,in:.rect(cornerRadius:22))
    }
    func stamp() -> some View {
        font(.imprint).tracking(1.25).textCase(.uppercase).foregroundStyle(Color.action)
    }
    func optionLabel(selected: Bool) -> some View {
        font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? Color.paper : Color.action)
            .padding(.horizontal,12).padding(.vertical,9)
            .background(selected ? Color.action : Color.well,in:.capsule)
            .frame(minHeight:44).contentShape(Rectangle())
    }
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
                Glyph(icon,19).foregroundStyle(Color.action).frame(width:30,height:36)
                VStack(alignment:.leading,spacing:4) {
                    Text(label).font(.body.weight(.medium))
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Color.muted) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength:6)
                Glyph("Back",14).rotationEffect(.degrees(180)).foregroundStyle(Color.muted)
            }.padding(.vertical,5).frame(minHeight:56).contentShape(Rectangle())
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
        let fill: Color = destructive && enabled ? .soft : secondary ? .well : enabled ? .action : .leaf
        Button(action:action) {
            Text(title).font(.system(.headline,design:.rounded)).multilineTextAlignment(.center)
                .frame(maxWidth:.infinity,minHeight:24).padding(.vertical,15).padding(.horizontal,16)
                .foregroundStyle(!enabled ? Color.muted : destructive ? Color.risk : secondary ? Color.ink : Color.selectedInk)
                .background(fill,in:.rect(cornerRadius:20))
                .contentShape(.rect(cornerRadius:20))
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
            Tap("Back","Back") { desk.pop() }.background(Color.well,in:.circle)
            tools
        }.padding(.vertical,6).gutters().controlBand()
            .accessibilityElement(children:.contain).accessibilityLabel(Text(context))
    }
}

// Use the available space inside the navigation and dock insets. Short windows and
// large text can scroll without pushing an action under the keyboard or the dock.
struct EmptyPage<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        GeometryReader { area in
            ScrollView {
                content.gutters()
                    .frame(maxWidth:.infinity,minHeight:area.size.height)
            }
        }
    }
}

struct EmptyState: View {
    private let art: String
    private let title: String
    private let message: String
    private let featured: Bool
    private let caption: String?
    private let action: (() -> Void)?

    init(_ art: String,_ title: String,_ message: String,featured: Bool = false,
         caption: String? = nil,action: (() -> Void)? = nil) {
        self.art = art
        self.title = title
        self.message = message
        self.featured = featured
        self.caption = caption
        self.action = action
    }

    var body: some View {
        VStack(spacing:0) {
            PrintArt(art)
                .frame(maxWidth:featured ? 180 : 122)
                .frame(height:featured ? 150 : 108)
                .padding(.bottom,featured ? 24 : 18)
            Text(title).font(.book).foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            Text(message).font(.callout).foregroundStyle(Color.muted)
                .lineSpacing(3).padding(.top,8).frame(maxWidth:286)
            if let caption, let action {
                Button(action:action) {
                    Text(caption).font(.callout.weight(.semibold))
                        .foregroundStyle(Color.paper)
                        .padding(.horizontal,25).padding(.vertical,13)
                        .frame(minWidth:132,minHeight:48)
                        .background(Color.action,in:.capsule)
                }.buttonStyle(Press()).controlBand().padding(.top,22)
            }
        }.multilineTextAlignment(.center)
            .fixedSize(horizontal:false,vertical:true)
            .padding(.vertical,featured ? 28 : 22)
            .frame(maxWidth:.infinity)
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
            if let image {
                switch image {
                case "RecentTab", "StarTab", "Edit", "Transfer": PrintArt("FoxFlight").frame(height:108)
                case "FolderMark", "DriveMark": PrintArt("PineFolder").frame(height:76)
                case "DeviceMark": PrintArt("SunFolder").frame(height:76)
                default: Glyph(image,28).foregroundStyle(Color.action).padding(17).background(Color.leaf,in:.circle)
                }
            }
            Text(title).font(.book)
            if !detail.isEmpty { Text(detail).foregroundStyle(Color.muted).font(.subheadline) }
            if let action { Button(action:action) { Text(caption).optionLabel(selected:true) }.padding(.top,6) }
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
        (large ? pageTint : Color.clear).aspectRatio(large ? 1.42 : 1,contentMode:.fit).overlay {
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
        }.clipShape(.rect(cornerRadius:large ? 18 : 8)).accessibilityHidden(true)
    }
    private var fallback: some View {
        PrintArt(paperName)
            .saturation(item.folder ? 1 : 0.23)
            .frame(maxWidth:large ? 80 : 39,maxHeight:large ? 74 : 40)
            .padding(large ? 12 : 0)
    }
    private var paperName: String {
        if item.folder { return "PineFolder" }
        switch item.ext {
        case "pdf": return "PaperPDF"
        case "csv","xls","xlsx","numbers","ods": return "PaperGrid"
        case "zip","rar","gz","tar","7z": return "PaperArchive"
        case "doc","docx","txt","rtf","md","pages","odt": return "PaperType"
        default:
            if item.photo { return "PaperPhoto" }
            if item.video { return "PaperMovie" }
            if item.audio { return "PaperSound" }
            return "PaperPlain"
        }
    }
    private var pageTint: Color { item.folder ? .leaf : .well }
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
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        HStack(spacing:4) {
            Button(action:open) {
                HStack(spacing:12) {
                    if !type.isAccessibilitySize { Thumb(item:item).frame(width:41) }
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.name).font(.callout.weight(.semibold))
                            .lineLimit(type.isAccessibilitySize ? 4 : 2).truncationMode(.middle)
                            .fixedSize(horizontal:false,vertical:true)
                        let detail = caption ?? item.subtitle
                        if type.isAccessibilitySize && item.folder {
                            Text("Folder").font(.footnote).foregroundStyle(Color.muted)
                        }
                        if !detail.isEmpty { Text(detail).font(.footnote).monospacedDigit().foregroundStyle(Color.muted) }
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength:0)
                }.padding(.vertical,5).frame(minHeight:68).contentShape(Rectangle())
            }
            if let more {
                if !type.isAccessibilitySize && stars.contains(item) { StarControl(item:item,compact:true) }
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
                HStack { Text(title).font(.book).lineLimit(3).truncationMode(.middle); Spacer(); Tap("Close","Close") { dismiss() }.background(Color.well,in:.circle) }.controlBand()
                content
            }.padding(.vertical,20).gutters()
        }.scrollDismissesKeyboard(.interactively).foregroundStyle(Color.ink).buttonStyle(Press())
            .presentationBackground(Color.page).presentationDetents([.medium,.large]).presentationCornerRadius(30).presentationDragIndicator(.visible)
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
    func padField() -> some View { padding(.horizontal,17).frame(minHeight:50).background(Color.well,in:.rect(cornerRadius:19)) }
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

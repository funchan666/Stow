import SwiftUI
import StoreKit

struct StorageInfo: View {
    let opening: Bool
    var compact = false
    @Environment(Desk.self) var desk
    @State private var expanded = false

    var body: some View {
        let used = desk.verified ? desk.storage.used : nil
        let empty = desk.verified && desk.inventory.isEmpty
        let printed = !compact && !empty && used != nil
        VStack(alignment:.leading,spacing:10) {
            if printed, let used {
                Postcard("PostCottage") {
                    VStack(alignment:.leading,spacing:7) {
                        Text("Cloud storage").stamp()
                        Text(bytes(used)).font(.system(.title,design:.serif,weight:.semibold))
                            .monospacedDigit().contentTransition(.numericText())
                        Text(desk.capacity.map { "of \(bytes($0)) used" } ?? "Used")
                            .font(.footnote.weight(.medium))
                    }
                }
            }
            VStack(alignment:.leading,spacing:0) {
                if !printed {
                    let summary = usageText(empty:empty,used:used)
                    ViewThatFits(in:.horizontal) {
                        HStack(alignment:.firstTextBaseline) {
                            Text("Cloud storage").font(.callout.bold()).fixedSize()
                            Spacer(minLength:8)
                            Text(summary).font(.footnote).monospacedDigit().foregroundStyle(Color.muted).fixedSize()
                        }
                        VStack(alignment:.leading,spacing:4) {
                            Text("Cloud storage").font(.callout.bold())
                            Text(summary).font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
                        }
                    }.padding(.top,11).padding(.bottom,8)
                    Divider()
                }
                if let used, used > 0, let limit = desk.capacity, limit > 0 {
                    ProgressView(value:min(1,Double(used)/Double(limit)))
                        .tint(Color.action).padding(.top,12)
                        .accessibilityLabel("Cloud storage used")
                }
                HStack(spacing:12) {
                    Button { expanded.toggle() } label: {
                        HStack(spacing:7) {
                            Text("Plan details")
                            Glyph("Back",11).rotationEffect(.degrees(expanded ? 90 : -90))
                        }.frame(minHeight:44)
                    }.accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    Spacer(minLength:0)
                    Button("Refresh") {
                        Task { await desk.updateProfile(); await desk.refreshHome() }
                    }.frame(minHeight:44)
                }.foregroundStyle(Color.action).font(.subheadline.bold())
                if expanded {
                    VStack(alignment:.leading,spacing:6) {
                        if let limit = desk.capacity {
                            Text("Total storage · \(bytes(limit))")
                        }
                        if let base = desk.limits.base, base != desk.capacity {
                            Text("Included storage · \(bytes(base))")
                        }
                        if desk.member == false {
                            Text("Uploads up to \(bytes(desk.limits.file)) per file at \(bytes(desk.limits.rate))/s · \(desk.limits.links) active shares")
                        }
                    }.font(.footnote).foregroundStyle(Color.muted).padding(.bottom,12)
                }
                if desk.member == false && desk.ads.canReward {
                    Divider()
                    Button("Watch an ad for \(bytes(desk.limits.reward)) until 04:00 UTC") {
                        Task { await desk.ads.reward() }
                    }.foregroundStyle(Color.action).frame(minHeight:44)
                    Button("View Plus plans") { desk.push(.plus) }.foregroundStyle(Color.action).frame(minHeight:44)
                }
            }.paperGroup()
        }
    }
    private func usageText(empty: Bool,used: Int64?) -> String {
        if empty { return "No files yet" }
        guard let used else {
            return opening && desk.lastIssue == nil && !desk.verified ? "Checking…" : "Usage unavailable"
        }
        return desk.capacity.map { "\(bytes(used)) / \(bytes($0))" } ?? "\(bytes(used)) used"
    }
}

struct ProfileView: View {
    let opening: Bool
    @Environment(Desk.self) private var desk
    @Environment(SignIn.self) private var account
    @Environment(\.dynamicTypeSize) private var type
    @State private var confirm = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                identity
                if desk.online { StorageInfo(opening:opening) }
                VStack(spacing:0) {
                    ActionRow("Reviews",icon:"Edit") { desk.push(.proof) }
                    Divider().padding(.leading,43)
                    TransferLink()
                }.paperGroup()
                VStack(spacing:0) {
                    Button {
                        let options: [Float] = [0.75,1,1.25,1.5,2]
                        desk.record.speed = options.first(where: { $0 > desk.record.speed }) ?? 0.75
                    } label: {
                        HStack {
                            Text("Playback speed")
                            Spacer()
                            Text("\(Double(desk.record.speed).formatted())×")
                                .font(.callout.bold()).monospacedDigit().foregroundStyle(Color.action)
                                .padding(.horizontal,12).padding(.vertical,6).background(Color.leaf,in:.capsule)
                        }.frame(minHeight:54).contentShape(Rectangle())
                    }
                    Divider()
                    Button { desk.record.loop.toggle() } label: {
                        HStack { Text("Repeat current file"); Spacer(); SelectionDot(on:desk.record.loop) }
                            .frame(minHeight:54).contentShape(Rectangle())
                    }
                }.paperGroup()
                VStack(spacing:0) {
                    policy("Terms of Use","TERMS_URL")
                    Divider().padding(.leading,43)
                    policy("Privacy Policy","PRIVACY_URL")
                    if secure(Setup.value("SITE_URL")) != nil { policy("Website","SITE_URL") }
                    if desk.ads.privacyRequired {
                        Button("Privacy options") { Task { await desk.ads.privacy() } }.frame(minHeight:44)
                    }
                }.paperGroup()
                if desk.online {
                    MainAction("Sign out",destructive:true) { confirm = true }
                } else {
                    MainAction("Back to sign in") { account.leaveDevice() }
                }
                Text("Stow \(Setup.version)  ·  Test environment")
                    .font(.caption).foregroundStyle(Color.muted).frame(maxWidth:.infinity)
            }.gutters().padding(.vertical,18).frame(maxWidth:620).frame(maxWidth:.infinity)
        }.sheet(isPresented:$confirm) {
            Panel("Sign out?") {
                Text("Your files in My drive and your subscription will stay with your account.")
                MainAction("Sign out",destructive:true) { confirm = false; account.signOut() }
                MainAction("Cancel",secondary:true) { confirm = false }
            }
        }
    }

    private var identity: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:12))
                                      : AnyLayout(HStackLayout(spacing:12))
        return layout {
            PrintArt("FoxRest").frame(width:58)
            VStack(alignment:.leading,spacing:3) {
                Text(desk.online ? "Signed in with" : "Storage").font(.footnote).foregroundStyle(Color.muted)
                Text(desk.online ? (desk.api.identity?.provider == "apple" ? "Apple" : "Google") : "This device")
                    .font(.book)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if desk.online {
                Button { desk.push(.plus) } label: {
                    Text(desk.member == true ? "Manage Plus" : "View Plus").optionLabel(selected:true)
                }
            }
        }.controlBand()
    }

    func policy(_ title: String,_ key: String) -> some View {
        ActionRow(title,icon:"SheetMark") { desk.push(.web(title,key)) }
    }
}

private struct PlanPrint: View {
    var body: some View {
        Postcard("PostField") {
            VStack(alignment:.leading,spacing:5) {
                Text("Stow Plus").stamp()
                Text("10 TB").font(.system(.largeTitle,design:.serif,weight:.bold))
                Text("Cloud storage").font(.subheadline)
            }
        }
    }
}

struct Benefits: View {
    let full: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            line("Faster transfers","Upload and download without the free plan’s speed limit.")
            line("No ads","Browse and save without interruptions.")
            line("Save to Photos","Save eligible offline videos to your photo library.")
        }
    }
    func line(_ title: String,_ sub: String) -> some View {
        HStack(alignment:.top,spacing:14) {
            Glyph("Check",16).foregroundStyle(Color.action).padding(.top,3)
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.headline)
                if !full { Text(sub).font(.subheadline).foregroundStyle(Color.muted) }
            }
            Spacer(minLength:0)
        }
    }
}
struct WelcomeOffer: View {
    let guide: Guide
    @Environment(Desk.self) var desk
    var welcome: Bool { guide == .welcome }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                HStack { Spacer(); Button(welcome ? "Skip" : "Later") { desk.endGuide(false) }.frame(minHeight:44) }
                PlanPrint()
                Benefits(full:welcome).paperGroup()
                if welcome {
                    HStack { Text("Free").bold(); Spacer(); Text(bytes(desk.limits.base) + " storage") }
                        .padding(.vertical,12).paperGroup()
                }
            }.gutters().frame(maxWidth:600).frame(maxWidth:.infinity)
        }
        .safeAreaInset(edge:.bottom) {
            VStack(spacing:12) {
                MainAction("View Plus plans") { desk.endGuide(true) }
                Button(welcome ? "Continue for free" : "Not now") { desk.endGuide(false) }.frame(minHeight:44)
            }.gutters().padding(.top,12).background(Color.page).controlBand()
        }
    }
}
struct PlusPage: View {
    @Environment(Desk.self) var desk
    @State private var chosen: Plan?
    @State private var manage = false
    var shop: Checkout { desk.billing }
    var body: some View {
        VStack(spacing:0) {
            BackBar("Stow Plus") {
                Spacer()
                Button("Restore purchases") { Task { await shop.restore() } }
                    .foregroundStyle(Color.action).frame(minHeight:44).disabled(shop.busy)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    PlanPrint()
                    Benefits(full:true).paperGroup()
                    VStack(spacing:0) {
                        ForEach(Plan.all) { plan in
                            let product = shop.products[plan.id]
                            let current = shop.held.contains(plan.id)
                            let next = shop.next.contains(plan.id)
                            Button { chosen = plan } label: {
                                HStack {
                                    SelectionDot(on:chosen?.id == plan.id)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(product?.displayName ?? plan.title).font(.headline)
                                        Text(product.map(Plan.period) ?? (shop.loading ? "Checking price…" : "Unavailable")).font(.subheadline)
                                        if current || next { Text(current ? "Current" : "Scheduled").font(.caption.bold()) }
                                    }
                                    Spacer()
                                    Text(product?.displayPrice ?? "—").font(.headline)
                                }.padding(12).background(chosen?.id == plan.id ? Color.leaf : Color.paper)
                            }.disabled(product == nil || current || next || shop.busy)
                            if plan.id == Plan.all.first?.id { Divider() }
                        }
                    }.clipShape(.rect(cornerRadius:20))
                    if let pricing = shop.pricing {
                        Text(pricing).font(.subheadline)
                        Button("Refresh prices") { Task { await shop.prices() } }.foregroundStyle(Color.action)
                    }
                    if let status = shop.status { Text(status).font(.callout.bold()).foregroundStyle(Color.action) }
                    MainAction(shop.busy ? "Please wait…" : "Subscribe") {
                        if let chosen { Task { await shop.buy(chosen) } }
                    }.disabled(chosen == nil || shop.products[chosen?.id ?? ""] == nil || shop.busy || shop.loading)
                    Text("Subscriptions renew automatically until canceled. Manage or cancel in your Apple Account before renewal.").font(.footnote).foregroundStyle(Color.muted)
                    Button("Manage subscriptions") { manage = true }.frame(minHeight:44)
                    Button("Terms of Use") { desk.push(.web("Terms of Use","TERMS_URL")) }.frame(minHeight:44)
                    Button("Privacy Policy") { desk.push(.web("Privacy Policy","PRIVACY_URL")) }.frame(minHeight:44)
                }.gutters().frame(maxWidth:640).frame(maxWidth:.infinity).padding(.vertical,16)
            }
        }.task { await shop.prices() }
        .manageSubscriptionsSheet(isPresented:$manage)
    }
}

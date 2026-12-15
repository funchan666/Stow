import SwiftUI
import StoreKit

struct StorageInfo: View {
    @Environment(Desk.self) var desk
    var body: some View {
        let usage = desk.storage
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Cloud storage").font(.headline)
                Spacer()
                Button("Refresh") { Task { await desk.updateProfile(); await desk.refreshHome() } }.foregroundStyle(Color.action)
            }
            Text("\(bytes(desk.verified ? usage.used : nil)) of \(bytes(desk.capacity)) used")
                .font(.title3.weight(.semibold)).monospacedDigit()
            if let used = usage.used, let limit = desk.capacity, limit > 0, desk.verified {
                ProgressView(value:min(1,Double(used)/Double(limit))).tint(Color.coral)
            }
            Text("Included storage · \(bytes(desk.limits.base))").font(.footnote).foregroundStyle(Color.muted)
            if desk.member == false {
                Text("Uploads up to \(bytes(desk.limits.file)) per file at \(bytes(desk.limits.rate))/s · \(desk.limits.links) active shares")
                    .font(.footnote).foregroundStyle(Color.muted)
                if desk.ads.canReward {
                    Button("Watch an ad for \(bytes(desk.limits.reward)) until 04:00 UTC") {
                        Task { await desk.ads.reward() }
                    }.foregroundStyle(Color.action).frame(minHeight:44)
                    Button("View Plus plans") { desk.push(.plus) }.foregroundStyle(Color.action)
                }
            }
        }.padding(.vertical,8)
    }
}

struct ProfileView: View {
    @Environment(Desk.self) private var desk
    @Environment(SignIn.self) private var account
    @State private var confirm = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if desk.online {
                    HStack(spacing:14) {
                        Glyph("AccountActive",26).foregroundStyle(Color.action)
                        Text(desk.api.identity?.provider == "apple" ? "Signed in with Apple" : "Signed in with Google").font(.body)
                    }
                    ActionRow(desk.member == true ? "Manage Plus" : "View Plus plans",icon:"Plus") { desk.push(.plus) }
                    Divider()
                    StorageInfo()
                    Divider()
                }
                ActionRow("Reviews",icon:"Edit") { desk.push(.proof) }
                TransferLink()
                Divider()
                HStack {
                    Text("Playback speed")
                    Spacer()
                    Button("\(Double(desk.record.speed).formatted())×") {
                        let options: [Float] = [0.75,1,1.25,1.5,2]
                        desk.record.speed = options.first(where: { $0 > desk.record.speed }) ?? 0.75
                    }.tint(.action).foregroundStyle(Color.action).fontWeight(.semibold).frame(minHeight:44)
                }
                Button { desk.record.loop.toggle() } label: {
                    HStack { Text("Repeat current file"); Spacer(); SelectionDot(on:desk.record.loop) }
                }
                Divider()
                policy("Terms of Use","TERMS_URL")
                policy("Privacy Policy","PRIVACY_URL")
                if secure(Setup.value("SITE_URL")) != nil { policy("Website","SITE_URL") }
                if desk.ads.privacyRequired {
                    Button("Privacy options") { Task { await desk.ads.privacy() } }.frame(minHeight:44)
                }
                if desk.online {
                    MainAction("Sign out",destructive:true) { confirm = true }
                } else {
                    MainAction("Back to sign in") { account.leaveDevice() }
                }
                Text("Stow \(Setup.version)  ·  Test environment").font(.footnote).foregroundStyle(Color.muted)
            }.gutters().padding(.vertical,12).frame(maxWidth:720).frame(maxWidth:.infinity)
        }.sheet(isPresented:$confirm) {
            Panel("Sign out?") {
                Text("Your files in My drive and your subscription will stay with your account.")
                MainAction("Sign out",destructive:true) { confirm = false; account.signOut() }
                MainAction("Cancel",secondary:true) { confirm = false }
            }
        }
    }
    func policy(_ title: String,_ key: String) -> some View {
        ActionRow(title,icon:"SheetMark") { desk.push(.web(title,key)) }
    }
}
struct Benefits: View {
    let full: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            if full { line("10 TB of cloud storage","Keep work together in My drive.") }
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
                if welcome {
                    VStack(alignment:.leading,spacing:16) {
                        Text("Stow Plus").font(.headline).foregroundStyle(Color.action)
                        Benefits(full:true)
                    }.padding(.vertical,8)
                    Divider()
                    HStack { Text("Free").bold(); Spacer(); Text(bytes(desk.limits.base) + " storage") }
                        .padding(.vertical,8)
                } else {
                    VStack(alignment:.leading,spacing:6) {
                        Text("10 TB").font(.system(.largeTitle,design:.serif,weight:.semibold)).foregroundStyle(Color.action)
                        Text("Cloud storage with Stow Plus").font(.headline)
                    }.padding(.vertical,12)
                    Divider()
                    Benefits(full:false)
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
                    Benefits(full:true)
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
                                }.padding(12).background(chosen?.id == plan.id ? Color.soft : Color.well)
                            }.disabled(product == nil || current || next || shop.busy)
                            if plan.id == Plan.all.first?.id { Divider() }
                        }
                    }.clipShape(.rect(cornerRadius:10))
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

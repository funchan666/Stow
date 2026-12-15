import SwiftUI
import AuthenticationServices
import WebKit

@main @MainActor struct StowApp: App {
    @State private var signIn = SignIn()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Group {
                if let desk = signIn.desk {
                    LibraryRoot(desk:desk).environment(desk).id(desk.key)
                } else if signIn.boot {
                    ZStack {
                        Backdrop()
                        PrintArt("FoxRest").frame(width:141,height:145)
                            .overlay(alignment:.bottom) {
                                Text("Stow").font(.system(size:55,weight:.bold,design:.serif))
                                    .tracking(-1.5).foregroundStyle(Color.action).offset(y:71)
                            }
                    }.accessibilityLabel("Opening Stow")
                } else { Welcome() }
            }
            .environment(signIn).background(WindowReader(signIn:signIn).allowsHitTesting(false))
            .tint(Color.action).buttonStyle(Press()).foregroundStyle(Color.ink)
            .preferredColorScheme(.light)
            .task { if signIn.boot { await signIn.restore() } }
            .onOpenURL { signIn.url($0) }
            .onChange(of:phase) { _, value in
                guard value == .active else { return }
                Task {
                    await signIn.revokeIfNeeded()
                    if let desk = signIn.desk, desk.online {
                        desk.tick()
                        await desk.billing.recover()
                    }
                }
            }
        }
    }
}

struct Welcome: View {
    @Environment(SignIn.self) var login
    @Environment(\.authorizationController) var auth
    @State private var agreed = false
    @State private var policy: String?
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo:.largeTitle) private var brandSize: CGFloat = 56
    var body: some View {
        GeometryReader { space in
            let sideBySide = space.size.width >= 720 && !type.isAccessibilitySize
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing:32)) : AnyLayout(VStackLayout(spacing:24))
            ScrollView {
                layout {
                    VStack(spacing:16) {
                        PrintArt("FoxMeadow").clipShape(.rect(cornerRadius:26))
                        VStack(spacing:6) {
                            Text("Stow").font(.system(size:brandSize,weight:.bold,design:.serif))
                                .tracking(-2).foregroundStyle(Color.action)
                            Text("A home for your files.").font(.body).foregroundStyle(Color.muted)
                        }
                    }.frame(maxWidth:480)
                    controls.frame(maxWidth:415).controlBand()
                }
                .gutters().frame(maxWidth:980)
                .padding(.vertical,18)
                .frame(maxWidth:.infinity,minHeight:space.size.height)
            }
        }.background(Backdrop())
        .sheet(isPresented:Binding(get:{policy != nil},set:{if !$0 { policy = nil }})) {
            if let policy { Policy(key:policy) }
        }
    }

    private var controls: some View {
        VStack(spacing:13) {
            VStack(spacing:0) {
                Button { agreed.toggle() } label: {
                    HStack(spacing:2) {
                        SelectionDot(on:agreed)
                        Text("I agree to the Terms of Use and Privacy Policy.")
                            .font(.footnote).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                    }.contentShape(Rectangle())
                }.accessibilityValue(agreed ? "Agreed" : "Not agreed")
                HStack(spacing:24) {
                    Button("Terms of Use") { policy = "TERMS_URL" }
                    Button("Privacy Policy") { policy = "PRIVACY_URL" }
                }.foregroundStyle(Color.action).font(.footnote.bold()).frame(minHeight:44)
            }
            if let issue = login.notice { Text(issue).font(.callout).foregroundStyle(Color.risk) }
            if login.canRestore { MainAction("Try signing in again") { Task { await login.restore() } } }
            VStack(spacing:10) {
                MainAction("Sign in with Apple") { Task { await login.apple(auth) } }
                MainAction("Sign in with Google",secondary:true) { Task { await login.google() } }
            }.disabled(!agreed || login.busy)
            if login.busy { ProgressView() }
            Button { login.offline() } label: {
                HStack(spacing:9) {
                    Text("Use local files").font(.callout.weight(.semibold))
                    Glyph("Back",12).rotationEffect(.degrees(180))
                }.frame(minHeight:44).contentShape(Rectangle())
            }.foregroundStyle(Color.action).disabled(login.busy)
        }
    }
}

struct LibraryRoot: View {
    @Bindable var desk: Desk
    @Environment(SignIn.self) private var account
    @State private var stars: FileStars
    @State private var opening = true
    @State private var addRequest = 0
    @State private var sharingSource = Tab.files
    @State private var pendingAd = false
    init(desk: Desk) {
        _desk = Bindable(wrappedValue:desk)
        _stars = State(initialValue:FileStars(scope:desk.key))
    }
    var body: some View {
        ZStack(alignment:.top) {
            Backdrop()
            NavigationStack(path:$desk.path) {
                ZStack {
                    ForEach(Tab.allCases,id:\.self) { key in
                        section(key).opacity(desk.tab == key ? 1 : 0)
                            .accessibilityHidden(desk.tab != key).allowsHitTesting(desk.tab == key)
                    }
                }
                .background(Backdrop())
                .safeAreaInset(edge:.bottom,spacing:0) {
                    if desk.tab != .links || !desk.sharing.editing { LibraryDock(addRequest:addRequest) }
                }
                .toolbar(.hidden,for:.navigationBar)
                .navigationDestination(for:Page.self) { page in
                    destination(page).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                        .background(Backdrop()).toolbar(.hidden,for:.navigationBar)
                }
                .background(Backdrop())
            }
            if let guide = desk.guide { WelcomeOffer(guide:guide).background(Backdrop()).zIndex(2) }
            if let toast = desk.toast {
                Text(toast).font(.callout.weight(.semibold)).padding(14).foregroundStyle(Color.ink)
                    .background(Color.leaf,in:.rect(cornerRadius:18)).padding(.horizontal).allowsHitTesting(false).zIndex(4)
            }
        }
        .fullScreenCover(item:$desk.preview,onDismiss:{
            presentPending()
        }) { queue in PreviewScreen(queue:queue).environment(desk).environment(stars) }
        .sheet(isPresented:$pendingAd) {
            Panel("Choose how to continue") {
                Text("Plus includes 10 TB of storage, faster transfers and an ad-free experience.")
                MainAction("View Plus plans") { pendingAd = false; desk.push(.plus) }
                MainAction("Continue with an ad",secondary:true) {
                    pendingAd = false
                    Task { try? await Task.sleep(for:.milliseconds(500)); await desk.ads.interstitial() }
                }
            }
        }
        .environment(stars)
        .onChange(of:desk.tab) { old, new in
            if new == .links && old != .links { sharingSource = old }
        }
        .task {
            await desk.start(account)
            opening = false
            presentPending()
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(30)) } catch { return }
                desk.tick()
            }
        }
        .onChange(of:desk.path) { old, path in
            if path.isEmpty { desk.promptIfReady() }
            if old.last == .plus && desk.record.pendingAd { Task { await desk.ads.interstitial() } }
            else { presentPending() }
        }
        .onChange(of:desk.guide) { _,_ in presentPending() }
        .onChange(of:desk.record.pendingAd) { _,_ in presentPending() }
    }
    func presentPending() {
        if desk.guide == nil && desk.preview == nil && desk.path.isEmpty && desk.ads.canOfferInterstitial { pendingAd = true }
    }
    @ViewBuilder func section(_ key: Tab) -> some View {
        switch key {
        case .home: HomeView(opening:opening) { addRequest += 1 }
        case .files: Locations(opening:opening)
        case .links: HistoryView(returnTo:sharingSource)
        case .starred: StarredView(opening:opening)
        case .profile: ProfileView(opening:opening)
        }
    }
    @ViewBuilder func destination(_ page: Page) -> some View {
        switch page {
        case let .drive(parent,title): Browser(parent:parent,title:title)
        case .device: Browser(parent:nil,title:"On this device")
        case .search: Lookup()
        case .incoming(let link): Incoming(code:link)
        case .transfers: TransfersView()
        case .plus: PlusPage()
        case .outgoing(let parent,let name): PublisherView(parent:parent,title:name)
        case .proof: ReviewList()
        case .web(let title,let key): Policy(key:key).accessibilityElement(children:.contain).accessibilityLabel(title)
        }
    }
}

struct Policy: View {
    let key: String
    @State private var failure = false
    @State private var retry = 0
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack {
            if let url = secure(Setup.value(key)) {
                if failure { Notice("Could not open page") { failure = false; retry += 1 } }
                else { WebReader(url:url,failure:$failure).id(retry) }
            } else {
                Notice("Sandbox information",key == "PRIVACY_URL" ?
                    "Stow keeps imported files on this device until you upload them. Online features send account details, searches and selected files to the test service. Test with non-sensitive files only. The full privacy policy URL is not configured." :
                    "This build is for testing. Only upload and share files you have permission to distribute. Test data may be removed. The public site is not configured.",image:"SheetMark")
            }
            Button("Close") { dismiss() }.padding()
        }.background(Color.page)
    }
}
struct WebReader: UIViewRepresentable {
    let url: URL
    @Binding var failure: Bool
    class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: WebReader
        init(_ view: WebReader) { parent = view }
        func webView(_ webView: WKWebView,didFailProvisionalNavigation navigation: WKNavigation!,withError error: Error) { parent.failure = true }
        func webView(_ webView: WKWebView,didFail navigation: WKNavigation!,withError error: Error) { parent.failure = true }
        func webView(_ webView: WKWebView,createWebViewWith configuration: WKWebViewConfiguration,for action: WKNavigationAction,windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil && action.request.url?.scheme == "https" { webView.load(action.request) }
            return nil
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url:url))
        return view
    }
    func updateUIView(_ uiView: WKWebView,context: Context) {}
}

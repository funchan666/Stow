import Flutter
import AVKit
import QuickLook
import WebKit

enum SiteNavigation {
    private static let hosts: Set<String> = {
        var names = Set(Setup.policyKeys.compactMap { secure(Setup.value($0))?.host?.lowercased() })
        if let site = secure(Setup.value("SITE_URL"))?.host?.lowercased(), site.hasPrefix("www.") {
            names.insert(String(site.dropFirst(4)))
        }
        return names
    }()

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host else { return false }
        return hosts.contains(host.lowercased())
    }
}

final class MediaFactory: NSObject, FlutterPlatformViewFactory {
    weak var bridge: StowBridge?
    init(bridge: StowBridge) { self.bridge = bridge }
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

    func create(withFrame frame: CGRect,viewIdentifier viewId: Int64,arguments args: Any?) -> FlutterPlatformView {
        MainActor.assumeIsolated { MediaView(frame:frame,args:args as? Map ?? [:],bridge:bridge) }
    }
}

@MainActor final class MediaView: NSObject, @preconcurrency FlutterPlatformView,
    QLPreviewControllerDataSource, WKNavigationDelegate, WKUIDelegate {
    private let container: UIView
    private let tag: String
    private weak var bridge: StowBridge?
    private weak var session: Session?
    private var child: UIViewController?
    private var player: AVPlayer?
    private var loopback: Loopback?
    private var timeObserver: Any?
    private var playbackObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var document: URL?
    private var lastStatus = ""
    private var fileID = ""

    init(frame: CGRect,args: Map,bridge: StowBridge?) {
        container = UIView(frame:frame)
        self.tag = str(args["tag"]) ?? ""
        self.bridge = bridge
        super.init()
        container.clipsToBounds = true
        container.backgroundColor = UIColor(named:"PageTone")
        Task { @MainActor [weak self] in
            guard let self else { return }
            do { try await self.load(args) }
            catch { self.event("failed") }
        }
    }

    func view() -> UIView { container }
    private func event(_ state: String) {
        guard state != lastStatus else { return }
        lastStatus = state
        bridge?.emit("media",["tag":tag,"state":state])
    }
    private func attach(_ controller: UIViewController) throws {
        guard let parent = bridge?.account.window?.rootViewController else { throw Issue.invalid }
        child = controller
        parent.addChild(controller)
        insert(controller.view)
        controller.didMove(toParent:parent)
    }
    private func insert(_ view: UIView) {
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        container.addSubview(view)
    }
    private func load(_ args: Map) async throws {
        if let policy = args["policy"] as? String, Setup.policyKeys.contains(policy),
           let url = secure(Setup.value(policy)) {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame:container.bounds, configuration:configuration)
            web.uiDelegate = self
            web.navigationDelegate = self
            web.allowsBackForwardNavigationGestures = true
            insert(web)
            web.load(URLRequest(url:url))
            return
        }
        guard let desk = bridge?.account.desk, desk.id == str(args["session"]) else { throw Issue.access }
        session = desk
        fileID = str(args["id"]) ?? ""
        let url: URL
        var offlineAsset: AVURLAsset?
        var play = args["play"] as? Bool == true
        if let local = args["local"] as? String {
            let file = try desk.localFile(local)
            if local.hasPrefix("Offline/") {
                let format = try OfflineVideo.format(of:file)
                if format == .playlist {
                    let server = try Loopback(manifest:file)
                    loopback = server
                    url = try await server.playURL()
                    play = true
                } else {
                    url = file
                    if format == .mp4 || format == .quickTime { play = true }
                    if play { offlineAsset = OfflineVideo.asset(file,format:format) }
                }
            } else { url = file }
        } else if let address = secure(args["url"]), desk.online { url = address }
        else { throw Issue.invalid }
        try desk.api.check()
        if play {
            try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
            let av = offlineAsset.map { AVPlayer(playerItem:AVPlayerItem(asset:$0)) } ?? AVPlayer(url:url)
            bridge?.media = self
            player = av
            av.defaultRate = desk.record.speed
            let vc = AVPlayerViewController()
            vc.player = av
            vc.allowsPictureInPicturePlayback = true
            vc.videoGravity = .resizeAspect
            try attach(vc)
            position(av, at:number(args["startAt"]), resume:desk.record.progress[fileID])
            timeObserver = av.addPeriodicTimeObserver(forInterval:CMTime(seconds:3,preferredTimescale:600),queue:.main) { [weak self] _ in
                Task { @MainActor in self?.remember() }
            }
            NotificationCenter.default.addObserver(self,selector:#selector(ended),name:.AVPlayerItemDidPlayToEndTime,object:av.currentItem)
            NotificationCenter.default.addObserver(self,selector:#selector(playbackFailed),name:.AVPlayerItemFailedToPlayToEndTime,object:av.currentItem)
            playbackObservation = av.observe(\.timeControlStatus, options:[.new]) { [weak self] _, change in
                let started = change.newValue == .playing
                Task { @MainActor in
                    if started { self?.event("playing") } else { self?.observe() }
                }
            }
            itemObservation = av.currentItem?.observe(\.status, options:[.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.observe() }
            }
            av.play()
        } else {
            guard url.isFileURL, QLPreviewController.canPreview(url as NSURL) else { throw Issue.invalid }
            document = url
            let preview = QLPreviewController()
            preview.dataSource = self
            try attach(preview)
            event("ready")
        }
    }
    private func position(_ player: AVPlayer, at cue: Int64?, resume: Double?) {
        if let cue {
            player.seek(to:CMTime(seconds:Double(cue), preferredTimescale:600),
                        toleranceBefore:.zero, toleranceAfter:.zero)
        } else if let resume, resume > 1 {
            player.seek(to:CMTime(seconds:resume, preferredTimescale:600))
        }
    }
    func pause(tag: String?) -> Int? {
        guard self.tag == tag, let player else { return nil }
        player.pause()
        guard let item = player.currentItem, item.status == .readyToPlay,
              item.duration.isNumeric else { return nil }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds >= 0, seconds < item.duration.seconds else { return nil }
        return Int(seconds)
    }
    private func observe() {
        guard let player else { return }
        if player.status == .failed || player.currentItem?.status == .failed { event("failed") }
        else if player.timeControlStatus == .playing { event("playing") }
        else if player.currentItem?.status == .readyToPlay { event("paused") }
    }
    private func remember() {
        guard let session, session.api.active, let time = player?.currentTime().seconds,
              time.isFinite, time >= 0 else { return }
        session.record.progress[fileID] = time
    }
    @objc private func playbackFailed() { event("failed") }
    @objc private func ended() {
        player?.seek(to:.zero)
        if session?.record.loop == true { player?.play() }
    }
    deinit {
        MainActor.assumeIsolated {
            remember()
            playbackObservation?.invalidate()
            itemObservation?.invalidate()
            if let timeObserver { player?.removeTimeObserver(timeObserver) }
            player?.pause()
            loopback?.stop()
            child?.willMove(toParent:nil)
            child?.view.removeFromSuperview()
            child?.removeFromParent()
        }
    }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { document == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController,previewItemAt index: Int) -> QLPreviewItem { document! as NSURL }
    func webView(_ webView: WKWebView,didFinish navigation: WKNavigation!) { event("ready") }
    func webView(_ webView: WKWebView,didFail navigation: WKNavigation!,withError error: Error) { event("failed") }
    func webView(_ webView: WKWebView,didFailProvisionalNavigation navigation: WKNavigation!,withError error: Error) { event("failed") }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        let tapped = action.navigationType == .linkActivated && action.sourceFrame.isMainFrame
        if SiteNavigation.allows(url), action.targetFrame != nil || tapped {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        if tapped, let url, url.scheme == "mailto" || secure(url.absoluteString) != nil {
            UIApplication.shared.open(url)
        } else if action.targetFrame?.isMainFrame == true && lastStatus.isEmpty {
            event("failed")
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let allowed = SiteNavigation.allows(response.response.url)
        decisionHandler(allowed ? .allow : .cancel)
        if !allowed && response.isForMainFrame && lastStatus.isEmpty { event("failed") }
    }
    func webView(_ webView: WKWebView,createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction,windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, action.navigationType == .linkActivated,
           action.sourceFrame.isMainFrame, SiteNavigation.allows(action.request.url) {
            webView.load(action.request)
        }
        return nil
    }
}

import Foundation
import StoreKit

struct Plan: Identifiable {
    let id: String
    let orderValue: String
    let title: String
    static let all = [
        Plan(id:Setup.value("SKU_FIRST"),orderValue:Setup.value("ORDER_FIRST"),title:"Plan A"),
        Plan(id:Setup.value("SKU_SECOND"),orderValue:Setup.value("ORDER_SECOND"),title:"Plan B")
    ]
    func canSubscribe(held: Set<String>, next: Set<String>) -> Bool {
        !held.contains(id) && !next.contains(id)
    }
    static func period(_ product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else { return "Unavailable" }
        let unit: String
        switch period.unit {
        case .day: unit = "day"
        case .week: unit = "week"
        case .month: unit = "month"
        case .year: unit = "year"
        @unknown default: return "Subscription"
        }
        return period.value == 1 ? "Every " + unit : "Every \(period.value) " + unit + "s"
    }
}
struct ReceiptBinding: Codable {
    let uuid: UUID
    let owner: String
    let product: String
    let purchase: String
    let sandbox: Bool
    var id: String { "order." + uuid.uuidString }

    func matches(productID: String, token: UUID?) -> Bool {
        product == productID && token == uuid
    }
}

enum CheckoutSource {
    case automatic, purchase, restore, entitlement

    func canReport(token: UUID?, latestOrder: UUID?) -> Bool {
        switch self {
        case .automatic, .purchase: return token != nil && token == latestOrder
        case .restore, .entitlement: return true
        }
    }
}

@MainActor final class Checkout {
    private weak var desk: Session?
    private var observer: Task<Void,Never>?
    private var storeUpdates: Task<Void,Never>?
    private var restoreRetry: Task<Void,Never>?
    private var planRetry: Task<Void,Never>?
    private var delivery = Set<UInt64>()
    private var latestOrder: UUID?
    private var needsProfileRefresh = false
    private var priceID = UUID()
    private var storefront: String?
    var products = [String:Product]()
    var held = Set<String>()
    var next = Set<String>()
    var busy = false
    var loading = false
    var status: String? { didSet { desk?.changed() } }
    var pricing: String?
    init(_ desk: Session) { self.desk = desk }
    func stop() {
        observer?.cancel()
        storeUpdates?.cancel()
        restoreRetry?.cancel()
        planRetry?.cancel()
        latestOrder = nil
        needsProfileRefresh = false
    }
    func observe() {
        guard observer == nil else { return }
        observer = Task { [weak self] in
            for await update in Transaction.updates {
                if Task.isCancelled { break }
                if case .verified(let tx) = update { await self?.deliver(tx) }
            }
        }
        Task { [weak self] in await self?.recover() }
        storeUpdates = Task { [weak self] in
            for await _ in Storefront.updates {
                guard !Task.isCancelled else { return }
                await self?.prices()
            }
        }
    }
    func prices() async {
        let id = UUID()
        priceID = id
        loading = true
        pricing = nil
        products = [:]
        storefront = nil
        defer { if priceID == id { loading = false; desk?.changed() } }
        do {
            let market = await Storefront.current?.id
            let result = try await Product.products(for:Plan.all.map(\.id))
            guard id == priceID else { return }
            storefront = market
            for product in result where product.type == .autoRenewable && product.subscription != nil {
                products[product.id] = product
            }
            if products.count < Plan.all.count { pricing = "Some test subscriptions have no App Store price." }
            await refreshPlans()
        } catch { if priceID == id { pricing = "Prices unavailable. Reload to try again." } }
    }
    func refreshPlans() async {
        let request = priceID
        var active = Set<String>(), scheduled = Set<String>()
        for product in products.values {
            if let statuses = try? await product.subscription?.status {
                for info in statuses where info.state == .subscribed || info.state == .inGracePeriod {
                    if case .verified(let tx) = info.transaction { active.insert(tx.productID) }
                    if case .verified(let renewal) = info.renewalInfo, let new = renewal.autoRenewPreference { scheduled.insert(new) }
                }
            }
        }
        guard !Task.isCancelled, request == priceID else { return }
        held = active
        next = scheduled.subtracting(active)
    }
    func buy(_ plan: Plan) async {
        guard let desk, desk.online, !busy, !loading, let quoted = products[plan.id] else { return }
        restoreRetry?.cancel()
        planRetry?.cancel()
        latestOrder = nil
        busy = true
        status = nil
        defer { endAction(recoverHistory:true) }
        do {
            await refreshPlans()
            guard plan.canSubscribe(held:held, next:next) else { return }
            guard AppStore.canMakePayments else { throw Issue("Purchases are unavailable on this device.") }
            guard case .verified(let app) = try await AppTransaction.shared, app.environment == .sandbox else {
                throw Issue("Purchases require the App Store sandbox in this build.")
            }
            let fresh = try await Product.products(for:[plan.id])
            guard let item = fresh.first, item.id == plan.id, item.type == .autoRenewable, item.price == quoted.price,
                  quoted.priceFormatStyle.currencyCode == item.priceFormatStyle.currencyCode,
                  item.subscription?.subscriptionPeriod == quoted.subscription?.subscriptionPeriod,
                  let storefront, storefront == (await Storefront.current?.id) else {
                await prices()
                throw Issue("Your price changed. Review the new price first.")
            }
            await desk.updateProfile(requireRelease:true)
            guard desk.member != nil, !desk.remote.isEmpty else { throw Issue("Refresh your account before purchasing.") }
            if let stop = desk.remote["NB01"], !(stop is NSNull) {
                guard let n = stop as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID(), !n.boolValue else { throw Issue("New purchases are paused.") }
            }
            let order: Map = ["rightsName":item.id,"price":NSDecimalNumber(decimal:item.price).stringValue,
                              "usdPrice":plan.orderValue,"packageName":Setup.package,"versionCode":Setup.version,"payType":"1","source":"ios"]
            guard let number = str(try await desk.api.call("/app-api/flow/rights-order/buy","POST",body:order)) else { throw Issue.invalid }
            let binding = ReceiptBinding(uuid:UUID(),owner:desk.key,product:item.id,purchase:number,sandbox:true)
            try Vault.save(binding,as:binding.id)
            try? Vault.save(binding,as:"sync."+binding.id,sync:true)
            try desk.api.check()
            latestOrder = binding.uuid
            let purchase: Product.PurchaseResult
            do { purchase = try await item.purchase(options:[.appAccountToken(binding.uuid)]) }
            catch { try? await send(binding,tx:nil,status:"error"); throw error }
            switch purchase {
            case .success(let result):
                guard case .verified(let tx) = result else { throw Issue("Apple could not verify the purchase.") }
                if binding.matches(productID:tx.productID, token:tx.appAccountToken) {
                    await deliver(tx, source:.purchase)
                    await refreshPlans()
                } else {
                    refreshPlanChange(binding)
                }
            case .pending: status = "Awaiting approval."
            case .userCancelled: try? await send(binding,tx:nil,status:"canceled"); status = "Purchase canceled."
            @unknown default: status = "Check your purchase status."
            }
        } catch { status = (error as? Issue)?.description ?? "Purchase could not finish. Try again or restore." }
    }
    private func refreshPlanChange(_ binding: ReceiptBinding) {
        planRetry = Task { [weak self] in
            for delay in [0, 2, 6, 15] {
                if delay > 0 {
                    do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                }
                guard let self, self.latestOrder == binding.uuid, self.desk?.online == true, !Task.isCancelled else { return }
                await self.refreshPlans()
                guard !Task.isCancelled, self.latestOrder == binding.uuid else { return }
                self.desk?.changed()
                if self.next.contains(binding.product) { return }
                guard let result = await Transaction.latest(for:binding.product),
                      case .verified(let tx) = result, tx.environment == .sandbox,
                      binding.matches(productID:tx.productID, token:tx.appAccountToken) else { continue }
                guard !Task.isCancelled, self.latestOrder == binding.uuid else { return }
                await self.deliver(tx, source:.purchase)
                return
            }
            guard let self, !Task.isCancelled, self.desk?.online == true,
                  self.latestOrder == binding.uuid, self.status == nil,
                  !self.held.contains(binding.product), !self.next.contains(binding.product) else { return }
            self.status = "The App Store hasn’t confirmed this plan change yet."
        }
    }
    private func send(_ binding: ReceiptBinding,tx: Transaction?,status: String) async throws {
        guard let desk, desk.online, binding.owner == desk.key else { throw Issue.access }
        let receipt = Bundle.main.appStoreReceiptURL.flatMap { try? Data(contentsOf:$0) }?.base64EncodedString() ?? ""
        var data: Map = ["purchaseID":binding.purchase,"transactionId":tx.map { String($0.id) } ?? "",
                         "verificationData":receipt,"status":status,"sandBoxTest":binding.sandbox]
        if let ios = desk.remote["ios"] as? Map, let key = str(ios["iosVerifyShareKey"]) { data["iosVerifyShareKey"] = key }
        let result = try await desk.api.call("/app-api/flow/rights-order/buySuccess","POST",body:data)
        guard let confirmed = result as? NSNumber,
              CFGetTypeID(confirmed) == CFBooleanGetTypeID(), confirmed.boolValue else {
            throw Issue("The store transaction has not been confirmed.")
        }
    }
    private func endAction(recoverHistory: Bool = false) {
        busy = false
        if recoverHistory {
            let order = latestOrder
            Task { [weak self] in await self?.collectTransactions(excluding:order) }
        }
        if needsProfileRefresh {
            Task { [weak self] in
                guard let self, self.needsProfileRefresh, !self.busy, let desk = self.desk, desk.online else { return }
                self.needsProfileRefresh = false
                await desk.updateProfile()
            }
        }
    }
    private func refreshAccess(_ desk: Session, background: Bool) async {
        if busy && background {
            needsProfileRefresh = true
            return
        }
        needsProfileRefresh = false
        await desk.updateProfile()
    }
    @discardableResult private func deliver(_ tx: Transaction, source: CheckoutSource = .automatic) async -> Bool {
        guard let desk, desk.online, !Task.isCancelled, tx.environment == .sandbox,
              Plan.all.contains(where: { $0.id == tx.productID }) else { return false }
        let current = source == .entitlement
        @MainActor func report(_ message: String) {
            guard desk.online, !Task.isCancelled, source.canReport(token:tx.appAccountToken, latestOrder:latestOrder) else { return }
            status = message
        }
        if tx.revocationDate != nil || tx.isUpgraded {
            await refreshAccess(desk, background:source == .automatic)
            return false
        }
        let flag = desk.key + ".tx." + String(tx.id)
        if current && UserDefaults.standard.bool(forKey:flag) { return true }
        guard delivery.insert(tx.id).inserted else { return true }
        defer { delivery.remove(tx.id) }
        guard let token = tx.appAccountToken else {
            report("This purchase has no Stow order reference. Check the original Stow account before buying again.")
            return false
        }
        let key = "order." + token.uuidString
        let binding: ReceiptBinding? = Vault.get(key) ?? Vault.get("sync."+key,sync:true)
        guard let binding else {
            report("Waiting for the original Stow order to sync. You don’t need to buy again.")
            return true
        }
        guard binding.owner == desk.key else {
            report("Sign in to the Stow account used for this purchase, then restore again.")
            return false
        }
        guard binding.sandbox, binding.matches(productID:tx.productID, token:token) else {
            if source == .restore || source == .entitlement {
                report("This subscription doesn’t match its saved order.")
            }
            return false
        }
        do {
            if !UserDefaults.standard.bool(forKey:flag) {
                try await send(binding,tx:tx,status:"purchased")
                guard desk.online else { return false }
                UserDefaults.standard.set(true,forKey:flag)
            }
            if !current { await tx.finish() }
            guard desk.online, !Task.isCancelled else { return false }
            await refreshAccess(desk, background:!source.canReport(token:token, latestOrder:latestOrder))
            guard desk.online, !Task.isCancelled else { return false }
            report(desk.member == true ? "Plus is active." : "Purchase confirmed. Syncing access.")
            return desk.member != true
        } catch {
            guard desk.online, !Task.isCancelled else { return false }
            report("Payment received. Restore to retry verification.")
            return false
        }
    }
    @discardableResult private func collectTransactions(includeCurrent: Bool = false, excluding order: UUID? = nil) async -> Bool {
        var seen = Set<UInt64>()
        var waiting = false
        for await result in Transaction.unfinished {
            guard !Task.isCancelled, desk?.online == true else { return false }
            guard case .verified(let tx) = result, seen.insert(tx.id).inserted else { continue }
            if let order, tx.appAccountToken == order { continue }
            if await deliver(tx, source:includeCurrent ? .restore : .automatic) { waiting = true }
        }
        if includeCurrent {
            for await result in Transaction.currentEntitlements {
                guard !Task.isCancelled, desk?.online == true else { return false }
                guard case .verified(let tx) = result else {
                    status = "Apple could not verify a purchase. Try restoring again later."
                    continue
                }
                if seen.insert(tx.id).inserted, await deliver(tx,source:.entitlement) { waiting = true }
            }
        }
        return waiting
    }
    func recover() async {
        guard let desk, desk.online, !busy else { return }
        await collectTransactions()
    }
    private func checkRestoredAccess() async -> Bool {
        guard let desk, desk.online else { return false }
        let waiting = await collectTransactions(includeCurrent:true)
        guard desk.online, !Task.isCancelled else { return false }
        await desk.updateProfile()
        guard desk.online, !Task.isCancelled else { return false }
        if desk.member == true {
            status = "Plus is active."
            return false
        }
        if desk.member == nil { status = "Could not check your Stow account. Try restoring again." }
        else if status == "Checking purchases…" {
            status = waiting ? "Checking the subscription with Stow…" : "No confirmed subscription for this account."
        }
        return waiting
    }
    func restore() async {
        guard let desk, desk.online, !busy else { return }
        restoreRetry?.cancel()
        planRetry?.cancel()
        latestOrder = nil
        busy = true
        status = "Checking purchases…"
        defer { endAction() }
        do { try await AppStore.sync() }
        catch { status = "App Store sync didn’t finish. You can try restoring again." }
        let waiting = await checkRestoredAccess()
        await refreshPlans()
        guard waiting, desk.online else { return }
        restoreRetry = Task { [weak self] in
            for wait in [2,6,15] {
                do { try await Task.sleep(for:.seconds(wait)) } catch { return }
                guard let self, !self.busy, await self.checkRestoredAccess() else { return }
            }
            guard !Task.isCancelled, let self, !self.busy, self.desk?.online == true else { return }
            self.status = "The purchase is still unconfirmed. Try restoring later with the original Stow account."
        }
    }
}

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
private struct ReceiptBinding: Codable {
    let uuid: UUID
    let owner: String
    let product: String
    let purchase: String
    let sandbox: Bool
    var id: String { "order." + uuid.uuidString }
}
@MainActor final class Checkout {
    private weak var desk: Session?
    private var observer: Task<Void,Never>?
    private var storeUpdates: Task<Void,Never>?
    private var delivery = Set<UInt64>()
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
    func stop() { observer?.cancel(); storeUpdates?.cancel() }
    func observe() {
        guard observer == nil else { return }
        observer = Task { [weak self] in
            await self?.recover()
            for await update in Transaction.updates {
                if Task.isCancelled { break }
                if case .verified(let tx) = update { await self?.deliver(tx) }
            }
        }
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
        var active = Set<String>(), scheduled = Set<String>()
        for product in products.values {
            if let statuses = try? await product.subscription?.status {
                for info in statuses where info.state == .subscribed || info.state == .inGracePeriod {
                    if case .verified(let tx) = info.transaction { active.insert(tx.productID) }
                    if case .verified(let renewal) = info.renewalInfo, let new = renewal.autoRenewPreference { scheduled.insert(new) }
                }
            }
        }
        held = active
        next = scheduled.subtracting(active)
    }
    func buy(_ plan: Plan) async {
        guard let desk, desk.online, !busy, !loading, let quoted = products[plan.id] else { return }
        busy = true
        status = nil
        defer { busy = false }
        do {
            await recover()
            for await result in Transaction.unfinished {
                if case .verified(let tx) = result, tx.productID == plan.id {
                    throw Issue("A purchase is pending. Restore purchases to check it.")
                }
            }
            await refreshPlans()
            guard !held.contains(plan.id), !next.contains(plan.id), AppStore.canMakePayments else { throw Issue("Review your subscription in Manage.") }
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
            let purchase: Product.PurchaseResult
            do { purchase = try await item.purchase(options:[.appAccountToken(binding.uuid)]) }
            catch { try? await send(binding,tx:nil,status:"error"); throw error }
            switch purchase {
            case .success(let result):
                guard case .verified(let tx) = result else { throw Issue("Apple could not verify the purchase.") }
                await deliver(tx)
                await refreshPlans()
            case .pending: status = "Awaiting approval."
            case .userCancelled: try? await send(binding,tx:nil,status:"canceled"); status = "Purchase canceled."
            @unknown default: status = "Check your purchase status."
            }
        } catch { status = (error as? Issue)?.description ?? "Purchase could not finish. Try again or restore." }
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
    private func deliver(_ tx: Transaction) async {
        guard let desk, desk.online, tx.revocationDate == nil, tx.environment == .sandbox,
              let token = tx.appAccountToken, delivery.insert(tx.id).inserted else { return }
        defer { delivery.remove(tx.id) }
        let key = "order." + token.uuidString
        let binding: ReceiptBinding? = Vault.get(key) ?? Vault.get("sync."+key,sync:true)
        guard let binding, binding.owner == desk.key, binding.product == tx.productID, binding.uuid == token else {
            status = "Waiting for the original account and order."
            return
        }
        let flag = desk.key + ".tx." + String(tx.id)
        do {
            if !UserDefaults.standard.bool(forKey:flag) {
                try await send(binding,tx:tx,status:"purchased")
                UserDefaults.standard.set(true,forKey:flag)
            }
            await tx.finish()
            await desk.updateProfile()
            status = desk.member == true ? "Plus is active." : "Purchase confirmed. Syncing access."
        } catch { status = "Payment received. Restore to retry verification." }
    }
    func recover() async {
        guard let desk, desk.online else { return }
        for await result in Transaction.unfinished {
            if case .verified(let tx) = result { await deliver(tx) }
        }
    }
    func restore() async {
        guard let desk, desk.online, !busy else { return }
        busy = true
        status = "Checking purchases…"
        defer { busy = false }
        do {
            await recover()
            try await AppStore.sync()
            for await result in Transaction.currentEntitlements {
                if case .verified(let tx) = result { await deliver(tx) }
            }
            await desk.updateProfile()
            await refreshPlans()
            if desk.member == true { status = "Plus is active." }
            else if status == "Checking purchases…" { status = "No confirmed subscription for this account." }
            Task { [weak self] in
                for wait in [2,6,15] {
                    try? await Task.sleep(for:.seconds(wait))
                    guard let self, self.desk?.online == true else { return }
                    await self.recover()
                }
            }
        } catch { status = "Restore did not finish. Try again." }
    }
}

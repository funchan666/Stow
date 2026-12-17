import Foundation
import OSLog
import StoreKit
import UIKit

struct Plan: Identifiable {
    let id: String
    let orderValue: String
    let title: String
    var reference: String? = nil

    static let all = [
        Plan(id: Setup.value("SKU_FIRST"), orderValue: Setup.value("ORDER_FIRST"),
             title: "Weekly", reference: "US$1.99 every 7 days"),
        Plan(id: Setup.value("SKU_SECOND"), orderValue: Setup.value("ORDER_SECOND"),
             title: "Monthly", reference: "US$4.99 per month")
    ]

    func canSubscribe(held: Set<String>, next: Set<String>) -> Bool {
        !held.contains(id) && !next.contains(id)
    }

    func accepts(_ item: Product) -> Bool {
        guard item.id == id, item.type == .autoRenewable, item.price > 0,
              let info = item.subscription else { return false }
        return !info.subscriptionGroupID.isEmpty && info.subscriptionPeriod.value > 0
    }

    func matches(_ item: Product, quote: Product) -> Bool {
        accepts(item) && quote.id == id && item.price == quote.price &&
        item.priceFormatStyle.currencyCode == quote.priceFormatStyle.currencyCode &&
        item.subscription?.subscriptionGroupID == quote.subscription?.subscriptionGroupID &&
        item.subscription?.subscriptionPeriod == quote.subscription?.subscriptionPeriod
    }

    static func name(_ product: Product) -> String {
        guard let term = product.subscription?.subscriptionPeriod else { return "Subscription" }
        switch (term.unit, term.value) {
        case (.day, 1): return "Daily"
        case (.day, 7), (.week, 1): return "Weekly"
        case (.month, 1): return "Monthly"
        case (.month, 12), (.year, 1): return "Annual"
        default: return "Subscription"
        }
    }

    static func period(_ product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else { return "Unavailable" }
        let unit: String
        switch period.unit {
        case .day: unit = "day"
        case .week: unit = "week"
        case .month: unit = "month"
        case .year: unit = "year"
        @unknown default: return "Unavailable"
        }
        return period.value == 1 ? "Every " + unit : "Every \(period.value) \(unit)s"
    }
}

struct ReceiptBinding: Codable {
    let uuid: UUID
    let owner: String
    let product: String
    let purchase: String
    let sandbox: Bool
    var original: String?
    var transaction: String?
    var confirmed: Set<String>?
    var switchFrom: String?
    var requested: Date?
    var verificationKey: String?
    var failure: String?
    var id: String { "order." + uuid.uuidString }

    func matches(productID: String, token: UUID?) -> Bool {
        product == productID && token == uuid
    }

    func knows(_ value: String) -> Bool {
        transaction == value || confirmed?.contains(value) == true
    }

    func report(status: String, transaction: String, jws: String, key: String?) throws -> Map {
        if status == "purchased" {
            guard !transaction.isEmpty, !jws.isEmpty else { throw Issue.invalid }
        } else {
            guard (status == "error" || status == "canceled"), transaction.isEmpty, jws.isEmpty else { throw Issue.invalid }
        }
        var fields: Map = ["purchaseID": purchase, "transactionId": transaction,
                           "verificationData": jws, "status": status, "sandBoxTest": sandbox]
        if let key = verificationKey ?? key { fields["iosVerifyShareKey"] = key }
        return fields
    }

    static func resolve(_ orders: [ReceiptBinding], owner: String, product: String, token: UUID?,
                        transaction: String?, original: String?, signedDate: Date?) -> ReceiptBinding? {
        if let token, orders.contains(where: { $0.uuid == token && $0.owner != owner }) { return nil }
        let scoped = orders.filter { order in
            guard order.owner == owner, order.product == product, order.sandbox, order.failure == nil else { return false }
            if let previous = order.switchFrom {
                if transaction == previous { return false }
                if token != order.uuid {
                    if let original, original != previous { return false }
                    if let signedDate, let requested = order.requested, signedDate < requested { return false }
                }
            }
            return true
        }
        if let transaction {
            let exact = scoped.filter { $0.knows(transaction) }
            if !exact.isEmpty {
                guard exact.count == 1, token == nil || token == exact[0].uuid || signedDate != nil else { return nil }
                return exact[0]
            }
        }
        if let token, let pending = scoped.first(where: { $0.uuid == token && $0.transaction == nil }) { return pending }
        guard let original else { return nil }
        if let signedDate {
            let changes = scoped.filter {
                $0.switchFrom == original && $0.transaction == nil &&
                $0.requested.map { $0 <= signedDate } == true
            }
            if !changes.isEmpty { return changes.count == 1 ? changes[0] : nil }
        }
        let chain = scoped.filter {
            ($0.original == original || $0.transaction == original) &&
            ($0.switchFrom == nil || signedDate != nil) &&
            (token == nil || token == $0.uuid || (signedDate != nil && $0.switchFrom == original))
        }
        return chain.count == 1 ? chain[0] : nil
    }
}

private struct OrderLedger {
    let owner: String
    private var key: String { owner + ".orders" }

    func all() throws -> [ReceiptBinding] {
        let values: [ReceiptBinding] = try Vault.read(key) ?? []
        return values.filter { $0.owner == owner }
    }

    func save(_ value: ReceiptBinding) throws {
        guard value.owner == owner else { throw Issue.access }
        var rows = try all()
        rows.removeAll { $0.uuid == value.uuid }
        rows.append(value)
        try Vault.save(rows, as: key)
        guard value.failure == nil else { return }
        var copy = value
        copy.verificationKey = nil
        try? Vault.save(copy, as: "sync." + copy.id, sync: true)
        if let original = copy.original {
            try? Vault.save(copy, as: key + ".chain." + original + "." + copy.product, sync: true)
        }
        if let transaction = copy.transaction {
            try? Vault.save(copy, as: key + ".transaction." + transaction, sync: true)
        }
    }

    func remove(_ order: ReceiptBinding) throws {
        try Vault.save(try all().filter { $0.uuid != order.uuid }, as: key)
    }

    func saved(token: UUID) throws -> ReceiptBinding? {
        let name = "order." + token.uuidString
        if let local: ReceiptBinding = try Vault.read(name), local.uuid == token { return local }
        let synced: ReceiptBinding? = try Vault.read("sync." + name, sync: true)
        return synced?.uuid == token ? synced : nil
    }

    func match(product: String, token: UUID?, transaction: String?, original: String?,
               signedDate: Date? = nil) throws -> ReceiptBinding? {
        var rows = try all()
        if token == nil || rows.contains(where: { $0.uuid == token }),
           let local = ReceiptBinding.resolve(rows, owner: owner, product: product, token: token,
                                              transaction: transaction, original: original, signedDate: signedDate) {
            return local
        }
        if let token, !rows.contains(where: { $0.uuid == token }), let legacy = try saved(token: token) {
            guard legacy.owner == owner else { return nil }
            rows.append(legacy)
        }
        let keys = [transaction.map { ".transaction." + $0 }, original.map { ".chain." + $0 + "." + product }]
        for suffix in keys.compactMap({ $0 }) {
            if let copy: ReceiptBinding = try Vault.read(key + suffix, sync: true),
               copy.owner == owner, copy.product == product, copy.sandbox,
               token == nil || copy.uuid == token, !rows.contains(where: { $0.uuid == copy.uuid }) {
                rows.append(copy)
            }
        }
        return ReceiptBinding.resolve(rows, owner: owner, product: product, token: token,
                                      transaction: transaction, original: original, signedDate: signedDate)
    }

    func mark(_ value: ReceiptBinding, transaction: String, original: String, confirmed: Bool) throws {
        var row = try all().first(where: { $0.uuid == value.uuid }) ?? value
        if let previous = row.switchFrom, previous != original { row.switchFrom = nil }
        row.original = row.original ?? original
        row.transaction = row.transaction ?? transaction
        if confirmed {
            row.confirmed = (row.confirmed ?? []).union([transaction])
        }
        try save(row)
    }
}

enum PurchaseStage: String {
    case checking = "Checking your plan…"
    case ordering = "Creating your order…"
    case apple = "Confirm with Apple…"
    case verifying = "Verifying your purchase…"
    case refreshing = "Updating your membership…"
    case restoring = "Restoring purchases…"

    var seconds: Int {
        switch self {
        case .checking: return 15
        case .ordering: return 25
        case .apple: return 90
        case .refreshing: return 5
        case .verifying, .restoring: return 35
        }
    }

    var timeout: String {
        switch self {
        case .checking: return "Couldn’t check your plan in time. Try again."
        case .ordering: return "The order took too long. Apple payment hasn’t started. Try again."
        case .apple: return "Apple hasn’t returned a result yet. Restore purchases to check your payment."
        case .verifying: return "Verification is taking longer than expected. You can restore purchases to check again."
        case .refreshing: return "Purchase confirmed. Your membership is updating."
        case .restoring: return "Couldn’t finish restoring purchases. Please try again."
        }
    }
}

private struct PurchaseProof: Codable {
    let id: UInt64
    let originalID: UInt64
    let productID: String
    let appAccountToken: UUID?
    let purchaseDate: Date
    let jws: String

    init(_ tx: Transaction, jws: String) {
        id = tx.id
        originalID = tx.originalID
        productID = tx.productID
        appAccountToken = tx.appAccountToken
        purchaseDate = tx.purchaseDate
        self.jws = jws
    }
}

@MainActor private enum LaunchReceipts {
    private static let key = "checkout.pending." + (Bundle.main.bundleIdentifier ?? "")

    static func ids() throws -> Set<UInt64> {
        try Vault.read(key) ?? []
    }

    static func load(_ id: UInt64) throws -> PurchaseProof? {
        try Vault.read(key + "." + String(id))
    }

    static func save(_ proof: PurchaseProof) throws {
        guard !proof.jws.isEmpty else { throw Issue.invalid }
        var pending = try ids()
        let name = key + "." + String(proof.id)
        try Vault.save(proof, as: name)
        if pending.insert(proof.id).inserted {
            do { try Vault.save(pending, as: key) }
            catch { Vault.clear(name); throw error }
        }
    }

    static func remove(_ id: UInt64) throws {
        var pending = try ids()
        guard pending.remove(id) != nil else { return }
        try Vault.save(pending, as: key)
        Vault.clear(key + "." + String(id))
    }
}

@MainActor final class Checkout {
    private static var launch: Task<Void, Never>?
    private static var finished = Set<UInt64>()

    nonisolated static func canFinishAtLaunch(bundle: String, sandbox: Bool, purchased: Date, launched: Date) -> Bool {
        sandbox && bundle == "im.seex.lobo" && purchased < launched
    }

    static func startAtLaunch() {
        guard launch == nil else { return }
        let launched = Date()
        launch = Task(priority: .userInitiated) {
            let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Stow", category: "Purchases")
            var count = 0
            for await result in Transaction.unfinished {
                guard case .verified(let tx) = result,
                      canFinishAtLaunch(bundle: tx.appBundleID, sandbox: tx.environment == .sandbox,
                                        purchased: tx.purchaseDate, launched: launched),
                      tx.appBundleID == Bundle.main.bundleIdentifier, tx.productType == .autoRenewable,
                      tx.ownershipType == .purchased, Plan.all.contains(where: { $0.id == tx.productID }),
                      !finished.contains(tx.id) else { continue }
                do {
                    if tx.revocationDate == nil && !tx.isUpgraded {
                        try LaunchReceipts.save(PurchaseProof(tx, jws: result.jwsRepresentation))
                    } else {
                        try LaunchReceipts.remove(tx.id)
                    }
                    await finishOnce(tx)
                    count += 1
                } catch {
                    log.error("Could not retain the signed transaction. Left it unfinished.")
                }
            }
            log.notice("Finished \(count, privacy: .public) previous sandbox transactions at launch.")
        }
    }

    private static func finishOnce(_ tx: Transaction) async {
        guard finished.insert(tx.id).inserted else { return }
        await tx.finish()
    }

    private struct Subscription {
        let product: String
        let original: String
        let next: String?
        let renewal: Date?

        var changeMessage: String {
            guard let renewal else { return "Plan change confirmed. Your new plan starts at the next renewal." }
            let date = renewal.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(Locale(identifier: "en_US")))
            return "Plan change confirmed. Your new plan starts on \(date)."
        }
    }

    private enum Delivery {
        case confirmed(UUID)
        case unlinked
        case retry
        case ignored
    }

    private weak var desk: Session?
    private let ledger: OrderLedger
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Stow", category: "Purchases")
    private var observer: Task<Void, Never>?
    private var storefront: Task<Void, Never>?
    private var subscriptions: Task<Void, Never>?
    private var catalog: Task<Void, Never>?
    private var priceTimer: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    private var action: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var recovery: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var deliveries: [UInt64: Task<Delivery, Never>] = [:]
    private var reporting = Set<UUID>()
    private var current: [String: Subscription] = [:]
    private var attempt: UUID?
    private var lastPayment: UUID?
    private(set) var stage: PurchaseStage?
    private(set) var status: String?
    private(set) var pricing: String?
    private(set) var loading = false
    private(set) var products: [String: Product] = [:]
    private(set) var completion: String?
    var busy: Bool { stage != nil }
    var restoring: Bool { stage == .restoring }
    var held: Set<String> { Set(current.values.map(\.product)) }
    var next: Set<String> { Set(current.values.compactMap(\.next)).subtracting(held) }

    init(_ desk: Session) {
        self.desk = desk
        ledger = OrderLedger(owner: desk.key)
    }

    private func publish() {
        if let desk, desk.online { desk.changed() }
    }

    func observe() {
        guard observer == nil else { return }
        Self.startAtLaunch()
        observer = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self, !Task.isCancelled else { return }
                await self.receive(result)
            }
        }
        storefront = Task { [weak self] in
            for await _ in Storefront.updates {
                guard let self, !Task.isCancelled else { return }
                self.products = [:]
                self.current = [:]
                self.prices()
            }
        }
        subscriptions = Task { [weak self] in
            for await _ in Product.SubscriptionInfo.Status.updates {
                guard let self, !Task.isCancelled else { return }
                self.refreshPlans()
            }
        }
        recover()
    }

    func stop() {
        for task in [observer, storefront, subscriptions, catalog, priceTimer, statusTask, action, timer, recovery, retry] {
            task?.cancel()
        }
        observer = nil
        for task in deliveries.values { task.cancel() }
        deliveries.removeAll()
        attempt = nil
        lastPayment = nil
        stage = nil
        loading = false
    }

    private func subscription(_ item: Product) async throws -> Subscription? {
        guard let info = item.subscription else { return nil }
        for state in try await info.status where state.state == .subscribed || state.state == .inGracePeriod {
            guard case .verified(let tx) = state.transaction, case .verified(let renewal) = state.renewalInfo,
                  tx.environment == .sandbox, tx.appBundleID == Bundle.main.bundleIdentifier,
                  !tx.isUpgraded, tx.revocationDate == nil, tx.ownershipType == .purchased else { continue }
            return Subscription(product: tx.productID, original: String(tx.originalID),
                                next: renewal.willAutoRenew ? renewal.autoRenewPreference : nil,
                                renewal: renewal.renewalDate ?? tx.expirationDate)
        }
        return nil
    }

    private func refreshPlans() {
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            guard let self else { return }
            var groups = Set<String>()
            for item in products.values {
                guard let group = item.subscription?.subscriptionGroupID, groups.insert(group).inserted else { continue }
                do {
                    let plan = try await subscription(item)
                    guard !Task.isCancelled else { return }
                    current[group] = plan
                    publish()
                } catch { continue }
            }
        }
    }

    func prices() {
        guard desk?.online == true else { return }
        catalog?.cancel()
        priceTimer?.cancel()
        loading = true
        pricing = nil
        publish()
        priceTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, self.loading else { return }
            catalog?.cancel()
            loading = false
            pricing = "App Store prices are taking longer than expected. Please try again."
            publish()
        }
        catalog = Task { [weak self] in
            guard let self else { return }
            do {
                let ids = Plan.all.map(\.id)
                guard !ids.contains(""), Set(ids).count == ids.count else { throw Issue.invalid }
                let items = try await Product.products(for: ids)
                guard !Task.isCancelled else { return }
                var found: [String: Product] = [:]
                for plan in Plan.all { found[plan.id] = items.first(where: plan.accepts) }
                products = found
                if found.isEmpty { pricing = "App Store prices are unavailable. Check again before subscribing." }
                else if found.count < ids.count { pricing = "Only plans with a local App Store price are available." }
                refreshPlans()
            } catch {
                guard !Task.isCancelled else { return }
                products = [:]
                pricing = "Local prices could not be confirmed. Please try again."
            }
            priceTimer?.cancel()
            loading = false
            publish()
        }
    }

    private func advance(_ id: UUID, to step: PurchaseStage) {
        guard attempt == id else { return }
        stage = step
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(step.seconds)) } catch { return }
            guard let self, self.attempt == id, self.stage == step else { return }
            if step == .refreshing {
                complete(id, step.timeout)
                return
            }
            if step == .checking || step == .ordering || step == .restoring { action?.cancel() }
            log.error("Checkout timed out: \(step.rawValue, privacy: .public)")
            end(id, step.timeout)
        }
        log.notice("Checkout: \(step.rawValue, privacy: .public)")
        publish()
    }

    private func end(_ id: UUID, _ message: String? = nil) {
        guard attempt == id else { return }
        timer?.cancel()
        attempt = nil
        action = nil
        stage = nil
        status = message
        publish()
    }

    private func complete(_ id: UUID, _ message: String) {
        guard lastPayment == id, desk?.online == true else { return }
        lastPayment = nil
        completion = UUID().uuidString
        desk?.message(message)
        if attempt == id { end(id) }
        else if attempt == nil { status = nil; publish() }
    }

    func buy(_ plan: Plan, price: String?, period: String?, in scene: UIWindowScene) {
        guard desk?.online == true, !busy else { return }
        guard let quote = products[plan.id], price == quote.displayPrice, period == Plan.period(quote) else {
            status = "Check the latest price and billing period before subscribing."
            prices()
            return
        }
        observe()
        let id = UUID()
        attempt = id
        lastPayment = nil
        status = nil
        advance(id, to: .checking)
        action = Task { [weak self] in
            await self?.purchase(id, plan: plan, quote: quote, scene: scene)
        }
    }

    private func purchase(_ id: UUID, plan: Plan, quote: Product, scene: UIWindowScene) async {
        guard let desk, attempt == id else { return }
        var submitted: ReceiptBinding?
        do {
            try desk.api.check()
            guard AppStore.canMakePayments else { throw Issue("Purchases are unavailable on this device.") }
            guard !plan.orderValue.isEmpty, !Setup.package.isEmpty else { throw Issue.invalid }
            refreshPlans()
            async let catalog = Product.products(for: [plan.id])
            async let release = desk.api.release()
            async let app = AppTransaction.shared
            if desk.member == nil { Task { _ = await desk.refreshMembership() } }
            let (items, configuration, installation) = try await (catalog, release, app)
            try desk.api.check()
            guard attempt == id else { return }
            guard case .verified(let verified) = installation,
                  verified.environment == .sandbox, verified.bundleID == Bundle.main.bundleIdentifier else {
                throw Issue("This build only supports App Store sandbox purchases.")
            }
            guard let item = items.first(where: plan.accepts), plan.matches(item, quote: quote),
                  let group = item.subscription?.subscriptionGroupID else {
                prices()
                throw Issue("Your App Store price or plan changed. Check the latest details.")
            }
            if let flag = configuration["NB01"], !(flag is NSNull) {
                guard let value = flag as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { throw Issue.invalid }
                if value.boolValue { throw Issue("New subscriptions are paused. You can still restore purchases.") }
            }
            guard plan.canSubscribe(held: held, next: next) else {
                throw Issue("This plan is already active or scheduled.")
            }
            let fields: Map = ["rightsName": item.id, "price": NSDecimalNumber(decimal: item.price).stringValue,
                               "usdPrice": plan.orderValue, "packageName": Setup.package, "versionCode": Setup.version,
                               "payType": "1", "source": "ios"]
            advance(id, to: .ordering)
            let raw = try await desk.api.call("/app-api/flow/rights-order/buy", "POST", body: fields)
            guard let number = str(raw) else { throw Issue("Couldn’t create your order. Please try again.") }
            let previous = current[group]?.original
            let order = ReceiptBinding(uuid: id, owner: desk.key, product: item.id, purchase: number,
                                       sandbox: true, switchFrom: previous, requested: previous == nil ? nil : Date(),
                                       verificationKey: str((configuration["ios"] as? Map)?["iosVerifyShareKey"]))
            submitted = order
            try desk.api.check()
            guard attempt == id, scene.activationState == .foregroundActive else {
                throw Issue("Return to Stow to confirm your purchase.")
            }
            try ledger.save(order)
            lastPayment = id
            advance(id, to: .apple)
            let result = try await item.purchase(confirmIn: scene, options: [.appAccountToken(id)])
            submitted = nil
            switch result {
            case .userCancelled:
                if lastPayment == id { lastPayment = nil }
                reportFailure(order, status: "canceled")
                end(id, "Purchase canceled.")
            case .pending:
                end(id, "Waiting for Apple approval. You don’t need to buy again.")
            case .success(let verification):
                advance(id, to: .verifying)
                await purchased(verification, order: order, item: item, group: group)
            @unknown default:
                end(id, "Apple hasn’t confirmed the payment. Restore purchases to check again.")
            }
        } catch {
            let canceled: Bool
            if case .userCancelled? = error as? StoreKitError { canceled = true } else { canceled = false }
            if lastPayment == id { lastPayment = nil }
            if let submitted { reportFailure(submitted, status: canceled ? "canceled" : "error") }
            guard attempt == id else { return }
            log.error("Purchase failed at \(self.stage?.rawValue ?? "", privacy: .public), code \((error as NSError).code, privacy: .public)")
            let fallback: String
            switch stage {
            case .checking: fallback = "Couldn’t check your plan. Please try again."
            case .ordering: fallback = "Couldn’t create your order. Please try again."
            default: fallback = canceled ? "Purchase canceled." : error.localizedDescription
            }
            end(id, (error as? Issue)?.description ?? fallback)
        }
    }

    private func purchased(_ result: VerificationResult<Transaction>, order: ReceiptBinding, item: Product, group: String) async {
        let id = order.uuid
        guard case .verified(let tx) = result, accepts(tx) else {
            end(id, "Apple couldn’t verify this transaction. Restore purchases to check again.")
            return
        }
        refreshPlans()
        if tx.productID == order.product {
            let delivery = await deliver(result)
            if case .confirmed(let uuid) = delivery, uuid == id {
                await refreshAccess(for: id)
                return
            }
            scheduleRetry()
        } else {
            recover()
        }
        guard attempt == id else { return }
        let original = String(tx.originalID)
        if tx.subscriptionGroupID == group, order.switchFrom == nil || order.switchFrom == original {
            for delay in [0, 1, 2] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard attempt == id else { return }
                if let plan = try? await subscription(item), plan.original == original {
                    current[group] = plan
                    if plan.product != item.id, plan.next == item.id {
                        complete(id, plan.changeMessage)
                        return
                    }
                }
            }
        }
        end(id, "Apple returned a transaction we couldn’t confirm for this order. Restore purchases to check again.")
    }

    private func accepts(_ tx: Transaction) -> Bool {
        tx.environment == .sandbox && tx.appBundleID == Bundle.main.bundleIdentifier &&
        tx.productType == .autoRenewable && tx.ownershipType == .purchased &&
        tx.revocationDate == nil && !tx.isUpgraded && Plan.all.contains { $0.id == tx.productID }
    }

    private func send(_ order: ReceiptBinding, transaction: String = "", jws: String = "", status: String) async throws {
        guard let desk, desk.online, desk.key == order.owner, order.sandbox else { throw Issue.access }
        let key = str((desk.remote["ios"] as? Map)?["iosVerifyShareKey"])
        let fields = try order.report(status: status, transaction: transaction, jws: jws, key: key)
        log.notice("Submitting buySuccess: \(status, privacy: .public)")
        _ = try await desk.api.call("/app-api/flow/rights-order/buySuccess", "POST", body: fields)
        try desk.api.check()
        log.notice("Order callback confirmed.")
    }

    private func reportFailure(_ value: ReceiptBinding, status: String) {
        guard desk?.online == true, !reporting.contains(value.uuid) else { return }
        if let rows = try? ledger.all(), rows.contains(where: { $0.uuid == value.uuid && $0.transaction != nil }) { return }
        reporting.insert(value.uuid)
        var order = value
        order.failure = status
        try? ledger.save(order)
        Task { [weak self] in
            guard let self else { return }
            defer { reporting.remove(order.uuid) }
            do {
                try await send(order, status: status)
                try ledger.remove(order)
            } catch {
                log.error("Will retry the order status on recovery.")
            }
        }
    }

    private func confirm(_ tx: PurchaseProof) async -> Delivery {
        guard let desk, desk.online else { return .ignored }
        let id = String(tx.id)
        let original = String(tx.originalID)
        do {
            try desk.api.check()
            guard let order = try ledger.match(product: tx.productID, token: tx.appAccountToken, transaction: id,
                                               original: original, signedDate: tx.purchaseDate) else { return .unlinked }
            let flag = desk.key + ".tx." + id
            if order.confirmed?.contains(id) != true && !UserDefaults.standard.bool(forKey: flag) {
                try ledger.mark(order, transaction: id, original: original, confirmed: false)
                try await send(order, transaction: id, jws: tx.jws, status: "purchased")
                try ledger.mark(order, transaction: id, original: original, confirmed: true)
                UserDefaults.standard.set(true, forKey: flag)
            }
            return .confirmed(order.uuid)
        } catch {
            log.error("Transaction retained for verification, code \((error as NSError).code, privacy: .public)")
            return .retry
        }
    }

    private func submit(_ proof: PurchaseProof) async -> Delivery {
        guard desk?.online == true, Plan.all.contains(where: { $0.id == proof.productID }) else { return .ignored }
        if let existing = deliveries[proof.id] { return await existing.value }
        let task = Task { await self.confirm(proof) }
        deliveries[proof.id] = task
        let delivery = await task.value
        deliveries[proof.id] = nil
        if case .confirmed = delivery {
            do { try LaunchReceipts.remove(proof.id) }
            catch { log.error("Confirmed purchase retained locally for cleanup.") }
        }
        return delivery
    }

    private func deliver(_ result: VerificationResult<Transaction>, finish: Bool = true) async -> Delivery {
        guard case .verified(let tx) = result, accepts(tx), desk?.online == true else { return .ignored }
        let delivery = await submit(PurchaseProof(tx, jws: result.jwsRepresentation))
        if finish, case .confirmed = delivery { await Self.finishOnce(tx) }
        return delivery
    }

    private func refreshAccess(for uuid: UUID?) async {
        guard let desk, desk.online else { return }
        if let uuid, attempt == uuid, stage != .refreshing { advance(uuid, to: .refreshing) }
        let refreshed = await desk.refreshMembership()
        if let uuid {
            let active = refreshed && desk.member == true
            complete(uuid, active ? "Purchase successful. Plus is active." : PurchaseStage.refreshing.timeout)
        }
    }

    private func receive(_ result: VerificationResult<Transaction>) async {
        await Self.launch?.value
        guard !Task.isCancelled else { return }
        switch await deliver(result) {
        case .confirmed(let uuid):
            refreshPlans()
            await refreshAccess(for: uuid)
        case .unlinked, .retry: scheduleRetry()
        case .ignored: break
        }
    }

    private func scheduleRetry() {
        guard retry == nil, desk?.online == true else { return }
        retry = Task { [weak self] in
            defer { self?.retry = nil }
            for delay in [2, 6, 15] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, self.desk?.online == true else { return }
                if !(await scanUnfinished()) { return }
            }
        }
    }

    private func scanUnfinished() async -> Bool {
        await Self.launch?.value
        guard !Task.isCancelled, desk?.online == true else { return false }
        var retryNeeded = false
        var changed = false
        var paid: UUID?
        func record(_ delivery: Delivery) {
            switch delivery {
            case .confirmed(let uuid):
                changed = true
                if lastPayment == uuid { paid = uuid }
            case .unlinked, .retry: retryNeeded = true
            case .ignored: break
            }
        }
        do {
            for id in try LaunchReceipts.ids() {
                guard !Task.isCancelled, desk?.online == true else { return false }
                guard let proof = try LaunchReceipts.load(id), proof.id == id else { continue }
                record(await submit(proof))
            }
        } catch {
            retryNeeded = true
            log.error("Could not read the previous sandbox purchases.")
        }
        for await result in Transaction.unfinished {
            guard !Task.isCancelled, desk?.online == true else { return false }
            if case .verified(let tx) = result, Self.finished.contains(tx.id) { continue }
            record(await deliver(result))
        }
        if changed {
            refreshPlans()
            await refreshAccess(for: paid)
        }
        return retryNeeded
    }

    func recover() {
        guard observer != nil, recovery == nil, desk?.online == true else { return }
        recovery = Task { [weak self] in
            guard let self else { return }
            defer { recovery = nil }
            if await scanUnfinished() { scheduleRetry() }
            guard !Task.isCancelled, desk?.online == true else { return }
            for row in (try? ledger.all()) ?? [] {
                if let failure = row.failure { reportFailure(row, status: failure) }
            }
        }
    }

    func restore() {
        guard let desk, desk.online, !busy else { return }
        observe()
        let id = UUID()
        attempt = id
        lastPayment = nil
        status = nil
        advance(id, to: .restoring)
        action = Task { [weak self] in
            guard let self else { return }
            do {
                try await AppStore.sync()
                try desk.api.check()
                let needsRetry = await scanUnfinished()
                var missing = false
                var failed = false
                for await result in Transaction.currentEntitlements {
                    try desk.api.check()
                    switch await deliver(result, finish: false) {
                    case .unlinked: missing = true
                    case .retry: failed = true
                    case .confirmed, .ignored: continue
                    }
                }
                if needsRetry || missing || failed { scheduleRetry() }
                let refreshed = await desk.refreshMembership()
                guard attempt == id else { return }
                prices()
                if !refreshed { end(id, "Couldn’t check your Stow account. Try restoring again.") }
                else if desk.member == true { end(id, "Plus is active.") }
                else if failed { end(id, "Couldn’t verify your subscription. Please try restoring again.") }
                else if missing { end(id, "Apple shows a subscription that isn’t linked to this Stow account.") }
                else { end(id, "No active subscription was found.") }
            } catch StoreKitError.userCancelled {
                end(id, "Restore canceled.")
            } catch {
                end(id, "Couldn’t restore purchases. Check your connection and try again.")
            }
        }
    }
}

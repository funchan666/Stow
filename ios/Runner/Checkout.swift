import Foundation
import OSLog
import StoreKit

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

    static func samePeriod(_ payment: SKProductSubscriptionPeriod, _ term: Product.SubscriptionPeriod) -> Bool {
        let count = Int(payment.numberOfUnits)
        switch (payment.unit, term.unit) {
        case (.day, .day), (.week, .week), (.month, .month), (.year, .year): return count == term.value
        case (.day, .week): return count == 7 * term.value
        case (.week, .day): return count * 7 == term.value
        case (.month, .year): return count == 12 * term.value
        case (.year, .month): return count * 12 == term.value
        default: return false
        }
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

    static func resolve(_ orders: [ReceiptBinding], owner: String, product: String, token: UUID?,
                        transaction: String?, original: String?, signedDate: Date?) -> ReceiptBinding? {
        if let token, orders.contains(where: { $0.uuid == token && $0.owner != owner }) { return nil }
        let scoped = orders.filter { order in
            guard order.owner == owner, order.product == product, order.sandbox, order.failure == nil else { return false }
            if let previous = order.switchFrom {
                if transaction == previous { return false }
                if let original, original != previous { return false }
                if let signedDate, let requested = order.requested, signedDate < requested { return false }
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

    func incomplete(product: String, token: UUID?) throws -> ReceiptBinding? {
        guard let token else { return nil }
        let order = try all().first(where: { $0.uuid == token }) ?? saved(token: token)
        guard let order, order.owner == owner, order.product == product, order.sandbox,
              order.transaction == nil else { return nil }
        return order
    }

    func canDiscardReplay(_ tx: Transaction, started: Date, token: UUID?) throws -> Bool {
        guard tx.environment == .sandbox, tx.appBundleID == "im.seex.lobo",
              tx.purchaseDate < started, let expiry = tx.expirationDate, expiry < started else { return false }
        if let token, let signedToken = tx.appAccountToken, token != signedToken { return false }
        if let token, try saved(token: token) != nil { return false }
        let original = String(tx.originalID)
        return try !all().contains {
            $0.uuid == token || $0.knows(String(tx.id)) || $0.original == original || $0.switchFrom == original
        }
    }
}

@MainActor private final class PaymentProduct: NSObject, SKProductsRequestDelegate {
    private var pending: CheckedContinuation<SKProduct, Error>?
    private var timeout: Task<Void, Never>?
    private let request: SKProductsRequest
    private let id: String

    init(_ id: String) {
        self.id = id
        request = SKProductsRequest(productIdentifiers: [id])
        super.init()
    }

    func load() async throws -> SKProduct {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                request.delegate = self
                timeout = Task {
                    do { try await Task.sleep(for: .seconds(45)) } catch { return }
                    finish(.failure(Issue("The App Store didn’t respond. Check prices again.")))
                }
                request.start()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<SKProduct, Error>) {
        guard let pending else { return }
        self.pending = nil
        timeout?.cancel()
        timeout = nil
        request.delegate = nil
        request.cancel()
        pending.resume(with: result)
    }

    nonisolated func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
        Task { @MainActor in
            guard let item = response.products.first(where: { $0.productIdentifier == self.id }) else {
                finish(.failure(Issue("This plan is unavailable in your store.")))
                return
            }
            finish(.success(item))
        }
    }

    nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
        Task { @MainActor in finish(.failure(error)) }
    }
}

@MainActor final class Checkout: NSObject, SKPaymentTransactionObserver {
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

    private weak var desk: Session?
    private let ledger: OrderLedger
    private let queue = SKPaymentQueue.default()
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Stow", category: "Purchases")
    private var observing = false
    private var started = Date.distantPast
    private var work: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var switchMonitor: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var storeUpdates: Task<Void, Never>?
    private var finishing = Set<SKPaymentTransaction>()
    private var unmatched = Set<SKPaymentTransaction>()
    private var pending: ReceiptBinding?
    private var awaitingConfirmation: UUID?
    private var preparing = false
    private var restoreIssue: String?
    private var storeID: String?
    private var catalog = UUID()
    private var current: [String: Subscription] = [:]
    private let unlinked = "We couldn’t match this purchase to your Stow account. Check your sign-in and try restoring again."
    private(set) var restoring = false
    private(set) var status: String?
    private(set) var pricing: String?
    private(set) var loading = false
    private(set) var products: [String: Product] = [:]
    private(set) var completion: String?
    var busy: Bool { preparing || pending != nil || restoring }
    var held: Set<String> { Set(current.values.map(\.product)) }
    var next: Set<String> { Set(current.values.compactMap(\.next)).subtracting(held) }

    init(_ desk: Session) {
        self.desk = desk
        ledger = OrderLedger(owner: desk.key)
        super.init()
    }

    private func publish() {
        if observing, let desk, desk.online { desk.changed() }
    }

    @discardableResult
    private func enqueue(_ action: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let prior = work
        let job = Task { [weak self] in
            await prior?.value
            guard let self, self.observing, self.desk?.online == true, !Task.isCancelled else { return }
            await action()
            self.publish()
        }
        work = job
        return job
    }

    func observe() {
        guard !observing else { return }
        started = Date()
        observing = true
        queue.add(self)
        enqueue {
            for tx in self.queue.transactions { await self.process(tx, startup: true) }
            await self.resumeLedger()
        }
        storeUpdates = Task { [weak self] in
            for await _ in Storefront.updates {
                guard !Task.isCancelled else { return }
                await self?.prices()
            }
        }
    }

    func stop() {
        if observing { queue.remove(self) }
        observing = false
        catalog = UUID()
        storeUpdates?.cancel()
        work?.cancel()
        retry?.cancel()
        endPayment()
        awaitingConfirmation = nil
        restoring = false
        unmatched.removeAll()
        finishing.removeAll()
    }

    func recover() async {
        guard observing, !busy else { return }
        await enqueue {
            for tx in self.queue.transactions { await self.process(tx) }
            await self.resumeLedger()
        }.value
    }

    private func subscription(_ product: Product) async throws -> Subscription? {
        guard let info = product.subscription else { throw Issue.invalid }
        for item in try await info.status where item.state == .subscribed || item.state == .inGracePeriod {
            guard case .verified(let tx) = item.transaction, case .verified(let renewal) = item.renewalInfo else {
                throw Issue("Apple couldn’t confirm your current subscription.")
            }
            guard tx.environment == .sandbox, tx.appBundleID == Bundle.main.bundleIdentifier,
                  !tx.isUpgraded, tx.revocationDate == nil, tx.ownershipType == .purchased else { continue }
            return Subscription(product: tx.productID, original: String(tx.originalID),
                                next: renewal.willAutoRenew ? renewal.autoRenewPreference : nil,
                                renewal: renewal.renewalDate ?? tx.expirationDate)
        }
        return nil
    }

    func prices() async {
        guard let desk, desk.online else { return }
        let request = UUID()
        catalog = request
        loading = true
        pricing = nil
        publish()
        defer {
            if catalog == request {
                loading = false
                publish()
            }
        }
        do {
            let ids = Plan.all.map(\.id)
            guard !ids.contains(""), Set(ids).count == ids.count else { throw Issue.invalid }
            let store = await Storefront.current?.id
            let items = try await Product.products(for: ids)
            var found: [String: Product] = [:], plans: [String: Subscription] = [:]
            var groups = Set<String>()
            for plan in Plan.all {
                guard let item = items.first(where: plan.accepts), let group = item.subscription?.subscriptionGroupID else { continue }
                found[item.id] = item
                if groups.insert(group).inserted { plans[group] = try await subscription(item) }
            }
            try desk.api.check()
            guard request == catalog else { return }
            products = found
            storeID = store
            current = plans
            if found.isEmpty { pricing = "App Store prices are unavailable. Check again before subscribing." }
            else if found.count < ids.count { pricing = "Only plans with a local App Store price are available." }
        } catch {
            guard request == catalog, !Task.isCancelled else { return }
            products = [:]
            storeID = nil
            pricing = "Local prices could not be confirmed. Please try again."
        }
    }

    private func endPayment() {
        pending = nil
        switchMonitor?.cancel()
        switchMonitor = nil
        timeout?.cancel()
        timeout = nil
    }

    private func startTimeout() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(300)) } catch { return }
            guard let self, self.observing else { return }
            self.endPayment()
            self.restoring = false
            self.status = "Still waiting for Apple. Restore purchases to check again."
            self.publish()
        }
    }

    private func complete(_ message: String) {
        endPayment()
        awaitingConfirmation = nil
        status = nil
        completion = UUID().uuidString
        desk?.message(message)
        publish()
    }

    private func monitor(_ order: ReceiptBinding, product: Product, group: String) {
        guard let original = order.switchFrom else { return }
        switchMonitor?.cancel()
        switchMonitor = Task { [weak self] in
            var delay = 2
            while !Task.isCancelled {
                guard let self, self.observing, self.pending?.uuid == order.uuid else { return }
                if let plan = try? await self.subscription(product), !Task.isCancelled,
                   self.pending?.uuid == order.uuid, plan.original == original,
                   plan.product != order.product, plan.next == order.product {
                    self.current[group] = plan
                    self.complete(plan.changeMessage)
                    return
                }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(15, delay * 2)
            }
        }
    }

    private func storeUnchanged(_ request: UUID) async -> Bool {
        let id = await Storefront.current?.id
        guard request == catalog else { return false }
        guard let storeID, let id else { return true }
        return storeID == id
    }

    func buy(_ plan: Plan) async {
        guard let desk, desk.online, !busy, !loading, let item = products[plan.id],
              let group = item.subscription?.subscriptionGroupID else { return }
        if !observing { observe() }
        preparing = true
        status = nil
        awaitingConfirmation = nil
        let request = catalog
        let previous = current[group]?.original
        publish()
        defer { preparing = false; publish() }
        do {
            guard plan.accepts(item), !Setup.package.isEmpty, !plan.orderValue.isEmpty else { throw Issue.invalid }
            guard SKPaymentQueue.canMakePayments() else { throw Issue("Purchases are unavailable on this device.") }
            guard case .verified(let app) = try await AppTransaction.shared,
                  app.environment == .sandbox, app.bundleID == Bundle.main.bundleIdentifier else {
                throw Issue("Purchases require the App Store sandbox in this build.")
            }
            if await handleExisting(plan.id) { return }
            let product = try await PaymentProduct(plan.id).load()
            guard product.price.decimalValue == item.price,
                  product.priceLocale.currency?.identifier == item.priceFormatStyle.currencyCode,
                  let period = product.subscriptionPeriod,
                  let term = item.subscription?.subscriptionPeriod,
                  Plan.samePeriod(period, term) else {
                await prices()
                throw Issue("Your price changed. Review the new price first.")
            }
            guard await desk.updateProfile(requireRelease: true) else {
                throw Issue("Refresh your account before purchasing.")
            }
            try desk.api.check()
            if let stop = desk.remote["NB01"], !(stop is NSNull) {
                guard let n = stop as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID(), !n.boolValue else {
                    throw Issue("New subscriptions are paused. You can still restore purchases.")
                }
            }
            let active = try await subscription(item)
            if let previous, let active, active.original != previous {
                throw Issue("Your subscription changed. Check prices again.")
            }
            current[group] = active
            guard plan.canSubscribe(held: held, next: next) else {
                throw Issue("This plan is already active or scheduled.")
            }
            _ = try ledger.all()
            if await handleExisting(plan.id) { return }
            guard await storeUnchanged(request) else {
                throw Issue("Your store changed. Check prices again.")
            }
            try desk.api.check()
            let fields: Map = ["rightsName": item.id, "price": product.price.stringValue, "usdPrice": plan.orderValue,
                               "packageName": Setup.package, "versionCode": Setup.version, "payType": "1", "source": "ios"]
            let key = str((desk.remote["ios"] as? Map)?["iosVerifyShareKey"])
            let raw = try await desk.api.call("/app-api/flow/rights-order/buy", "POST", body: fields)
            guard let number = str(raw) else { throw Issue.invalid }
            let order = ReceiptBinding(uuid: UUID(), owner: desk.key, product: item.id, purchase: number,
                                       sandbox: true, switchFrom: active?.original,
                                       requested: active == nil ? nil : Date(), verificationKey: key)
            try ledger.save(order)
            try desk.api.check()
            if await handleExisting(plan.id) {
                try await reportUnsubmitted(order)
                return
            }
            guard await storeUnchanged(request) else {
                try await reportUnsubmitted(order)
                throw Issue("Your store changed. Check prices again.")
            }
            try desk.api.check()
            let payment = SKMutablePayment(product: product)
            payment.applicationUsername = order.uuid.uuidString
            pending = order
            startTimeout()
            log.notice("Order saved. Submitting payment to the App Store.")
            queue.add(payment)
            monitor(order, product: item, group: group)
        } catch {
            status = (error as? Issue)?.description ?? "Purchase could not start. Check your connection and try again."
            log.error("Purchase setup failed, code \((error as NSError).code, privacy: .public)")
        }
    }

    private func send(_ order: ReceiptBinding, transaction: String, status: String) async throws {
        guard let desk, desk.online, order.owner == desk.key, order.sandbox else { throw Issue.access }
        try desk.api.check()
        let receipt = Bundle.main.appStoreReceiptURL.flatMap { try? Data(contentsOf: $0) }?.base64EncodedString() ?? ""
        var fields: Map = ["purchaseID": order.purchase, "transactionId": transaction,
                           "verificationData": receipt, "status": status, "sandBoxTest": order.sandbox]
        if let key = order.verificationKey ?? str((desk.remote["ios"] as? Map)?["iosVerifyShareKey"]) {
            fields["iosVerifyShareKey"] = key
        }
        log.notice("Submitting buySuccess status=\(status, privacy: .public)")
        _ = try await desk.api.call("/app-api/flow/rights-order/buySuccess", "POST", body: fields)
        log.notice("Order callback confirmed.")
    }

    private func reportUnsubmitted(_ order: ReceiptBinding) async throws {
        var failed = order
        failed.failure = "error"
        try ledger.save(failed)
        try await send(failed, transaction: "", status: "error")
        try ledger.remove(failed)
    }

    private func token(_ tx: SKPaymentTransaction) -> UUID? {
        if tx.transactionState == .restored,
           let original = tx.original?.payment.applicationUsername.flatMap(UUID.init(uuidString:)) { return original }
        return tx.payment.applicationUsername.flatMap(UUID.init(uuidString:))
    }

    private func signedTransaction(_ id: String, product: String) async throws -> Transaction? {
        for await entry in Transaction.all {
            guard observing, desk?.online == true, !Task.isCancelled else { throw CancellationError() }
            guard String(entry.unsafePayloadValue.id) == id else { continue }
            let tx = try entry.payloadValue
            guard tx.environment == .sandbox, tx.productID == product, tx.appBundleID == Bundle.main.bundleIdentifier,
                  tx.ownershipType == .purchased, tx.revocationDate == nil else { throw Issue.invalid }
            return tx
        }
        return nil
    }

    private func resumeLedger() async {
        guard let desk, desk.online else { return }
        do {
            for order in try ledger.all() {
                guard let failure = order.failure, !queue.transactions.contains(where: { token($0) == order.uuid }) else { continue }
                do {
                    try await send(order, transaction: "", status: failure)
                    try ledger.remove(order)
                } catch {
                    try desk.api.check()
                    log.error("A previous order status will be retried later.")
                }
            }
            for await entry in Transaction.unfinished {
                try desk.api.check()
                guard case .verified(let tx) = entry, tx.environment == .sandbox, tx.appBundleID == Bundle.main.bundleIdentifier,
                      tx.ownershipType == .purchased, tx.revocationDate == nil, !tx.isUpgraded,
                      let reference = tx.appAccountToken, pending?.uuid != reference,
                      Plan.all.contains(where: { $0.id == tx.productID }),
                      !queue.transactions.contains(where: {
                          $0.transactionIdentifier == String(tx.id) || token($0) == reference
                      }) else { continue }
                let id = String(tx.id)
                let original = String(tx.originalID)
                do {
                    guard var order = try ledger.match(product: tx.productID, token: reference, transaction: id,
                                                       original: original, signedDate: tx.purchaseDate) else { continue }
                    try await confirm(&order, id: id, original: original)
                    try desk.api.check()
                    await tx.finish()
                    await desk.updateProfile()
                } catch {
                    try desk.api.check()
                    log.error("An unfinished transaction will be retried later.")
                }
            }
        } catch { log.error("Order recovery is waiting for another attempt.") }
    }

    private func confirm(_ order: inout ReceiptBinding, id: String, original: String) async throws {
        guard let desk, desk.online, order.owner == desk.key, !id.isEmpty else { throw Issue.invalid }
        let flag = desk.key + ".tx." + id
        if order.confirmed?.contains(id) == true { return }
        order.transaction = order.transaction ?? id
        order.original = order.original ?? original
        if !UserDefaults.standard.bool(forKey: flag) {
            try ledger.save(order)
            try await send(order, transaction: id, status: "purchased")
            try desk.api.check()
        }
        order.confirmed = (order.confirmed ?? []).union([id])
        order.failure = nil
        try ledger.save(order)
        UserDefaults.standard.set(true, forKey: flag)
    }

    private func handleExisting(_ product: String) async -> Bool {
        func relevant(_ tx: SKPaymentTransaction) -> Bool {
            tx.payment.productIdentifier == product && tx.transactionState != .restored && tx.transactionState != .failed
        }
        let matching = queue.transactions.filter(relevant)
        guard !matching.isEmpty else { return false }
        var recovered = false
        await enqueue {
            for tx in matching {
                if await self.process(tx, selected: true) { recovered = true }
            }
        }.value
        if recovered { return true }
        let until = ContinuousClock.now.advanced(by: .seconds(10))
        while observing, desk?.online == true, !Task.isCancelled {
            let remaining = queue.transactions.filter {
                relevant($0) && ($0.transactionState != .purchased || !matching.contains($0) || finishing.contains($0))
            }
            if remaining.isEmpty { return false }
            if remaining.allSatisfy({ finishing.contains($0) }), ContinuousClock.now < until {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return true }
                continue
            }
            status = "Apple is still processing this plan. Restore purchases to check it."
            return true
        }
        return true
    }

    private func finish(_ tx: SKPaymentTransaction) {
        unmatched.remove(tx)
        if finishing.insert(tx).inserted { queue.finishTransaction(tx) }
    }

    private func retryUnmatched() {
        guard observing, !unmatched.isEmpty, retry == nil else { return }
        retry = Task { [weak self] in
            defer { self?.retry = nil }
            for wait in [2, 6, 15] {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                guard let self, self.observing, !self.unmatched.isEmpty else { return }
                await self.enqueue {
                    for tx in Array(self.unmatched) { await self.process(tx) }
                }.value
            }
        }
    }

    @discardableResult
    private func process(_ tx: SKPaymentTransaction, startup: Bool = false, selected: Bool = false) async -> Bool {
        guard let desk, observing, desk.online, !Task.isCancelled, queue.transactions.contains(tx),
              !finishing.contains(tx) else { return false }
        let product = tx.payment.productIdentifier
        guard Plan.all.contains(where: { $0.id == product }) else { return false }
        let state = tx.transactionState
        let reference = token(tx)
        var foreground = pending?.matches(productID: product, token: reference) == true
        if state == .purchasing || state == .deferred {
            if state == .deferred && foreground {
                status = "Waiting for Apple approval."
                endPayment()
            } else if selected {
                status = "Apple is processing your purchase."
            }
            return true
        }
        guard state == .failed || state == .purchased || state == .restored else { return true }
        let restored = state == .restored ? tx.original?.transactionIdentifier : nil
        let identifier = restored ?? tx.transactionIdentifier
        let paid = state != .failed
        do {
            var link: ReceiptBinding?
            if paid {
                link = try ledger.match(product: product, token: reference, transaction: identifier, original: restored)
            } else {
                link = try ledger.incomplete(product: product, token: reference)
                if link == nil && foreground { link = pending }
            }
            var signed: Transaction?
            if paid, link == nil, let identifier {
                signed = try await signedTransaction(identifier, product: product)
                if let signed, reference == nil || signed.appAccountToken == nil || reference == signed.appAccountToken {
                    link = try ledger.match(product: product, token: reference ?? signed.appAccountToken,
                                            transaction: identifier, original: String(signed.originalID),
                                            signedDate: signed.purchaseDate)
                }
            }
            try desk.api.check()
            guard observing, queue.transactions.contains(tx) else { return false }
            guard var order = link else {
                if !paid { finish(tx); return false }
                let replay = startup || (tx.transactionDate.map { $0 <= started } == true)
                if replay, pending == nil, !restoring, let signed,
                   try ledger.canDiscardReplay(signed, started: started, token: reference ?? signed.appAccountToken) {
                    finish(tx)
                    return false
                }
                unmatched.insert(tx)
                retryUnmatched()
                if restoring {
                    restoreIssue = unlinked
                    status = unlinked
                } else if foreground {
                    awaitingConfirmation = pending?.uuid
                    endPayment()
                    status = "Your purchase is awaiting verification. Restore purchases to check again."
                }
                return false
            }
            foreground = foreground || pending?.uuid == order.uuid
            if !paid {
                let canceled = (tx.error as? SKError)?.code == .paymentCancelled
                let result = canceled ? "canceled" : "error"
                order.failure = result
                try ledger.save(order)
                try await send(order, transaction: identifier ?? "", status: result)
                finish(tx)
                try ledger.remove(order)
                if foreground {
                    endPayment()
                    status = canceled ? "Purchase canceled." : (tx.error?.localizedDescription ?? "Purchase failed. Try again.")
                }
                return false
            }
            guard let id = identifier, !id.isEmpty else { throw Issue.invalid }
            let acknowledged = order.confirmed?.contains(id) == true || UserDefaults.standard.bool(forKey: desk.key + ".tx." + id)
            let original = signed.map { String($0.originalID) } ?? order.switchFrom ?? restored ?? id
            try await confirm(&order, id: id, original: original)
            try desk.api.check()
            finish(tx)
            if acknowledged && !foreground { return false }
            await desk.updateProfile()
            try desk.api.check()
            let activated = desk.member == true
            if selected && pending == nil {
                if !held.contains(product) && !next.contains(product),
                   let signed = try? await signedTransaction(id, product: product),
                   let expiry = signed.expirationDate, expiry < Date() { return false }
                await prices()
                status = activated ? "Your earlier purchase is active." : "Your earlier purchase was confirmed. Your membership is updating."
                return true
            }
            if state == .purchased && (pending?.uuid == order.uuid || awaitingConfirmation == order.uuid) {
                var message = activated ? "Purchase successful. Plus is active." : "Purchase confirmed. Your membership is updating."
                if let item = products[product],
                   let group = item.subscription?.subscriptionGroupID,
                   let plan = try? await subscription(item) {
                    current[group] = plan
                    if plan.original == order.switchFrom, plan.product != product, plan.next == product {
                        message = plan.changeMessage
                    }
                }
                if pending?.uuid == order.uuid || awaitingConfirmation == order.uuid {
                    complete(message)
                }
            }
            return true
        } catch {
            guard observing, desk.online, !Task.isCancelled else { return false }
            if queue.transactions.contains(tx) && !finishing.contains(tx) {
                unmatched.insert(tx)
                retryUnmatched()
            }
            let text = (error as? Issue)?.description ?? "Couldn’t confirm the transaction. Restore purchases to retry."
            if restoring { restoreIssue = text }
            if foreground || selected || restoring { status = text }
            if foreground {
                if paid { awaitingConfirmation = pending?.uuid }
                endPayment()
            }
            log.error("Transaction remains in the payment queue, code \((error as NSError).code, privacy: .public)")
            return selected
        }
    }

    func restore() async {
        guard let desk, desk.online, !busy else { return }
        if !observing { observe() }
        restoring = true
        awaitingConfirmation = nil
        restoreIssue = nil
        status = nil
        publish()
        await enqueue {
            await self.resumeLedger()
            for tx in self.queue.transactions { await self.process(tx) }
        }.value
        guard desk.online, observing, restoring else { return }
        startTimeout()
        queue.restoreCompletedTransactions()
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in
            guard observing else { return }
            enqueue {
                for tx in transactions { await self.process(tx) }
            }
        }
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, removedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in
            for tx in transactions {
                finishing.remove(tx)
                unmatched.remove(tx)
            }
        }
    }

    nonisolated func paymentQueueRestoreCompletedTransactionsFinished(_ queue: SKPaymentQueue) {
        Task { @MainActor in
            guard observing else { return }
            enqueue {
                guard let desk = self.desk, self.restoring else { return }
                await desk.updateProfile()
                await self.prices()
                guard self.restoring, desk.online else { return }
                self.timeout?.cancel()
                self.restoring = false
                if desk.member == true { self.status = "Plus is active." }
                else if let problem = self.restoreIssue { self.status = problem }
                else if desk.member == nil { self.status = "Could not check your account. Try restoring again." }
                else { self.status = "No active subscription was found." }
            }
        }
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, restoreCompletedTransactionsFailedWithError error: Error) {
        Task { @MainActor in
            guard observing else { return }
            enqueue {
                guard self.restoring else { return }
                self.timeout?.cancel()
                self.restoring = false
                self.status = error.localizedDescription
            }
        }
    }
}

import XCTest
import AuthenticationServices
import PhotosUI
import StoreKit
@testable import Runner

final class RunnerTests: XCTestCase {
    func testStoreEnvironmentSeparatesFinishMarkers() {
        XCTAssertEqual(StoreEnvironment(.production), .production)
        XCTAssertEqual(StoreEnvironment(.sandbox), .sandbox)
        XCTAssertNil(StoreEnvironment(.xcode))
        XCTAssertNotEqual(StoreEnvironment.production.transactionKey(101), StoreEnvironment.sandbox.transactionKey(101))
    }

    func testProductionAndSandboxDoNotShareReceipts() throws {
        let live = ReceiptBinding(uuid:UUID(), owner:"user", product:"monthly", purchase:"live",
                                  sandbox:false, original:"100", transaction:"101")
        let test = ReceiptBinding(uuid:UUID(), owner:"user", product:"monthly", purchase:"test",
                                  sandbox:true, original:"100", transaction:"101")
        func match(_ store: StoreEnvironment, _ token: UUID? = nil, transaction: String = "101") -> String? {
            ReceiptBinding.resolve([live,test], owner:"user", environment:store, product:"monthly", token:token,
                                   transaction:transaction, original:"100", signedDate:Date())?.purchase
        }
        XCTAssertEqual(match(.production), "live")
        XCTAssertEqual(match(.sandbox), "test")
        XCTAssertEqual(match(.production, live.uuid, transaction:"102"), "live")
        XCTAssertNil(match(.production, test.uuid))
        XCTAssertNil(match(.sandbox, live.uuid))
        let fields = try live.report(status:"purchased", transaction:"101", jws:"header.payload.signature", key:nil)
        XCTAssertEqual(fields["sandBoxTest"] as? Bool, false)
    }

    func testSwitchingFromWeeklyToMonthlyDoesNotRequireManagingSubscriptions() {
        let plan = Plan(id:"monthly",orderValue:"",term:.monthly)
        XCTAssertTrue(plan.canSubscribe(held:[],next:[]))
        XCTAssertTrue(plan.canSubscribe(held:["weekly"],next:[]))
        XCTAssertFalse(plan.canSubscribe(held:["monthly"],next:[]))
        XCTAssertFalse(plan.canSubscribe(held:["weekly"],next:["monthly"]))
    }

    func testSwitchWithoutALocalWeeklyOrderOnlyMatchesTheNewMonthlyPayment() {
        let requested = Date(timeIntervalSince1970:1_700_000_000)
        let order = ReceiptBinding(uuid:UUID(), owner:"a", product:"monthly", purchase:"new",
                                   sandbox:true, switchFrom:"100", requested:requested)
        func resolve(_ id: String, _ token: UUID?, _ date: Date?) -> String? {
            ReceiptBinding.resolve([order], owner:"a", environment:.sandbox, product:"monthly", token:token,
                                   transaction:id, original:"100", signedDate:date)?.purchase
        }
        XCTAssertEqual(resolve("101",order.uuid,nil),"new")
        XCTAssertEqual(resolve("101",nil,requested.addingTimeInterval(1)),"new")
        XCTAssertNil(resolve("100",order.uuid,nil))
        XCTAssertNil(resolve("100",nil,requested.addingTimeInterval(1)))
        XCTAssertNil(resolve("99",nil,requested.addingTimeInterval(-1)))
        XCTAssertNil(resolve("101",nil,nil))
    }

    func testSwitchDoesNotTransferAnEarlierPurchaseOrAnotherAccountsReceipt() {
        let requested = Date(timeIntervalSince1970:1_700_000_000)
        let other = ReceiptBinding(uuid:UUID(), owner:"b", product:"weekly", purchase:"old",
                                   sandbox:true, original:"100", transaction:"100")
        let order = ReceiptBinding(uuid:UUID(), owner:"a", product:"monthly", purchase:"new", sandbox:true,
                                   original:"100", transaction:"102", switchFrom:"100", requested:requested)
        func match(_ token: UUID?, _ id: String, _ date: Date) -> String? {
            ReceiptBinding.resolve([other,order], owner:"a", environment:.sandbox, product:"monthly", token:token,
                                   transaction:id, original:"100", signedDate:date)?.purchase
        }
        XCTAssertNil(match(other.uuid,"103",requested.addingTimeInterval(1)))
        XCTAssertNil(match(nil,"101",requested.addingTimeInterval(-1)))
        XCTAssertNil(match(nil,"100",requested))
        XCTAssertEqual(match(order.uuid,"103",requested.addingTimeInterval(1)),"new")
    }

    func testPlanChangeOnlyConfirmsTheTransactionForTheNewOrder() {
        let token = UUID()
        let binding = ReceiptBinding(uuid:token, owner:"owner", product:"monthly", purchase:"order", sandbox:true)
        XCTAssertFalse(binding.matches(productID:"weekly",token:UUID()))
        XCTAssertFalse(binding.matches(productID:"weekly",token:token))
        XCTAssertFalse(binding.matches(productID:"monthly",token:nil))
        XCTAssertFalse(binding.matches(productID:"monthly",token:UUID()))
        XCTAssertTrue(binding.matches(productID:"monthly",token:token))
    }

    func testStoreKitConfirmationKeepsTheSignedTransactionAndOriginalOrder() throws {
        let order = ReceiptBinding(uuid:UUID(), owner:"user", product:"monthly", purchase:"order-1",
                                   sandbox:true, switchFrom:"100", verificationKey:"initial")
        let proof = "header.payload.signature"
        let fields = try order.report(status:"purchased", transaction:"102", jws:proof, key:"later")
        XCTAssertEqual(fields["purchaseID"] as? String, "order-1")
        XCTAssertEqual(fields["transactionId"] as? String, "102")
        XCTAssertEqual(fields["verificationData"] as? String, proof)
        XCTAssertEqual(fields["status"] as? String, "purchased")
        XCTAssertEqual(fields["sandBoxTest"] as? Bool, true)
        XCTAssertEqual(fields["iosVerifyShareKey"] as? String, "initial")
        XCTAssertThrowsError(try order.report(status:"purchased", transaction:"102", jws:"", key:nil))
        XCTAssertThrowsError(try order.report(status:"purchased", transaction:"", jws:proof, key:nil))
        XCTAssertThrowsError(try order.report(status:"pending", transaction:"", jws:"", key:nil))
        for value in ["error","canceled"] {
            let failure = try order.report(status:value, transaction:"", jws:"", key:nil)
            XCTAssertEqual(failure["verificationData"] as? String, "")
            XCTAssertEqual(failure["transactionId"] as? String, "")
            XCTAssertThrowsError(try order.report(status:value, transaction:"102", jws:proof, key:nil))
        }
    }

    func testLegacyPurchaseBindingStillFindsTheOriginalOrder() throws {
        let token = UUID()
        let raw: Map = ["uuid":token.uuidString,"owner":"a","product":"weekly","purchase":"first","sandbox":true]
        let data = try JSONSerialization.data(withJSONObject:raw)
        var legacy = try JSONDecoder().decode(ReceiptBinding.self, from:data)
        let next = ReceiptBinding(uuid:UUID(), owner:"a", product:"weekly", purchase:"second", sandbox:true)
        func lookup(_ owner: String, _ reference: UUID?) -> String? {
            ReceiptBinding.resolve([legacy,next], owner:owner, environment:.sandbox, product:"weekly", token:reference,
                                   transaction:"101", original:nil, signedDate:nil)?.purchase
        }
        XCTAssertEqual(lookup("a",token),"first")
        XCTAssertNil(lookup("b",token))
        XCTAssertNil(lookup("a",nil))
        legacy.confirmed = ["101"]
        XCTAssertEqual(lookup("a",nil),"first")
        XCTAssertNil(lookup("a",next.uuid))
    }

    func testSwitchRequiresOneMatchingOrderAndVerifiedPurchaseDate() {
        let time = Date(timeIntervalSince1970:1_700_000_000)
        let weekly = ReceiptBinding(uuid:UUID(), owner:"a", product:"weekly", purchase:"one",
                                    sandbox:true, original:"100", transaction:"100")
        var change = ReceiptBinding(uuid:UUID(), owner:"a", product:"monthly", purchase:"two",
                                    sandbox:true, switchFrom:"100", requested:time)
        let duplicate = ReceiptBinding(uuid:UUID(), owner:"a", product:"monthly", purchase:"three",
                                       sandbox:true, switchFrom:"100", requested:time)
        func match(_ date: Date?, original: String = "100", extra: [ReceiptBinding] = []) -> String? {
            ReceiptBinding.resolve([weekly,change] + extra, owner:"a", environment:.sandbox, product:"monthly", token:weekly.uuid,
                                   transaction:"102", original:original, signedDate:date)?.purchase
        }
        XCTAssertNil(match(nil))
        XCTAssertNil(match(time.addingTimeInterval(-1)))
        XCTAssertNil(match(time, original:"999"))
        XCTAssertNil(match(time, extra:[duplicate]))
        XCTAssertEqual(match(time),"two")
        change.failure = "canceled"
        XCTAssertNil(match(time))
    }

    func testRenewalDoesNotUseTheLatestUnrelatedOrder() {
        let original = ReceiptBinding(uuid:UUID(), owner:"a", product:"weekly", purchase:"one",
                                      sandbox:true, original:"100", transaction:"101", confirmed:["101"])
        let unrelated = ReceiptBinding(uuid:UUID(), owner:"a", product:"weekly", purchase:"two", sandbox:true)
        let renewed = ReceiptBinding.resolve([original,unrelated], owner:"a", environment:.sandbox, product:"weekly", token:nil,
                                             transaction:"102", original:"100", signedDate:Date())
        XCTAssertEqual(renewed?.purchase,"one")
        XCTAssertFalse(renewed?.knows("102") ?? true)
        XCTAssertTrue(renewed?.knows("101") == true)
    }

    @MainActor func testOrderAcknowledgementAllowsEmptyDataOnlyOnServiceSuccess() async throws {
        let gateway = Gateway()
        defer { gateway.close() }
        let url = try XCTUnwrap(URL(string:"https://example.invalid"))
        let ok = try XCTUnwrap(HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil))
        let failed = try XCTUnwrap(HTTPURLResponse(url:url,statusCode:500,httpVersion:nil,headerFields:nil))
        let route = "/app-api/flow/rights-order/buySuccess"
        let success = Data(#"{"code":0,"data":null}"#.utf8)
        XCTAssertNoThrow(try gateway.unpack(success,ok,route:route))
        XCTAssertNoThrow(try gateway.unpack(Data(#"{"code":0}"#.utf8),ok,route:route))
        XCTAssertThrowsError(try gateway.unpack(Data(#"{"code":400,"data":true}"#.utf8),ok,route:route))
        XCTAssertThrowsError(try gateway.unpack(success,failed,route:route))
    }

    func testOfflineVideoMatchesFileContentsEvenWithIncorrectSuffix() throws {
        let file = URL.temporaryDirectory.appending(path:UUID().uuidString + ".bin")
        defer { try? FileManager.default.removeItem(at:file) }
        try Data("\u{FEFF}#EXTM3U\r\n#EXT-X-ENDLIST".utf8).write(to:file)
        XCTAssertEqual(try OfflineVideo.format(of:file), .playlist)
        let header = Data([0,0,0,24]) + Data("ftyp".utf8)
        try (header + Data("isom".utf8)).write(to:file)
        XCTAssertEqual(try OfflineVideo.format(of:file), .mp4)
        try (header + Data("qt  ".utf8)).write(to:file)
        XCTAssertEqual(try OfflineVideo.format(of:file), .quickTime)
        try Data("error".utf8).write(to:file)
        XCTAssertEqual(try OfflineVideo.format(of:file), .other)
    }

    func testLocalPlaybackByteRequests() {
        XCTAssertEqual(Loopback.byteRange(" bytes=0-1",count:100), 0..<2)
        XCTAssertEqual(Loopback.byteRange("bytes=25-",count:100), 25..<100)
        XCTAssertEqual(Loopback.byteRange("bytes=-12",count:100), 88..<100)
        XCTAssertEqual(Loopback.byteRange("bytes=22-500",count:100), 22..<100)
        XCTAssertNil(Loopback.byteRange("bytes=100-",count:100))
        XCTAssertNil(Loopback.byteRange("bytes=1-0",count:100))
    }

    func testInterstitialIntervalUsesOnlyImpressionsForThisAccountAndFormat() throws {
        let suite = "Stow.interstitial.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let frequency = AdFrequency(accountKey:"first", defaults:defaults)
        let now = Date(timeIntervalSince1970:1_700_000_000)
        frequency.record(1, at:now)
        XCTAssertTrue(frequency.allows(3, minutes:2, now:now))
        frequency.record(3, at:now)
        let restored = AdFrequency(accountKey:"first", defaults:defaults)
        for minutes: Int64? in [nil, 0] {
            XCTAssertTrue(restored.allows(3, minutes:minutes, now:now))
        }
        XCTAssertFalse(restored.allows(3, minutes:2, now:now.addingTimeInterval(119)))
        XCTAssertTrue(restored.allows(3, minutes:2, now:now.addingTimeInterval(120)))
        XCTAssertFalse(restored.allows(3, minutes:5, now:now.addingTimeInterval(299)))
        XCTAssertTrue(restored.allows(3, minutes:5, now:now.addingTimeInterval(300)))
        XCTAssertTrue(restored.allows(5, minutes:2, now:now))
        let other = AdFrequency(accountKey:"second", defaults:defaults)
        XCTAssertTrue(other.allows(3, minutes:2, now:now))
    }

    func testSampleAppUsesOfficialUnitsEvenWithoutAnAdList() {
        let sample = GooglePlacements(nil, appID:GooglePlacements.sampleAppID)
        XCTAssertTrue(sample.usesSampleUnits)
        XCTAssertEqual(sample.units[1]?.id, "ca-app-pub-3940256099942544/5575463023")
        XCTAssertEqual(sample.units[3]?.id, "ca-app-pub-3940256099942544/4411468910")
        XCTAssertEqual(sample.units[5]?.id, "ca-app-pub-3940256099942544/1712485313")
        XCTAssertEqual(sample.units[3]?.minutes, 0)
        let rows: [Map] = [
            ["adType":1, "displayInterval":20],
            ["adType":"3", "displayInterval":"2", "advertiser":"google",
             "config":["appId":"ca-app-pub-123~456", "adUnitId":"ca-app-pub-123/789"]]
        ]
        let configured = GooglePlacements(rows, appID:GooglePlacements.sampleAppID)
        XCTAssertEqual(configured.units[3]?.id, sample.units[3]?.id)
        XCTAssertEqual(configured.units[3]?.minutes, 2)
        XCTAssertEqual(configured.units[1]?.minutes, 20)
        let live = GooglePlacements(rows, appID:"ca-app-pub-123~456")
        XCTAssertFalse(live.usesSampleUnits)
        XCTAssertEqual(live.units[3]?.id, "ca-app-pub-123/789")
        XCTAssertNil(live.units[1])
        XCTAssertTrue(GooglePlacements(nil, appID:"ca-app-pub-123~456").units.isEmpty)
    }

    func testInterstitialUsesOnlyMatchingGooglePlacementAndItsOwnInterval() throws {
        let app = "ca-app-pub-123~456"
        let unit = "ca-app-pub-123/789"
        let config: Map = ["appId":app, "adUnitId":unit]
        var row: Map = ["adType":"3", "advertiser":" Google ", "config":config]
        let other: Map = ["adType":1, "advertiser":"google", "displayInterval":20, "config":config]
        func placement() throws -> GooglePlacements.Unit {
            let parsed = GooglePlacements([NSNull(), other, row] as [Any], appID:app)
            return try XCTUnwrap(parsed.units[3])
        }
        XCTAssertEqual(try placement().id, unit)
        XCTAssertEqual(try placement().minutes, 0)
        row["displayInterval"] = NSNull()
        XCTAssertEqual(try placement().minutes, 0)
        row["displayInterval"] = "bad"
        XCTAssertEqual(try placement().minutes, 0)
        row["displayInterval"] = 0
        XCTAssertEqual(try placement().minutes, 0)
        row["displayInterval"] = "2"
        row["config"] = String(decoding:try JSONSerialization.data(withJSONObject:config), as:UTF8.self)
        XCTAssertEqual(try placement().minutes, 2)
        XCTAssertNil(GooglePlacements([other], appID:app).units[3])
        XCTAssertNil(GooglePlacements([row], appID:"ca-app-pub-123~999").units[3])
        row["config"] = ["appId":app, "adUnitId":"ca-app-pub-999/789"]
        XCTAssertNil(GooglePlacements([row], appID:app).units[3])
    }

    func testRatingRequestsRespectFirstUseVersionAndCooldown() throws {
        let suite = "Stow.ratings.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let history = RatingHistory(defaults:defaults)
        let start = Date(timeIntervalSince1970:1_700_000_000)
        let day: TimeInterval = 86400
        let eligible = start.addingTimeInterval(day)
        XCTAssertFalse(history.canRequest(version:"1.0", now:start))
        history.openedWorkspace(at:start)
        XCTAssertFalse(history.canRequest(version:"1.0", now:eligible.addingTimeInterval(-1)))
        history.openedWorkspace(at:eligible)
        XCTAssertTrue(history.canRequest(version:"1.0", now:eligible))
        history.recordRequest(version:"1.0", at:eligible)

        let reopened = RatingHistory(defaults:defaults)
        let next = eligible.addingTimeInterval(180 * day)
        XCTAssertFalse(reopened.canRequest(version:"1.0", now:next))
        XCTAssertFalse(reopened.canRequest(version:"1.1", now:next.addingTimeInterval(-1)))
        XCTAssertTrue(reopened.canRequest(version:"1.1", now:next))
    }

    @MainActor func testLogOffIsBoundToTheCurrentMember() async throws {
        let anonymous = Gateway()
        defer { anonymous.close() }
        XCTAssertThrowsError(try anonymous.logOffRequest())
        let credential = Credential(user:"42", token:"member-token", provider:"apple",
                                    apple:nil, refresh:"refresh-token", expiry:nil)
        let gateway = Gateway(credential)
        defer { gateway.close() }
        let request = try gateway.logOffRequest()
        XCTAssertEqual(request.httpMethod,"POST")
        XCTAssertEqual(request.url?.path,Setup.value("API_PREFIX") + "/auth/log-off")
        XCTAssertNil(request.url?.query)
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer member-token")
    }

    @MainActor func testLogOffRequiresAnExplicitBooleanConfirmation() async throws {
        let gateway = Gateway()
        defer { if gateway.active { gateway.close() } }
        let url = try XCTUnwrap(URL(string:"https://example.invalid"))
        let ok = try XCTUnwrap(HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil))
        let failure = try XCTUnwrap(HTTPURLResponse(url:url,statusCode:500,httpVersion:nil,headerFields:nil))
        let success = Data(#"{"code":0,"data":true}"#.utf8)
        let value = try gateway.unpack(success,ok,route:Gateway.logOffRoute)
        XCTAssertEqual(value as? Bool,true)
        XCTAssertThrowsError(try gateway.unpack(success,failure,route:Gateway.logOffRoute))
        for payload in [
            #"{"code":0,"data":false}"#, #"{"code":0,"data":1}"#,
            #"{"code":0,"data":"true"}"#, #"{"code":0}"#,
            #"{"code":200,"data":true}"#, #"{"code":false,"data":true}"#,
            #"{"code":"0","data":true}"#, #"{"data":true}"#
        ] {
            XCTAssertThrowsError(try gateway.unpack(Data(payload.utf8),ok,route:Gateway.logOffRoute))
        }
        gateway.close()
        XCTAssertThrowsError(try gateway.unpack(success,ok,route:Gateway.logOffRoute))
    }

    @MainActor func testAppleRestorationConfirmsOnlyMissingAuthorization() async throws {
        typealias State = ASAuthorizationAppleIDProvider.CredentialState
        let cases: [([State], Bool?)] = [
            ([.authorized], nil),
            ([.notFound, .authorized], nil),
            ([.notFound, .notFound], true),
            ([.revoked], true),
            ([.notFound, .revoked], true),
            ([.transferred], false)
        ]
        for (states, expectedDenial) in cases {
            var remaining = states[...]
            var denied: Bool?
            do {
                try await AppleAuthorization.verify(retryDelay:.zero) {
                    guard let state = remaining.popFirst() else {
                        XCTFail("Unexpected Apple lookup")
                        throw CancellationError()
                    }
                    return state
                }
            } catch let issue as Issue {
                denied = issue.denied
            }
            XCTAssertTrue(remaining.isEmpty)
            XCTAssertEqual(denied, expectedDenial)
        }
    }

    @MainActor func testAppleRetryFailureDoesNotInvalidateSavedCredentials() async throws {
        var calls = 0
        do {
            try await AppleAuthorization.verify(retryDelay:.zero) {
                calls += 1
                if calls == 1 { return .notFound }
                throw URLError(.notConnectedToInternet)
            }
            XCTFail("An unverified Apple account must not refresh")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        XCTAssertEqual(calls, 2)
    }

    @MainActor func testGoogleRestorationRetriesOnceAndBindsTheOriginalAccount() async throws {
        let saved = try XCTUnwrap(GoogleAuthorization(token:"before",subject:"first"))
        let fresh = try XCTUnwrap(GoogleAuthorization(token:"after",subject:"first"))
        var calls = 0
        let result = try await GoogleAuthorization.restore(matching:saved.subjectHash,retryDelay:.zero) {
            calls += 1
            if calls == 1 { throw NSError(domain:"com.google.GIDSignIn",code:-4) }
            return fresh
        }
        XCTAssertEqual(calls,2)
        XCTAssertEqual(result.token,"after")
        do {
            _ = try await GoogleAuthorization.restore(matching:saved.subjectHash,retryDelay:.zero) {
                GoogleAuthorization(token:"after",subject:"second")
            }
            XCTFail("A different Google account must not reach the login endpoint")
        } catch let issue as Issue {
            XCTAssertTrue(issue.denied)
        }
    }

    @MainActor func testGoogleRestorationDistinguishesMissingExpiredAndTransientCredentials() async {
        let sdk = "com.google.GIDSignIn"
        let cases: [(NSError, Int, Bool)] = [
            (NSError(domain:sdk,code:-4),2,true),
            (NSError(domain:sdk,code:-2),2,false),
            (NSError(domain:sdk,code:-11),1,true),
            (NSError(domain:"org.openid.appauth.oauth_token",code:-10),1,true),
            (NSError(domain:NSURLErrorDomain,code:NSURLErrorNotConnectedToInternet),1,false),
            (NSError(domain:"other",code:-4),1,false)
        ]
        for (failure, expectedCalls, denied) in cases {
            var calls = 0
            do {
                _ = try await GoogleAuthorization.restore(matching:nil,retryDelay:.zero) {
                    calls += 1
                    throw failure
                }
                XCTFail("An unverified Google account must not sign in")
            } catch {
                XCTAssertEqual((error as? Issue)?.denied ?? false,denied)
            }
            XCTAssertEqual(calls,expectedCalls)
        }
    }

    func testPreviousGoogleCredentialsRemainReadable() throws {
        let old = Data(#"{"user":"42","token":"prior","provider":"google"}"#.utf8)
        let saved = try JSONDecoder().decode(Credential.self,from:old)
        XCTAssertEqual(saved.user,"42")
        XCTAssertNil(saved.googleSubjectHash)
    }

    @MainActor func testSignInSeparatesHTTPAndServiceErrorsWithoutEchoingTheResponse() throws {
        let gateway = Gateway()
        defer { gateway.close() }
        for provider in ["apple", "google"] {
            let route = "auth/" + provider + "-login"
            let request = try gateway.request(route, method:"POST")
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.path, Setup.value("API_PREFIX") + "/" + route)
            XCTAssertNil(request.value(forHTTPHeaderField:"Authorization"))
            let serviceError = Data(#"{"code":500,"msg":"private detail"}"#.utf8)
            for (status, payload, expected) in [
                (200, serviceError, "HTTP 200, code 500"),
                (500, serviceError, "HTTP 500, code 500"),
                (500, Data("private detail".utf8), "HTTP 500")
            ] {
                let response = try XCTUnwrap(HTTPURLResponse(url:url, statusCode:status, httpVersion:nil, headerFields:nil))
                XCTAssertThrowsError(try gateway.unpack(payload, response, route:route)) { error in
                    XCTAssertEqual((error as? Issue)?.description, "Sign-in failed (\(expected)). Try again later.")
                }
            }
        }
    }

    @MainActor func testRequestOmitsInputAndPreservesLanguage() async throws {
        let gateway = Gateway()
        defer { gateway.close() }
        let fields = ["lang":"zh-Hans-CN","input":"keyboard","query":" input + draft "]
        let request = try gateway.request("release-package/getV2",method:"GET",query:fields)
        let url = try XCTUnwrap(request.url)
        let query = try XCTUnwrap(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems)
        XCTAssertFalse(query.contains { $0.name == "input" })
        XCTAssertEqual(query.first { $0.name == "lang" }?.value,"zh-Hans-CN")
        XCTAssertEqual(query.first { $0.name == "query" }?.value," input + draft ")
        let batch = try XCTUnwrap(Gateway.requestFields([["items":[fields]]]) as? [Map])
        let items = try XCTUnwrap(batch.first?["items"] as? [[String:String]])
        XCTAssertEqual(items.first,["lang":"zh-Hans-CN","query":" input + draft "])
    }

    func testReviewBatchIsOptionalAndExportNeverFallsBackToAllFiles() throws {
        var original = Record()
        original.proof = [
            "a": Proof(title:"Alpha", decision:"Keep", comment:""),
            "b": Proof(title:"Beta", decision:"Hold", comment:""),
            "c": Proof(title:"Gamma", decision:"Revise", comment:"Private")
        ]
        let older = try JSONEncoder().encode(original)
        var record = try JSONDecoder().decode(Record.self, from:older)
        XCTAssertNil(record.proof["a"]?.changes)
        record.proof["b"]?.changes = [ReviewChange(note:"Cut", seconds:0, done:false)]
        XCTAssertNil(record.reviewBatch)
        XCTAssertTrue(record.reviewsForExport(batch:true).isEmpty)
        record.reviewBatch = ["b","pending","a"]
        let saved = try JSONDecoder().decode(Record.self, from:JSONEncoder().encode(record))
        XCTAssertEqual(saved.proof["b"]?.changes?.first?.seconds, 0)
        XCTAssertEqual(saved.reviewsForExport(batch:true).map(\.title), ["Beta","Alpha"])
        XCTAssertEqual(saved.reviewsForExport(batch:false).map(\.title), ["Alpha","Beta","Gamma"])
    }

    func testRegistrationSignals() {
        XCTAssertEqual(registrationFlag(["isNewUser": NSNull(), "isNew": 1]), true)
        XCTAssertEqual(registrationFlag(["isNewUser": false, "newUser": true]), false)
        XCTAssertNil(registrationFlag([:]))
        let login = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(registrationFlag(["createTime": 1_799_999_990], firstAccess: login), true)
        XCTAssertEqual(registrationFlag(["createTime": 1_799_999_940], firstAccess: login), false)
    }

    func testSiteNavigationStaysOnOfficialHTTPSHosts() throws {
        for key in Setup.policyKeys {
            XCTAssertTrue(SiteNavigation.allows(URL(string:Setup.value(key))))
        }
        for address in ["http://www.stow.lol/", "https://www.stow.lol.example.invalid/",
                        "https://www.stow.lol@elsewhere.invalid/", "https://user@www.stow.lol/",
                        "https://www.stow.lol:8443/", "https://elsewhere.invalid/"] {
            XCTAssertFalse(SiteNavigation.allows(try XCTUnwrap(URL(string:address))))
        }
    }

    func testLinkValidation() {
        XCTAssertEqual(shortCode("abc-99"), "abc-99")
        XCTAssertNil(shortCode("../abc"))
        XCTAssertNil(shortCode(".."))
        XCTAssertNil(shortCode(""))
    }

    func testSchemeWinsBeforeOrAfterLogin() throws {
        let url = try XCTUnwrap(URL(string:"stow://open?link=A"))
        var launch = ShareLaunch()
        XCTAssertTrue(launch.open(url))
        launch.signedIn(["shortLink":"B"])
        XCTAssertEqual(launch.code,"A")
        XCTAssertFalse(launch.openedAtSignIn)
        launch.shown(launch.id)
        launch.signedIn(["shortlink":"B"])
        XCTAssertNil(launch.code)

        launch.endSession()
        launch.signedIn(["shortLink":NSNull(), "shortlink":"B"])
        XCTAssertEqual(launch.code,"B")
        XCTAssertTrue(launch.openedAtSignIn)
        let fallback = launch.id
        XCTAssertTrue(launch.open(url))
        launch.shown(fallback)
        XCTAssertEqual(launch.code,"A")
        XCTAssertFalse(launch.openedAtSignIn)
    }

    func testEveryOpenHasItsOwnDeliveryAndOnlyTheLatestCanBeCleared() throws {
        let url = try XCTUnwrap(URL(string:"stow://open?link=A"))
        var launch = ShareLaunch()
        launch.signedIn([:])
        XCTAssertNil(launch.code)
        XCTAssertTrue(launch.open(url))
        let first = launch.id
        launch.shown(first)
        XCTAssertTrue(launch.open(url))
        XCTAssertNotEqual(launch.id,first)
        launch.shown(first)
        XCTAssertEqual(launch.code,"A")
        XCTAssertTrue(launch.open(try XCTUnwrap(URL(string:"stow://open?link=C"))))
        XCTAssertEqual(launch.code,"C")
        launch.endSession()
        XCTAssertNil(launch.code)
    }

    func testOnlyUnopenedExternalLinksSurviveForcedSignIn() throws {
        var launch = ShareLaunch()
        launch.signedIn(["shortLink":"B"])
        launch.endSession(reconnecting:true)
        XCTAssertNil(launch.code)
        XCTAssertFalse(launch.openedAtSignIn)
        let url = try XCTUnwrap(URL(string:"stow://open?link=A"))
        XCTAssertTrue(launch.open(url))
        launch.endSession(reconnecting:true)
        launch.signedIn(["shortLink":"B"])
        XCTAssertEqual(launch.code,"A")
        launch.shown(launch.id)
        launch.endSession(reconnecting:true)
        launch.signedIn(["shortLink":"C"])
        XCTAssertEqual(launch.code,"C")
    }

    func testInvalidOrUnrelatedCallbacksDoNotClaimLoginFallback() throws {
        var launch = ShareLaunch()
        for raw in ["stow://open?link=", "stow://open?link=..", "stow://other?link=A",
                    "other://open?link=A", "stow://open?link=%2Fprivate"] {
            let url = try XCTUnwrap(URL(string:raw))
            XCTAssertFalse(launch.open(url))
        }
        launch.signedIn(["shortLink":"B"])
        XCTAssertEqual(launch.code,"B")
    }

    func testInvalidUploadQuotaIsNotUnlimited() {
        let limits = Limits(["quotaConfig":["uploadMaxBytes":-1, "activeLinkLimit":0]])
        XCTAssertEqual(limits.file,0)
        XCTAssertEqual(limits.links,0)
    }

    @MainActor func testVideoPickersAllowMultipleSelectionAndCancelCleanly() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene:scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let files = DeviceFiles()
        func presented<T: UIViewController>(_ type: T.Type) async throws -> T {
            for _ in 0..<100 {
                if let picker = host.presentedViewController as? T, !picker.isBeingPresented {
                    return picker
                }
                try await Task.sleep(for:.milliseconds(30))
            }
            return try XCTUnwrap(host.presentedViewController as? T)
        }

        let photos = Task { try await files.chooseVideos(from:host) }
        let gallery = try await presented(PHPickerViewController.self)
        XCTAssertEqual(gallery.configuration.filter, .videos)
        XCTAssertEqual(gallery.configuration.selectionLimit, 0)
        XCTAssertEqual(gallery.configuration.preferredAssetRepresentationMode, .current)
        files.picker(gallery, didFinishPicking:[])
        let selection = try await photos.value
        XCTAssertTrue(selection.isEmpty)

        let documents = Task { try await files.choose(from:host, videosOnly:true) }
        let browser = try await presented(UIDocumentPickerViewController.self)
        XCTAssertTrue(browser.allowsMultipleSelection)
        files.documentPickerWasCancelled(browser)
        browser.dismiss(animated:false)
        let urls = try await documents.value
        XCTAssertTrue(urls.isEmpty)
    }
}

import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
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

    func testRegistrationSignals() {
        XCTAssertEqual(registrationFlag(["isNewUser": NSNull(), "isNew": 1]), true)
        XCTAssertEqual(registrationFlag(["isNewUser": false, "newUser": true]), false)
        XCTAssertNil(registrationFlag([:]))
        let login = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(registrationFlag(["createTime": 1_799_999_990], firstAccess: login), true)
        XCTAssertEqual(registrationFlag(["createTime": 1_799_999_940], firstAccess: login), false)
    }

    func testLinkValidation() {
        XCTAssertEqual(shortCode("abc-99"), "abc-99")
        XCTAssertNil(shortCode("../abc"))
        XCTAssertNil(shortCode(".."))
        XCTAssertNil(shortCode(""))
    }

    func testInvalidUploadQuotaIsNotUnlimited() {
        let limits = Limits(["quotaConfig":["uploadMaxBytes":-1, "activeLinkLimit":0]])
        XCTAssertEqual(limits.file,0)
        XCTAssertEqual(limits.links,0)
    }
}

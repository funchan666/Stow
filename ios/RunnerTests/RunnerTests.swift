import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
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

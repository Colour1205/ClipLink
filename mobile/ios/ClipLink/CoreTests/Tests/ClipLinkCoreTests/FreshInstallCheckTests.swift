import XCTest
@testable import ClipLinkCore

/// What a launch does about the Keychain items an earlier install left behind.
final class FreshInstallCheckTests: XCTestCase {

    private func action(
        marked: Bool = false,
        hasStoredData: Bool = false,
        consentedBefore: Bool = false,
        keychainReadable: Bool = true
    ) -> FreshInstallCheck.Action {
        FreshInstallCheck(
            marked: marked,
            hasStoredData: hasStoredData,
            consentedBefore: consentedBefore,
            keychainReadable: keychainReadable
        ).action
    }

    func testAFreshInstallClearsTheKeychainThenMarks() {
        XCTAssertEqual(action(), .clearKeychainThenMark)
    }

    func testAMarkedInstallDoesNothing() {
        XCTAssertEqual(action(marked: true), .nothing)
        XCTAssertEqual(action(marked: true, keychainReadable: false), .nothing)
    }

    func testAnUpgradeWithStoredDataKeepsItsIdentity() {
        XCTAssertEqual(action(hasStoredData: true), .mark)
        XCTAssertEqual(action(hasStoredData: true, keychainReadable: false), .mark)
    }

    func testAnUpgradeWithConsentKeepsItsIdentity() {
        XCTAssertEqual(action(consentedBefore: true), .mark)
        XCTAssertEqual(action(consentedBefore: true, keychainReadable: false), .mark)
    }

    func testALockedKeychainWaitsRatherThanGuessing() {
        XCTAssertEqual(action(keychainReadable: false), .wait)
    }
}

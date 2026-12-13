import XCTest
@testable import ClipLinkCore

/// Who an automatic dial goes on with once the answerer has said who it is.
final class AutoDialGateTests: XCTestCase {

    // "A" sorts before "Z": a device whose id is "Z" is meant to dial "A".
    private let own = "Z"

    private func admits(
        _ answerer: String,
        expected: String? = "B",
        connected: Set<String> = [],
        trusted: Set<String> = ["B"],
        ignoreTieBreaker: Bool = false,
        passcode: Bool = false
    ) -> Bool {
        AutoDialGate.admits(
            answerer: answerer,
            expected: expected,
            ownId: own,
            connected: connected,
            trusted: trusted,
            ignoreTieBreaker: ignoreTieBreaker,
            provesPasscode: { passcode }
        )
    }

    func testTheTrustedDeviceItWasAimedAtIsGoneOnWith() {
        XCTAssertTrue(admits("B"))
    }

    func testAStrangerAtTheOldAddressIsDroppedSoItGetsNoPairingRequest() {
        XCTAssertFalse(admits("A"))
        XCTAssertFalse(admits("A", ignoreTieBreaker: true))
    }

    func testAnotherTrustedDeviceAtTheOldAddressIsKept() {
        XCTAssertTrue(admits("A", trusted: ["A", "B"]))
    }

    func testAnotherTrustedDeviceAlreadyConnectedIsNotDialledTwice() {
        XCTAssertFalse(admits("A", connected: ["A"], trusted: ["A", "B"]))
    }

    func testAPasscodeProofCountsAsTrust() {
        XCTAssertTrue(admits("A", trusted: ["B"], passcode: true))
    }
}

import PithCore
import PithMacCore
import XCTest

@MainActor
final class SyncSetupFlowTests: XCTestCase {
    private let key = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRSQ"
    private let graph = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
    private var invite: String {
        "pith-sync://join?server=https%3A%2F%2Fsync.example.com&graph=\(graph)&key=\(key)"
    }

    func testJoiningPicksUpAnInviteFromTheClipboardAndNeedsOnlyThePassword() {
        let flow = SyncSetupFlow()
        flow.startJoin(clipboard: "  \(invite)\n")
        XCTAssertEqual(flow.step, .invite)
        XCTAssertEqual(flow.inviteText, invite)
        XCTAssertEqual(flow.invite, FfiSyncInvite(serverUrl: "https://sync.example.com", graphId: graph, key: key, token: nil))
        XCTAssertFalse(flow.inviteCarriesPassword)
        XCTAssertFalse(flow.canJoinWithInvite)
        flow.password = "  "
        XCTAssertFalse(flow.canJoinWithInvite)
        flow.password = "secret"
        XCTAssertTrue(flow.canJoinWithInvite)
    }

    func testAnInviteWithThePasswordJoinsWithoutTypingIt() {
        let flow = SyncSetupFlow()
        flow.startJoin(clipboard: "\(invite)&token=s3cret%20pass")
        XCTAssertTrue(flow.inviteCarriesPassword)
        XCTAssertEqual(flow.invitePassword, "s3cret pass")
        XCTAssertTrue(flow.canJoinWithInvite)
        flow.password = " typed "
        XCTAssertEqual(flow.invitePassword, "s3cret pass")
    }

    func testAnInviteWithoutThePasswordUsesTheTypedOne() {
        let flow = SyncSetupFlow()
        flow.startJoin(clipboard: invite)
        XCTAssertFalse(flow.inviteCarriesPassword)
        XCTAssertFalse(flow.canJoinWithInvite)
        flow.password = " typed "
        XCTAssertEqual(flow.invitePassword, "typed")
        XCTAssertTrue(flow.canJoinWithInvite)
    }

    func testJoiningIgnoresAClipboardThatIsNotAnInvite() {
        let flow = SyncSetupFlow()
        flow.startJoin(clipboard: "https://example.com")
        XCTAssertEqual(flow.step, .invite)
        XCTAssertEqual(flow.inviteText, "")
        XCTAssertNil(flow.invite)
    }

    func testManualEntryStartsFromTheInviteAndGoesBackToIt() {
        let flow = SyncSetupFlow()
        flow.startJoin(clipboard: invite)
        flow.startManualJoin()
        XCTAssertEqual(flow.step, .manual)
        XCTAssertEqual(flow.server, "sync.example.com")
        XCTAssertEqual(flow.graphId, graph)
        XCTAssertEqual(flow.key, key)
        flow.back()
        XCTAssertEqual(flow.step, .invite)
    }

    func testManualEntryFromTheStartGoesBackToTheStart() {
        let flow = SyncSetupFlow()
        flow.startManualJoin()
        XCTAssertEqual(flow.step, .manual)
        flow.back()
        XCTAssertEqual(flow.step, .start)
    }

    func testManualJoinNeedsEveryFieldAndAValidKey() {
        let flow = SyncSetupFlow()
        flow.startManualJoin()
        flow.server = "sync.example.com"
        flow.password = "secret"
        flow.graphId = graph
        XCTAssertEqual(flow.keyHint, .empty(total: 52))
        flow.enterKey("abcd-efgh")
        XCTAssertEqual(flow.key, "ABCDEFGH")
        XCTAssertEqual(flow.keyHint, .counting(8, total: 52))
        XCTAssertFalse(flow.canJoinManually)
        flow.enterKey(key.lowercased())
        XCTAssertEqual(flow.keyHint, .valid)
        XCTAssertTrue(flow.canJoinManually)
        flow.graphId = "not-a-graph"
        XCTAssertFalse(flow.canJoinManually)
        flow.graphId = graph
        flow.enterKey(String(key.dropLast()) + "T")
        XCTAssertEqual(flow.keyHint, .invalid)
        XCTAssertFalse(flow.canJoinManually)
    }

    func testSetupNeedsServerAndPasswordThenASavedKey() {
        let flow = SyncSetupFlow()
        flow.startSetup()
        XCTAssertEqual(flow.step, .server)
        flow.continueSetup()
        XCTAssertEqual(flow.step, .server)
        flow.server = "sync.example.com/"
        flow.password = "secret"
        XCTAssertEqual(flow.normalizedServer, "https://sync.example.com")
        flow.continueSetup()
        XCTAssertEqual(flow.step, .key)
        XCTAssertTrue(syncValidateKey(raw: flow.generatedKey))
        XCTAssertFalse(flow.canTurnOn)
        flow.hasSavedKey = true
        XCTAssertTrue(flow.canTurnOn)
    }

    func testGoingBackFromTheKeyKeepsTheSameKeyButAsksToSaveItAgain() {
        let flow = SyncSetupFlow()
        flow.startSetup()
        flow.server = "sync.example.com"
        flow.password = "secret"
        flow.continueSetup()
        let generated = flow.generatedKey
        flow.hasSavedKey = true
        flow.back()
        XCTAssertEqual(flow.step, .server)
        flow.continueSetup()
        XCTAssertEqual(flow.generatedKey, generated)
        XCTAssertFalse(flow.hasSavedKey)
    }

    func testResetClearsEverythingAndReturnsToTheStart() {
        let flow = SyncSetupFlow()
        flow.startJoin(clipboard: invite)
        flow.password = "secret"
        flow.reset()
        XCTAssertEqual(flow.step, .start)
        XCTAssertEqual(flow.inviteText, "")
        XCTAssertEqual(flow.password, "")
        XCTAssertNil(flow.invite)
    }
}

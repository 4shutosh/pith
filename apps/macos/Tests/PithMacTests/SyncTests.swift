import Darwin
import Foundation
import PithCore
import PithMacCore
import XCTest

@MainActor
final class SyncTests: XCTestCase {
    private let meta = FfiTxMeta(writer: .user, actor: "me", session: nil, summary: "test", undoGroup: nil)

    private final class TestSyncServer {
        let port: UInt16
        let dbPath: String
        let token: String
        let binaryPath: String
        private var process: Process?

        var baseUrl: String { "http://127.0.0.1:\(port)" }

        init(token: String = "test-sync-token-0123456789abcdefghij") throws {
            self.port = try Self.pickFreePort()
            self.dbPath = NSTemporaryDirectory() + "pith-mac-server-\(UUID().uuidString).db"
            self.token = token
            let repoRoot = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            let debugBin = repoRoot.appendingPathComponent("target/debug/pith-server").path
            let releaseBin = repoRoot.appendingPathComponent("target/release/pith-server").path
            if FileManager.default.isExecutableFile(atPath: debugBin) {
                self.binaryPath = debugBin
            } else if FileManager.default.isExecutableFile(atPath: releaseBin) {
                self.binaryPath = releaseBin
            } else {
                throw XCTSkip("pith-server binary not built; run cargo build -p pith-server")
            }
            try start()
        }

        func start() throws {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binaryPath)
            proc.arguments = [
                "--bind", "127.0.0.1:\(port)",
                "--db", dbPath,
            ]
            proc.environment = ProcessInfo.processInfo.environment.merging(["PITH_SERVER_TOKEN": token]) { _, new in new }
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try proc.run()
            self.process = proc
            try waitUntilReady()
        }

        func stop() {
            guard let proc = process else { return }
            proc.terminate()
            proc.waitUntilExit()
            process = nil
        }

        func cleanup() {
            stop()
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: dbPath + suffix)
            }
        }

        private func waitUntilReady() throws {
            let deadline = Date().addingTimeInterval(5.0)
            while Date() < deadline {
                if Self.canConnect(port: port) {
                    return
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
            throw NSError(domain: "SyncTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "pith-server did not start on port \(port)"])
        }

        private static func pickFreePort() throws -> UInt16 {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else {
                throw NSError(domain: "SyncTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "socket() failed"])
            }
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            addr.sin_port = 0
            let bindResult = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bindResult == 0 else {
                throw NSError(domain: "SyncTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "bind() failed"])
            }
            var bound = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let nameResult = withUnsafeMutablePointer(to: &bound) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(fd, $0, &len)
                }
            }
            guard nameResult == 0 else {
                throw NSError(domain: "SyncTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "getsockname() failed"])
            }
            return UInt16(bigEndian: bound.sin_port)
        }

        private static func canConnect(port: UInt16) -> Bool {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            addr.sin_port = port.bigEndian
            return withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
        }
    }

    private func makeController(dbPath: String) throws -> OutlinerController {
        let graph = try PithGraph.open(path: dbPath)
        return try OutlinerController(
            graph: graph,
            worker: try GraphWorker(path: dbPath),
            background: try GraphWorker(path: dbPath, qos: .utility),
            dbPath: dbPath,
            credentialStore: InMemoryCredentialStore(),
            autoStartSync: false
        )
    }

    private func removeDb(_ path: String) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: path + suffix)
        }
    }

    func testTwoAppInstancesConvergeAcrossServerStopAndRestart() async throws {
        let server = try TestSyncServer()
        defer { server.cleanup() }

        let dbA = NSTemporaryDirectory() + "pith-sync-a-\(UUID().uuidString).db"
        let dbB = NSTemporaryDirectory() + "pith-sync-b-\(UUID().uuidString).db"
        defer {
            removeDb(dbA)
            removeDb(dbB)
        }

        let appA = try makeController(dbPath: dbA)
        let appB = try makeController(dbPath: dbB)

        let key = syncGenerateKey()
        try await appA.sync.setupSync(serverUrl: server.baseUrl, token: server.token, key: key, startLoop: false)
        let graphId = try XCTUnwrap(appA.sync.credentials?.graphId)

        let pageId = newId()
        let firstBlockId = newId()
        _ = try appA.graph.applyOps(
            ops: [
                .createPage(id: pageId, title: "Shared", journalDay: nil, documentMode: false),
                .insertBlock(id: firstBlockId, pageId: pageId, parentId: nil, orderKey: "a0", content: "from A"),
            ],
            meta: meta
        )
        appA.applyChanges()
        await appA.sync.syncNow()

        try await appB.sync.joinSync(serverUrl: server.baseUrl, token: server.token, key: key, graphId: graphId, startLoop: false)
        await appB.sync.syncNow()
        appB.selectPage(pageId)
        XCTAssertEqual(appB.rows.map(\.rawContent), ["from A"])

        server.stop()

        _ = try appA.graph.applyOps(
            ops: [.insertBlock(id: newId(), pageId: pageId, parentId: nil, orderKey: "a1", content: "offline A")],
            meta: meta
        )
        appA.applyChanges()
        _ = try appB.graph.applyOps(
            ops: [.insertBlock(id: newId(), pageId: pageId, parentId: nil, orderKey: "a2", content: "offline B")],
            meta: meta
        )
        appB.applyChanges()

        await appA.sync.syncNow()
        await appB.sync.syncNow()
        if case .offline = appA.sync.phase {
        } else {
            XCTFail("expected offline phase on appA while server stopped, got \(appA.sync.phase)")
        }
        if case .offline = appB.sync.phase {
        } else {
            XCTFail("expected offline phase on appB while server stopped, got \(appB.sync.phase)")
        }

        try server.start()
        try await Task.sleep(nanoseconds: 1_300_000_000)

        await appA.sync.syncNow()
        await appB.sync.syncNow()
        await appA.sync.syncNow()

        appA.selectPage(pageId)
        appB.selectPage(pageId)
        let expected = ["from A", "offline A", "offline B"]
        XCTAssertEqual(appA.rows.map(\.rawContent), expected)
        XCTAssertEqual(appB.rows.map(\.rawContent), expected)
        XCTAssertEqual(appA.sync.phase, .synced)
        XCTAssertEqual(appB.sync.phase, .synced)
    }

    func testConflictAppearsInListAndJumpsToCopyBlock() async throws {
        let server = try TestSyncServer()
        defer { server.cleanup() }

        let dbA = NSTemporaryDirectory() + "pith-conflict-a-\(UUID().uuidString).db"
        let dbB = NSTemporaryDirectory() + "pith-conflict-b-\(UUID().uuidString).db"
        defer {
            removeDb(dbA)
            removeDb(dbB)
        }

        let appA = try makeController(dbPath: dbA)
        let appB = try makeController(dbPath: dbB)
        let key = syncGenerateKey()

        try await appA.sync.setupSync(serverUrl: server.baseUrl, token: server.token, key: key, startLoop: false)
        let graphId = try XCTUnwrap(appA.sync.credentials?.graphId)

        let pageId = newId()
        let blockId = newId()
        _ = try appA.graph.applyOps(
            ops: [
                .createPage(id: pageId, title: "ConflictPage", journalDay: nil, documentMode: false),
                .insertBlock(id: blockId, pageId: pageId, parentId: nil, orderKey: "a0", content: "original"),
            ],
            meta: meta
        )
        await appA.sync.syncNow()

        try await appB.sync.joinSync(serverUrl: server.baseUrl, token: server.token, key: key, graphId: graphId, startLoop: false)
        await appB.sync.syncNow()

        _ = try appA.graph.applyOps(
            ops: [.updateBlock(id: blockId, content: "edit from A", expectedVersion: nil)],
            meta: meta
        )
        _ = try appB.graph.applyOps(
            ops: [.updateBlock(id: blockId, content: "edit from B", expectedVersion: nil)],
            meta: meta
        )

        await appA.sync.syncNow()
        await appB.sync.syncNow()

        XCTAssertEqual(appB.sync.conflicts.count, 1)
        let conflict = try XCTUnwrap(appB.sync.conflicts.first)
        XCTAssertEqual(conflict.kind, "edit_edit")
        XCTAssertNotNil(conflict.copyId)
        XCTAssertEqual(conflict.targetBlockId, conflict.copyId)

        appB.openBlock(id: conflict.targetBlockId)
        XCTAssertEqual(appB.selectedPageId, pageId)
        XCTAssertEqual(appB.focusedBlockId, conflict.targetBlockId)
        let focusedRow = try XCTUnwrap(appB.rows.first { $0.id == conflict.targetBlockId })
        XCTAssertTrue(focusedRow.rawContent.contains("edit from B"))
        XCTAssertTrue(focusedRow.rawContent.contains("conflict-of:: ((\(blockId)))"))
    }

    func testTypingNeverWaitsOnSyncCycle() async throws {
        let server = try TestSyncServer()
        defer { server.cleanup() }

        let dbA = NSTemporaryDirectory() + "pith-perf-a-\(UUID().uuidString).db"
        let dbB = NSTemporaryDirectory() + "pith-perf-b-\(UUID().uuidString).db"
        defer {
            removeDb(dbA)
            removeDb(dbB)
        }

        let appA = try makeController(dbPath: dbA)
        let appB = try makeController(dbPath: dbB)
        let key = syncGenerateKey()

        try await appA.sync.setupSync(serverUrl: server.baseUrl, token: server.token, key: key, startLoop: false)
        let graphId = try XCTUnwrap(appA.sync.credentials?.graphId)

        let pageId = newId()
        let typingBlockId = newId()
        _ = try appA.graph.applyOps(
            ops: [
                .createPage(id: pageId, title: "TypingPage", journalDay: nil, documentMode: false),
                .insertBlock(id: typingBlockId, pageId: pageId, parentId: nil, orderKey: "a0", content: "initial"),
            ],
            meta: meta
        )
        await appA.sync.syncNow()

        try await appB.sync.joinSync(serverUrl: server.baseUrl, token: server.token, key: key, graphId: graphId, startLoop: false)
        await appB.sync.syncNow()

        let remotePageId = newId()
        _ = try appA.graph.applyOps(
            ops: [.createPage(id: remotePageId, title: "RemoteBurst", journalDay: nil, documentMode: false)],
            meta: meta
        )
        var orderKey: String? = nil
        for i in 0..<250 {
            orderKey = try orderKeyBetween(lower: orderKey, upper: nil)
            _ = try appA.graph.applyOps(
                ops: [.insertBlock(id: newId(), pageId: remotePageId, parentId: nil, orderKey: orderKey!, content: "remote burst \(i)")],
                meta: meta
            )
        }
        await appA.sync.syncNow()

        appB.selectPage(pageId)
        appB.focusBlock(typingBlockId)

        let syncTask = Task {
            await appB.sync.syncNow()
        }

        var samples: [Double] = []
        for i in 0..<20 {
            let start = ContinuousClock.now
            appB.updateDraft(blockId: typingBlockId, text: "typing keystroke \(i)", isComposing: false)
            appB.flushDraft()
            let elapsed = ContinuousClock.now - start
            let ms = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
            samples.append(ms)
        }
        await syncTask.value

        samples.sort()
        let p95 = samples[min(samples.count - 1, Int(Double(samples.count) * 0.95))]
        XCTAssertLessThan(p95, 16.0, "keystroke save p95 during sync cycle was \(p95) ms")
    }
}

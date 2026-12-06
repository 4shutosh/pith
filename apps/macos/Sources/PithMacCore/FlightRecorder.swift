import Foundation

public final class FlightRecorder: @unchecked Sendable {
    public static let shared = FlightRecorder()

    private struct Entry {
        let time: Date
        let kind: String
        var detail: String
        var repeats: Int
    }

    private let lock = NSLock()
    private let capacity: Int
    private var entries: [Entry] = []
    private var lastBeat = Date()
    private var reportedStall = false
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "app.pith.flight-recorder", qos: .utility)

    public init(capacity: Int = 300) {
        self.capacity = capacity
    }

    public func note(_ kind: String, _ detail: String = "", at time: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        if let last = entries.indices.last, entries[last].kind == kind {
            entries[last].detail = detail
            entries[last].repeats += 1
            return
        }
        entries.append(Entry(time: time, kind: kind, detail: detail, repeats: 1))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    public func report(timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        lock.lock()
        defer { lock.unlock() }
        return entries.map { entry in
            let times = entry.repeats > 1 ? " x\(entry.repeats)" : ""
            let detail = entry.detail.isEmpty ? "" : " \(entry.detail)"
            return "\(formatter.string(from: entry.time)) \(entry.kind)\(times)\(detail)"
        }.joined(separator: "\n")
    }

    public func watchMainThread(writingTo directory: URL, stallSeconds: TimeInterval = 3) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            self?.checkBeat(directory: directory, stallSeconds: stallSeconds)
        }
        self.timer = timer
        timer.resume()
    }

    private func checkBeat(directory: URL, stallSeconds: TimeInterval) {
        lock.lock()
        let stalled = Date().timeIntervalSince(lastBeat) > stallSeconds
        let shouldReport = stalled && !reportedStall
        if shouldReport {
            reportedStall = true
        }
        lock.unlock()
        if shouldReport {
            write(to: directory)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.lastBeat = Date()
            self.reportedStall = false
            self.lock.unlock()
        }
    }

    private func write(to directory: URL) {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("stall-\(stamp.string(from: Date())).log")
        try? report().write(to: file, atomically: true, encoding: .utf8)
    }
}

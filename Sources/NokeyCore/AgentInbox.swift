import Darwin
import Foundation

/// A project draft an agent submitted over MCP. It lives only in the app's memory until the
/// user saves part of it, rejects it, locks, quits or lets it expire. Never written to disk.
public struct AgentDraft: Equatable {
    public let id: String
    public let projects: [Project]
    /// Monotonic seconds (system uptime), so a changed wall clock never extends a draft.
    public let expires: TimeInterval
}

/// The app's single draft slot and the user's optional test window.
/// An unreviewed draft is never pushed out: a second one is refused until the slot is empty.
public struct DraftSlot {
    public static let lifetime: TimeInterval = 600
    public static let testWindow: TimeInterval = 120

    public enum Outcome: Equatable {
        /// Waiting for the user's review.
        case pending
        /// Received during the test window: only the count is kept, the content is dropped.
        case test(Int)
        /// The slot holds an unreviewed draft.
        case busy
    }

    public private(set) var draft: AgentDraft?
    public private(set) var testUntil: TimeInterval?
    /// Item count of the last test draft, shown once and then cleared.
    public private(set) var testCount: Int?

    public init() {}

    public mutating func offer(_ projects: [Project], at now: TimeInterval) -> Outcome {
        expire(at: now)
        if let until = testUntil, now < until {
            testUntil = nil
            testCount = projects.count
            return .test(projects.count)
        }
        guard draft == nil else { return .busy }
        draft = AgentDraft(id: UUID().uuidString, projects: projects, expires: now + Self.lifetime)
        return .pending
    }

    /// Drops what has expired. Returns whether anything changed.
    @discardableResult
    public mutating func expire(at now: TimeInterval) -> Bool {
        var changed = false
        if let d = draft, now >= d.expires {
            draft = nil
            changed = true
        }
        if let until = testUntil, now >= until {
            testUntil = nil
            changed = true
        }
        return changed
    }

    /// The draft with this id, only while it is still valid.
    public func valid(_ id: String, at now: TimeInterval) -> AgentDraft? {
        guard let d = draft, d.id == id, now < d.expires else { return nil }
        return d
    }

    public mutating func drop(_ id: String? = nil) {
        if id == nil || draft?.id == id { draft = nil }
    }

    public mutating func arm(at now: TimeInterval) {
        testUntil = now + Self.testWindow
        testCount = nil
    }

    public mutating func disarm() {
        testUntil = nil
        testCount = nil
    }

    /// Lock or quit: the old draft, the test window and its result go.
    public mutating func clear() {
        draft = nil
        disarm()
    }
}

/// The local channel between `nokey --mcp` and the running app: one UNIX socket in a private
/// per-user directory. Only drafts go in; nothing from the vault ever comes back, just one byte.
public enum AgentChannel {
    public static let maxFrame = 64 * 1024
    static let accepted: UInt8 = 1
    static let refused: UInt8 = 0

    /// The per-user temporary directory from confstr (not TMPDIR, which a client config could set).
    /// It is short and private, also with a long home folder or a vault still in the KeyCarta folder.
    public static var defaultDirectory: URL? {
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, size) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
            .appendingPathComponent("nokey-agent", isDirectory: true)
    }

    static func socketPath(_ directory: URL) -> String { directory.appendingPathComponent("agent.sock").path }

    /// The directory must be a real directory owned by this user with no group or other access.
    static func privateDirectory(_ directory: URL, create: Bool) -> Bool {
        let path = directory.path
        if create { _ = mkdir(path, 0o700) }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
            info.st_mode & 0o077 == 0
        else { return false }
        return true
    }

    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return addr
    }

    static func connect(_ fd: Int32, _ addr: sockaddr_un) -> Int32 {
        var a = addr
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    static func timeouts(_ fd: Int32, seconds: Int) {
        var t = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    static func peer(_ fd: Int32) -> (uid: uid_t, pid: pid_t)? {
        var uid = uid_t(), gid = gid_t()
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return (uid, pid)
    }

    static func executable(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Both ends run the same nokey program: the app and the MCP server it was configured with.
    public static func sameProgram(_ pid: pid_t) -> Bool {
        guard let mine = executable(getpid()), let theirs = executable(pid) else { return false }
        return mine == theirs
    }

    static func write(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    static func read(_ fd: Int32, _ count: Int) -> Data? {
        var data = Data(count: count)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            var got = 0
            while got < count {
                let n = Darwin.read(fd, raw.baseAddress! + got, count - got)
                if n <= 0 { return false }
                got += n
            }
            return true
        }
        return ok ? data : nil
    }

    static func frame(_ projects: [Project]) -> Data? {
        let body: [String: Any] = ["v": 1, "projects": projects.map(\.plain)]
        guard let json = try? JSONSerialization.data(withJSONObject: body), json.count <= maxFrame else { return nil }
        var size = UInt32(json.count).bigEndian
        return Data(bytes: &size, count: 4) + json
    }

    /// Reads one draft. Anything malformed, too large or off-contract is nil; nothing is echoed.
    static func unframe(_ fd: Int32) -> [Project]? {
        guard let head = read(fd, 4) else { return nil }
        let size = Int(head.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)) })
        guard size > 0, size <= maxFrame, let body = read(fd, size),
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            json.count == 2, json["v"] as? Int == 1,
            let projects = try? Project.list(from: json["projects"]), !projects.isEmpty
        else { return nil }
        return projects
    }

    /// MCP side: hands a checked draft to the running app. True only when the app took it.
    /// Fails closed (false) for a missing, foreign, busy, slow or unexpected peer.
    public static func send(
        _ projects: [Project], directory: URL? = AgentChannel.defaultDirectory,
        verify: (pid_t) -> Bool = AgentChannel.sameProgram
    ) -> Bool {
        guard let directory, privateDirectory(directory, create: false), let frame = frame(projects) else {
            return false
        }
        let path = socketPath(directory)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid(),
            info.st_mode & 0o077 == 0, let addr = address(path)
        else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        // Non-blocking connect with a short limit, then blocking reads and writes with timeouts.
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        if connect(fd, addr) != 0 {
            guard errno == EINPROGRESS else { return false }
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&p, 1, 1000) == 1 else { return false }
            var error: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { return false }
        }
        _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
        timeouts(fd, seconds: 4)
        // The other end must be this user and this program before any project text leaves.
        guard let other = peer(fd), other.uid == getuid(), verify(other.pid) else { return false }
        guard write(fd, frame), let reply = read(fd, 1) else { return false }
        return reply.first == accepted
    }

    /// One hand-over between the reading thread and the main thread. Whichever side settles
    /// first wins: a draft is delivered only while the reader is still waiting for the answer.
    final class Handover: @unchecked Sendable {
        private let lock = NSLock()
        private var state = 0  // 0 waiting, 1 delivered, 2 refused or abandoned
        func deliver(_ body: () -> Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard state == 0 else { return }
            state = body() ? 1 : 2
        }
        /// Ends the wait. True only if the draft was taken before this.
        func settle() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if state == 0 { state = 2 }
            return state == 1
        }
    }

    /// App side: listens on the private socket. `deliver` runs on the main thread and says
    /// whether the draft was taken. Reads happen off the main thread with limits and timeouts.
    public final class Listener: @unchecked Sendable {
        private let source: DispatchSourceRead
        private let path: String
        private let lock = NSLock()
        private var stopped = false
        /// How long a reader waits for the main thread before answering unavailable.
        static let patience: TimeInterval = 1.5

        public init?(
            directory: URL? = AgentChannel.defaultDirectory,
            verify: @escaping (pid_t) -> Bool = AgentChannel.sameProgram,
            deliver: @escaping @MainActor ([Project]) -> Bool
        ) {
            guard let directory, privateDirectory(directory, create: true) else { return nil }
            let path = socketPath(directory)
            guard let addr = address(path) else { return nil }
            var info = stat()
            if lstat(path, &info) == 0 {
                // A leftover socket of ours is removed only when it plainly refuses connections;
                // another app that is listening, or anything unclear, is left alone.
                guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid() else { return nil }
                let probe = socket(AF_UNIX, SOCK_STREAM, 0)
                guard probe >= 0 else { return nil }
                let result = AgentChannel.connect(probe, addr)
                let refused = result != 0 && errno == ECONNREFUSED
                close(probe)
                guard refused else { return nil }
                unlink(path)
            }
            let sock = socket(AF_UNIX, SOCK_STREAM, 0)
            guard sock >= 0 else { return nil }
            var a = addr
            let bound = withUnsafePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(sock, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            // Never unlink a path this listener did not bind: it may belong to another starter.
            guard bound == 0 else {
                close(sock)
                return nil
            }
            guard chmod(path, 0o600) == 0, listen(sock, 4) == 0 else {
                close(sock)
                unlink(path)
                return nil
            }
            self.path = path
            let queue = DispatchQueue(label: "nokey.agent")
            source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
            source.setCancelHandler { close(sock) }
            source.setEventHandler { [weak self] in
                let client = accept(sock, nil, nil)
                guard client >= 0 else { return }
                defer { close(client) }
                AgentChannel.timeouts(client, seconds: 2)
                guard let self, !self.isStopped, let other = AgentChannel.peer(client), other.uid == getuid(),
                    verify(other.pid), let projects = AgentChannel.unframe(client)
                else { return }
                // Ask the app on the main thread, waiting a short time at most. After the wait ends
                // or the listener stops, a late main-thread turn delivers nothing.
                let handover = Handover()
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { [weak self] in
                    handover.deliver {
                        guard let self, !self.isStopped else { return false }
                        return MainActor.assumeIsolated { deliver(projects) }
                    }
                    done.signal()
                }
                _ = done.wait(timeout: .now() + Self.patience)
                let ok = handover.settle()
                _ = AgentChannel.write(client, Data([ok ? AgentChannel.accepted : AgentChannel.refused]))
            }
            source.resume()
        }

        private var isStopped: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopped
        }

        /// Stops listening and removes the socket. Safe to call more than once.
        public func stop() {
            lock.lock()
            let first = !stopped
            stopped = true
            lock.unlock()
            guard first else { return }
            source.cancel()
            unlink(path)
        }

        deinit { stop() }
    }
}

extension Project {
    /// The six user fields, for the channel and for the page. Never the time stamp.
    public var plain: [String: Any] {
        var out: [String: Any] = ["name": name, "env": env]
        if let path { out["path"] = path }
        if let service { out["service"] = service }
        if let port { out["port"] = port }
        if let note { out["note"] = note }
        return out
    }
}

import Foundation

/// When the desktop app covers its window and when it locks. A pure state machine: the app
/// feeds it events and performs the actions, so every rule is testable without a window.
///
/// - Hard events (hide, minimize, screen lock, sleep, session switch, quit, `⌘L`) lock at once.
/// - Switching to another app covers the window at once and locks after `away` seconds
///   (0 means at once). Coming back within that time only removes the cover.
/// - No real input for `idle` seconds locks. Only input in this app counts; nothing resets
///   the clock while the app is away.
/// - While the system Touch ID sheet that nokey asked for is in front, losing focus is not
///   leaving. The idle clock keeps running, and hard events still win.
///
/// Times are seconds on a monotonic clock (the app uses system uptime), never wall time.
public struct LockPolicy: Equatable {
    public enum Reason: String, Equatable, Sendable {
        case idle, away, hidden, minimized, screen, sleep, session, manual, quit, storage
    }
    public enum Action: Equatable, Sendable { case cover, uncover, lock(Reason) }

    public static let idleChoices: [TimeInterval] = [60, 300, 900]
    public static let awayChoices: [TimeInterval] = [0, 60]

    public var idle: TimeInterval
    public var away: TimeInterval
    public private(set) var unlocked = false
    public private(set) var covered = false
    private var lastInput: TimeInterval
    private var awaySince: TimeInterval?
    private var sheets = 0
    /// A system Touch ID sheet nokey asked for is open.
    public var authenticating: Bool { sheets > 0 }

    public init(idle: TimeInterval = 300, away: TimeInterval = 60, now: TimeInterval = 0) {
        self.idle = Self.idleChoices.contains(idle) ? idle : 300
        self.away = Self.awayChoices.contains(away) ? away : 60
        lastInput = now
    }

    /// The vault was unlocked while the app is in front.
    public mutating func unlock(at now: TimeInterval) -> [Action] {
        unlocked = true
        lastInput = now
        awaySince = nil
        return uncover()
    }

    /// Real user input in this app (mouse, keyboard, scrolling). A deadline that already
    /// passed locks first: late input never extends it.
    public mutating func input(at now: TimeInterval) -> [Action] {
        if let reason = due(at: now) { return [lock(reason)] }
        guard unlocked, awaySince == nil else { return [] }
        lastInput = now
        return []
    }

    public mutating func resignActive(at now: TimeInterval) -> [Action] {
        guard unlocked, sheets == 0, awaySince == nil else { return [] }
        // Covered either way, so that coming back always uncovers once the lock screen is drawn.
        covered = true
        if away == 0 { return [.cover, lock(.away)] }
        awaySince = now
        return [.cover]
    }

    /// Coming back: an expired deadline locks before anything is shown again.
    public mutating func becomeActive(at now: TimeInterval) -> [Action] {
        if let reason = due(at: now) { return [lock(reason)] + uncover() }
        awaySince = nil
        return uncover()
    }

    public mutating func hardLock(_ reason: Reason) -> [Action] {
        guard unlocked else { return [] }
        // Everything but an explicit lock covers first, before WebKit has redrawn the page.
        let first: [Action] = reason == .manual || reason == .storage ? [] : [.cover]
        if !first.isEmpty { covered = true }
        return first + [lock(reason)]
    }

    public mutating func tick(at now: TimeInterval) -> [Action] {
        guard let reason = due(at: now) else { return [] }
        return [lock(reason)]
    }

    /// A lock that came from elsewhere (a storage error, an explicit lock request).
    public mutating func locked() {
        unlocked = false
        awaySince = nil
    }

    public mutating func beginAuthentication() { sheets += 1 }

    /// When the sheet closes while another app is in front, leaving starts now.
    public mutating func endAuthentication(at now: TimeInterval, active: Bool) -> [Action] {
        sheets = max(0, sheets - 1)
        guard sheets == 0 else { return [] }
        if let reason = due(at: now) {
            guard !active else { return [lock(reason)] }
            covered = true
            return [.cover, lock(reason)]
        }
        return active ? [] : resignActive(at: now)
    }

    /// The earliest moment something must lock, if any.
    public func deadline() -> TimeInterval? {
        guard unlocked else { return nil }
        let idleEnd = lastInput + idle
        let awayEnd = awaySince.map { $0 + away }
        return [idleEnd, awayEnd].compactMap { $0 }.min()
    }

    private func due(at now: TimeInterval) -> Reason? {
        guard unlocked else { return nil }
        if let since = awaySince, now >= since + away { return .away }
        if now >= lastInput + idle { return .idle }
        return nil
    }

    private mutating func lock(_ reason: Reason) -> Action {
        unlocked = false
        awaySince = nil
        return .lock(reason)
    }

    private mutating func uncover() -> [Action] {
        guard covered else { return [] }
        covered = false
        return [.uncover]
    }
}

import Foundation
import WindowKit

/// Watches for prompts: the window list says whether one is up, and the log which kind
/// it is and who asks.
///
/// Call `look()` as often as wanted. It is cheap, and returns at once what is known. When
/// `wantsLog` is true then, call `readLog()`, which takes about a second, and `look()`
/// again. Or read the log on another thread with `nextRead()` and `finish(_:with:)`. An answer that the log does not give leaves the prompt less specific, and
/// never hides it.
public struct PromptDetector {
    public enum Failure: Error, Equatable {
        /// The window server gave no list, so nothing can be said. An empty list is an
        /// answer, and this is not.
        case noWindowList
    }

    /// When to read the log for a new window, in seconds after it was first seen. A line
    /// can come later than the window. Then the search ends, because the window may be
    /// an ordinary alert, which can stay for days.
    static let newWindowReads: [(delay: TimeInterval, seconds: Int)] = [(0, 30), (1, 30), (4, 60), (15, 600)]
    /// The same for a window that was there before the first look. Its lines can be older,
    /// but reading an hour takes 20 seconds of CPU time on a busy Mac.
    static let oldWindowReads: [(delay: TimeInterval, seconds: Int)] = [(0, 60), (1, 600)]
    /// How long before its window a request can be logged.
    static let slowestWindow: TimeInterval = 30
    /// How long after a lock, an unlock, or the display going off or on the window list
    /// may still change because of that. In a VM with macOS 26 it takes less than a second.
    static let settling: TimeInterval = 10

    fileprivate struct Window: Hashable {
        var id: UInt32
        var pid: Int32
    }

    /// The time of day can be set, also back, while a prompt is up: macOS corrects it soon
    /// after a start. So go by `uptime` where that is known.
    private struct Moment {
        var date: Date
        var uptime: TimeInterval

        /// How long after this macOS was about to show the request. Negative if before.
        func seconds(until request: PromptRequest) -> TimeInterval {
            request.shownUptime.map { $0 - uptime } ?? request.shown.timeIntervalSince(date)
        }

        /// When the request was logged, for a look at its processes at this moment.
        func time(of request: PromptRequest) -> LoggedTime {
            // Both clocks go on alike unless the time of day is set. Small corrections do not count.
            let wasSet = request.shownUptime.map { abs(date.timeIntervalSince(request.shown) - (uptime - $0)) > 1 }
            return LoggedTime(date: request.shown, uptime: request.shownUptime, clockWasSet: wasSet ?? false)
        }
    }

    private struct State {
        var owner: PromptOwner
        var prompt: Prompt
        /// The last look without this window, if there was one.
        var absent: Moment?
        var firstSeen: Moment
        var reads = 0
        /// The request that the window belongs to, once that is certain.
        var key: String?
        var isComplete = false

        var schedule: [(delay: TimeInterval, seconds: Int)] {
            absent == nil ? PromptDetector.oldWindowReads : PromptDetector.newWindowReads
        }
    }

    /// What changes the window list without a prompt being answered.
    private struct Cover: Equatable {
        var isLocked, isDisplayAsleep: Bool
    }

    private let screen: () -> ScreenView?
    private let log: any LogSource
    private let processes: any ProcessSource
    private let severalUsers: (Date) -> Bool
    private let now: () -> Date
    private let uptime: () -> TimeInterval

    private var states: [Window: State] = [:]
    private var lastLook: Moment?
    private var cover: Cover?
    private var coverSince: TimeInterval = 0
    private var session = ScreenSession.inFront
    /// Requests whose window is gone. The log does not always say that one has ended.
    private(set) var finished: [String] = []
    static let mostFinished = 100
    /// Why the last read of the log failed, for diagnostics.
    public private(set) var logError: (any Error)?

    /// The arguments other than `log` are for tests.
    public init(screen: @escaping () -> ScreenView? = ScreenView.current,
                log: any LogSource = SystemLog(), processes: any ProcessSource = SystemProcesses(),
                severalUsers: @escaping (Date) -> Bool = LoginSessions.wereSeveral,
                now: @escaping () -> Date = { Date() },
                uptime: @escaping () -> TimeInterval = { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }) {
        self.screen = screen
        self.log = log
        self.processes = processes
        self.severalUsers = severalUsers
        self.now = now
        self.uptime = uptime
    }

    /// Whether the screen was locked at the last look.
    public var isLocked: Bool { cover?.isLocked ?? false }

    /// Why there can be more prompts than the last look showed, or nil if it showed them all.
    /// While the screen is locked, macOS 26 shows them all too, but that is not known of
    /// other versions.
    public var gap: PromptEvent.Reason? {
        switch session {
        case .loginWindow: .loginWindow
        case .behind: .sessionNotInFront
        case .inFront: isLocked || states.values.contains(where: \.prompt.isHidden) ? .screenLocked : nil
        }
    }

    /// Whether the last look showed every prompt there is.
    public var isComplete: Bool { gap == nil }

    /// The prompts on the screen now, in the order in which they came up, with what is
    /// known about them so far. Those that a lock may have hidden are among them.
    public mutating func look() throws(Failure) -> [Prompt] {
        guard let view = screen() else { throw .noWindowList }
        let moment = Moment(date: now(), uptime: uptime()), uptime = moment.uptime
        let cover = Cover(isLocked: view.isLocked, isDisplayAsleep: view.isDisplayAsleep)
        if cover != self.cover {
            self.cover = cover
            coverSince = uptime
        }
        session = view.session
        var found: [Window: State] = [:]
        // The login window itself looks like a password prompt.
        for info in view.session == .loginWindow ? [] : view.windows {
            guard let owner = PromptOwner(of: info) else { continue }
            let window = Window(id: info.windowID, pid: info.pid)
            if let state = states[window] {
                found[window] = state
                found[window]!.prompt.isHidden = false
                continue
            }
            let process = processes.process(info.pid)
            // Any app can have such a bundle ID. Its file cannot be in such a place.
            if let path = process?.path, !isSystemPath(path) { continue }
            found[window] = State(
                owner: owner,
                prompt: Prompt(windowID: info.windowID, ownerPID: info.pid, ownerStart: process?.start,
                               kind: owner.kind, confidence: owner.confidence),
                absent: lastLook, firstSeen: moment)
        }
        for (window, state) in states where found[window] == nil && mayBeHidden(state, in: view, at: uptime) {
            found[window] = state
            found[window]!.prompt.isHidden = true
        }
        finished += states.filter { found[$0.key] == nil }.compactMap(\.value.key)
        finished = finished.suffix(Self.mostFinished)
        states = found
        lastLook = moment
        return prompts
    }

    /// Whether a prompt whose window is not in the list may still be open.
    private func mayBeHidden(_ state: State, in view: ScreenView, at uptime: TimeInterval) -> Bool {
        // A window does not outlast the program that draws it.
        guard let owner = processes.process(state.prompt.ownerPID),
              state.prompt.ownerStart.map({ $0 == owner.start }) ?? true else { return false }
        let isSettled = uptime >= coverSince + Self.settling
        // Once hidden, only seeing it again or a list without a lock can tell.
        if state.prompt.isHidden { return view.isLocked || !isSettled }
        // It was in the list at the last look. If that was behind the same lock, the list
        // does show it there, and now it is gone.
        return view.isLocked && (!isSettled || view.showsOnlyTheLock)
    }

    private var prompts: [Prompt] {
        states.values.map(\.prompt).sorted { $0.windowID < $1.windowID }
    }

    /// Whether the log may now tell more about one of the prompts of the last look.
    public var wantsLog: Bool {
        !due.isEmpty
    }

    private var due: [Window] {
        let uptime = uptime()
        return states.filter { _, state in
            !state.isComplete && state.reads < state.schedule.count
                && uptime >= state.firstSeen.uptime + state.schedule[state.reads].delay
        }.map(\.key)
    }

    /// A read of the log that is due, for a caller that must not wait for it.
    public struct LogRead: Sendable {
        /// How far back to read.
        public var seconds: Int
        /// Those that were up before the read, so that their lines can be in it.
        fileprivate var windows: Set<Window>
    }

    /// Reads the log once, if that is due, and adds what it says to the prompts. The
    /// next `look()` returns them.
    public mutating func readLog() {
        guard let read = nextRead() else { return }
        finish(read, with: Result { LogFindings(try log.entries(last: read.seconds)) })
    }

    /// The read that is due now, or nil. It counts as done. Read the log and make the
    /// `LogFindings` elsewhere, go on looking meanwhile, and hand them to `finish`. One at a time.
    public mutating func nextRead() -> LogRead? {
        let due = due
        guard !due.isEmpty else { return nil }
        let uptime = uptime()
        let seconds = due.map { window in
            let state = states[window]!
            // Counted from when the window was not there yet.
            let age = state.absent.map { state.firstSeen.date.timeIntervalSince($0.date) } ?? 0
            return state.schedule[state.reads].seconds + Int((uptime - state.firstSeen.uptime + max(0, min(age, 3600))).rounded(.up))
        }.max()!
        for window in due { states[window]!.reads += 1 }
        return LogRead(seconds: seconds, windows: Set(states.keys))
    }

    /// Adds what the log said to the prompts that were up when the read began.
    public mutating func finish(_ read: LogRead, with result: Result<LogFindings, any Error>) {
        let findings: LogFindings
        switch result {
        case .success(let value): (findings, logError) = (value, nil)
        case .failure(let error):
            logError = error
            return
        }
        let requests = findings.requests.filter { request in
            // The process that waits for the answer may have ended without a word.
            (request.keeper?.isRunning(in: processes) ?? true) && !finished.contains(request.key)
        }
        match(requests, with: read.windows)
    }

    /// Looks and reads until there is nothing more to learn, for a single check. That is
    /// at once without a prompt, about a second for most, and about five for one
    /// that stays unknown. No read starts after `limit` seconds.
    public mutating func check(limit: TimeInterval = .infinity) throws(Failure) -> [Prompt] {
        let end = uptime() + limit
        var prompts = try look()
        while uptime() < end, states.values.contains(where: { !$0.isComplete && $0.reads < $0.schedule.count }) {
            if wantsLog { readLog() } else { usleep(100_000) }
            prompts = try look()
        }
        return prompts
    }

    // MARK: - Which window belongs to which request

    /// The log has the requests of every session, but the window list only the windows of one.
    private enum Session { case same, other, unknown }

    private func session(of request: PromptRequest, for window: Window) -> Session {
        // The programs of macOS that show prompts run as the user of their session. So does
        // the tccd that keeps most privacy requests.
        func user(_ pid: Int32?) -> uid_t? {
            pid.flatMap { processes.process($0)?.user }.flatMap { LoginSessions.isPerson($0) ? $0 : nil }
        }
        var signs = Set([request.user.flatMap { LoginSessions.isPerson($0) ? $0 : nil }, user(request.keeper?.pid)])
        signs.remove(nil)
        // The launch is a line of its own, so it must be of the same user.
        if let launcher = request.launcher { signs.insert(user(launcher.pid)) }
        guard let owner = user(window.pid), signs.count == 1, let sign = signs.first, let sign else {
            // With one user there is no other session that it can be of.
            return severalUsers(request.shown) ? .unknown : .same
        }
        return sign == owner ? .same : .other
    }

    private mutating func match(_ requests: [PromptRequest], with windows: Set<Window>) {
        // More details for those that have been matched before.
        for (window, state) in states where state.key != nil && !state.isComplete {
            if let request = requests.first(where: { $0.key == state.key }) { assign(request, to: window) }
        }
        let taken = Set(states.values.compactMap(\.key))
        for owner in PromptOwner.allCases {
            let open = requests.filter { $0.owner == owner && !taken.contains($0.key) }
            let free = states.filter { $0.value.owner == owner && $0.value.key == nil && windows.contains($0.key) }
                .sorted { $0.key.id < $1.key.id }
            // A window that was up before the request, or came long after it, is not its window.
            func fits(_ window: Window, _ state: State, _ request: PromptRequest) -> Bool {
                session(of: request, for: window) != .other
                    && state.firstSeen.seconds(until: request) <= 0
                    && (state.absent.map { $0.seconds(until: request) >= -Self.slowestWindow } ?? true)
            }
            let candidates = open.filter { request in free.contains { fits($0.key, $0.value, request) } }
            let fitting = free.filter { window in candidates.contains { fits(window.key, window.value, $0) } }
            // One that may be of another session makes it unknown how many there are for these
            // windows. Then no name is better than one that can be wrong.
            if candidates.contains(where: { request in
                fitting.contains { session(of: request, for: $0.key) == .unknown }
            }) { continue }
            if candidates.count == fitting.count {
                // Both are in the order in which they came up.
                for (window, request) in zip(fitting, candidates) where fits(window.key, window.value, request) {
                    assign(request, to: window.key)
                }
            } else if candidates.count > fitting.count {
                // Each window has one of the requests, so what they agree on is true of it.
                for window in fitting {
                    let candidates = candidates.filter { fits(window.key, window.value, $0) }
                    guard let first = candidates.first else { continue }
                    states[window.key]!.prompt.adopt(commonIn: candidates, at: time(of: first), in: processes)
                }
            }
        }
    }

    private func time(of request: PromptRequest) -> LoggedTime {
        Moment(date: now(), uptime: uptime()).time(of: request)
    }

    private mutating func assign(_ request: PromptRequest, to window: Window) {
        states[window]!.prompt.adopt(commonIn: [request], at: time(of: request), in: processes)
        states[window]!.key = request.key
        states[window]!.isComplete = request.isComplete
    }
}

extension Prompt {
    /// Takes over what is the same in all of the requests.
    fileprivate mutating func adopt(commonIn requests: [PromptRequest], at time: LoggedTime, in processes: some ProcessSource) {
        guard let first = requests.first else { return }
        func common<Value: Equatable>(_ value: (PromptRequest) -> Value?) -> Value? {
            requests.allSatisfy { value($0) == value(first) } ? value(first) : nil
        }
        confidence = .certain
        if let kind = common(\.kind) { self.kind = kind }
        permission = common(\.permission) ?? permission
        func resolve(_ process: (PromptRequest) -> LoggedProcess?, withParents: Bool = false) -> PromptProcess? {
            common(process)?.resolved(at: time, in: processes, withParents: withParents)
        }
        // A command can end at any moment, so it comes first.
        accessing = resolve(\.accessing, withParents: true) ?? accessing
        requesting = resolve(\.requesting) ?? requesting
        responsible = resolve(\.responsible) ?? responsible
    }
}

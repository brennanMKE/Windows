import Darwin
import Foundation

/// Who is logged in to this Mac at its screen.
public enum LoginSessions {
    /// getutxent goes through one list for the whole process.
    private static let lock = NSLock()

    /// Whether a request made at `date` can be of one of several users: two or more are logged
    /// in at the screen now, or someone has logged out there since. Someone who uses the Mac
    /// over SSH only has no prompts, and does not count.
    public static func wereSeveral(at date: Date) -> Bool {
        lock.withLock {
            var users: Set<String> = []
            setutxent()
            defer { endutxent() }
            while let entry = getutxent() {
                let entry = entry.pointee
                switch Int32(entry.ut_type) {
                case USER_PROCESS where text(entry.ut_line) == "console":
                    users.insert(text(entry.ut_user))
                // A record that has ended keeps only its time and its ID. That one starts with a
                // slash for the screen, and with the terminal's number for a terminal. Its time
                // has whole seconds.
                case DEAD_PROCESS where text(entry.ut_id).hasPrefix("/") && Double(entry.ut_tv.tv_sec) + 1 >= date.timeIntervalSince1970:
                    return true
                default: break
                }
            }
            return users.count > 1
        }
    }

    /// Whether this is an account that a person logs in with, and not one of macOS's own.
    /// 4294967295 stands for a program outside of every login.
    static func isPerson(_ user: uid_t) -> Bool {
        user >= 500 && user < uid_t(bitPattern: -2)
    }

    private static func text<Characters>(_ characters: Characters) -> String {
        withUnsafeBytes(of: characters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

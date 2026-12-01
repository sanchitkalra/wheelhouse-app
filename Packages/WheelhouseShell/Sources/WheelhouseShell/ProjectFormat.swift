import Foundation
import WheelhouseCore

/// Pure presentation helpers for the project view.
enum ProjectFormat {
    private static func fmt(_ pattern: String, _ cal: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = pattern
        return f
    }
    static func date(_ ts: Int, _ pattern: String, calendar: Calendar) -> String {
        fmt(pattern, calendar).string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    /// "Today"/"Sun, Nov 22", "Yesterday"/"Sat, Nov 21", weekday/"Nov 19" within 6 days, older: ("Nov 12, 2025", "").
    static func dayLabel(dayStart: Int, now: Int, calendar: Calendar) -> (title: String, date: String) {
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now)))
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(dayStart)))
        let ago = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        switch ago {
        case ...0: return ("Today", date(dayStart, "EEE, MMM d", calendar: calendar))
        case 1: return ("Yesterday", date(dayStart, "EEE, MMM d", calendar: calendar))
        case 2...6: return (date(dayStart, "EEEE", calendar: calendar), date(dayStart, "MMM d", calendar: calendar))
        default: return (date(dayStart, "MMM d, yyyy", calendar: calendar), "")
        }
    }

    /// "<1m", "38m", "1h 05m".
    static func duration(start: Int, end: Int?, now: Int) -> String {
        let s = max(0, (end ?? now) - start)
        if s < 60 { return "<1m" }
        let m = s / 60
        return m < 60 ? "\(m)m" : "\(m / 60)h " + String(format: "%02d", m % 60) + "m"
    }

    static func time(_ ts: Int, calendar: Calendar) -> String { date(ts, "HH:mm", calendar: calendar) }

    /// Live state while the session is open, else error if it errored, else done (a closed session is never a ring).
    static func glyph(for s: Session, run: SessionState?) -> SessionState {
        if s.endedAt == nil { return run ?? s.state }
        return s.state == .error ? .error : .done
    }
    static func summary(for s: Session) -> String { s.summary ?? s.stateReason ?? "No summary yet" }

    /// "captured 2d ago" or "from <source>".
    static func todoSource(_ t: Todo, now: Int, age: (Int, Int) -> String) -> String {
        t.source.map { "from \($0)" } ?? "captured \(age(t.createdAt, now)) ago"
    }
    static func prSubline(_ pr: PullRequestInfo, calendar: Calendar) -> String {
        switch pr.state {
        case .open, .draft: "\(pr.state.rawValue) · \(pr.branch)"
        case .merged, .closed: "\(pr.state.rawValue) \(date(pr.updatedAt, "MMM d", calendar: calendar))"
        }
    }
    static func prUnavailable(_ r: PullRequestResult.Reason) -> String {
        switch r {
        case .ghNotInstalled: "GitHub CLI not found"
        case .notSignedIn: "Not signed in. Run gh auth login"
        case .noGitHubRemote: "No GitHub remote"
        case .failed: "Couldn't load pull requests"
        }
    }

    struct Banner: Equatable { var title: String, body: String, action: String }
    static func banner(_ health: WorktreeHealth, project p: Project, repo: Repo, defaultBranch: String?) -> Banner? {
        let wt = p.worktreePath ?? "", b = p.branch ?? ""
        switch health {
        case .ok: return nil
        case .repoMissing: return Banner(title: "Repository not found", body: "\(repo.path) isn't there anymore. It may have been moved or renamed.", action: "Locate repository…")
        case .notAGitRepo: return Banner(title: "Not a Git repository", body: "\(repo.path) exists but is no longer a Git repository.", action: "Locate repository…")
        case .worktreeMissing: return Banner(title: "Worktree folder is missing", body: "\(wt) was moved or deleted. Branch \(b) is still in \(repo.name).", action: "Recreate worktree")
        case .branchMissing: return Banner(title: "Branch and worktree are gone", body: "\(b) no longer exists in \(repo.name), and neither does \(wt).", action: "Recreate from \(defaultBranch ?? "default branch")")
        }
    }
    /// `~` abbreviation for the header's worktree path.
    static func tilde(_ path: String, home: String = NSHomeDirectory()) -> String {
        path == home ? "~" : (path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)
    }
}

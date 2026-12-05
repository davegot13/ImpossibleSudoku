#if !APPCLIP
import GameKit
import UIKit
import Combine

/// Game Center for the full app: sign-in, the nine leaderboards and the achievements.
///
/// The store never waits on any of this. It reports milestones through `onRecord`, and its bests are
/// watched for leaderboard scores. Progress is kept on the device first, so a player who is offline or
/// not signed in loses nothing: everything still owed is sent the next time Game Center is ready.
/// The App Clip does not compile this file.
final class GameCenter: ObservableObject {
    static let shared = GameCenter()

    /// Signed in and allowed to use Game Center. Home shows its Game Center button only then.
    @Published private(set) var ready = false

    private weak var store: GameStore?
    private var watch: AnyCancellable?
    private let defaults = UserDefaults.standard
    private var sending = false

    // MARK: - Start

    /// Called once from the app when the first window appears.
    func start(with store: GameStore) {
        guard self.store == nil else { return }
        self.store = store
        store.onRecord = { [weak self] e in self?.record(e) }
        // Bests feed the leaderboards and the counting achievements. A player who already has bests gets
        // them sent the first time they sign in, so the boards are not empty for people who played 1.x.
        watch = store.$bests
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bests in self?.bestsChanged(bests) }
        GKLocalPlayer.local.authenticateHandler = { [weak self] viewController, error in
            guard let self else { return }
            if let viewController {
                // Game Center asks once; the player can sign in or close it. Never shown over a puzzle in play.
                self.present(viewController)
                return
            }
            let player = GKLocalPlayer.local
            self.ready = player.isAuthenticated && !player.isUnderage && error == nil
            GKAccessPoint.shared.isActive = false   // the app has its own button on Home
            if self.ready { self.syncWithServer() }
        }
    }

    // MARK: - Home button

    /// Opens the Game Center dashboard on its first page: profile, leaderboards and achievements.
    func openDashboard() {
        guard ready else { return }
        GKAccessPoint.shared.trigger(state: .dashboard) {}
    }

    // MARK: - Leaderboards

    enum Board: String, CaseIterable {
        case run, fastest, chain
        func id(_ t: Tier) -> String { "ihs.lb.\(rawValue).\(t.rawValue)" }
        /// Fastest solve sorts lowest first; the other two highest first.
        var lowerIsBetter: Bool { self == .fastest }
        func value(_ b: Best) -> Int {
            switch self { case .run: b.run; case .fastest: b.fastest; case .chain: b.chain }
        }
    }

    private func bestsChanged(_ bests: [String: Best]) {
        for t in Tier.allCases {
            let b = bests[t.rawValue] ?? Best()
            // Counting achievements per tier. Progress only ever goes up, so clearing statistics in
            // Settings never takes an achievement back.
            for a in Achievement.counts(t) { raise(a.id, to: percent(b.solved, of: a.target)) }
            raise(Achievement.combo5, to: b.combo >= Rules.maxCombo ? 100 : 0)
            for (id, n) in Achievement.chains { raise(id, to: b.chain >= n ? 100 : 0) }
            for (id, n) in Achievement.scores { raise(id, to: b.run >= n ? 100 : 0) }
        }
        flush()
    }

    // MARK: - Milestones from the store

    private func record(_ e: RecordEvent) {
        switch e {
        case let .solved(tier, clean, underPar, heartsLeft, runSolved, runScore):
            if clean { raise(Achievement.clean(tier), to: 100) }
            if underPar { raise(Achievement.par(tier), to: 100) }
            if heartsLeft == 1 { raise(Achievement.comeback, to: 100) }
            if runSolved >= 5 { raise(Achievement.run5(tier), to: 100) }
            raise(Achievement.run10, to: percent(runSolved, of: 10))
            for (id, n) in Achievement.scores where runScore >= n { raise(id, to: 100) }
        case let .moves(_, chain, combo):
            if combo >= Rules.maxCombo { raise(Achievement.combo5, to: 100) }
            for (id, n) in Achievement.chains where chain >= n { raise(id, to: 100) }
        case let .runEnded(_, score, _):
            for (id, n) in Achievement.scores where score >= n { raise(id, to: 100) }
        }
        flush()
    }

    private func percent(_ n: Int, of target: Int) -> Double {
        target <= 0 ? 0 : min(100, Double(n) * 100 / Double(target))
    }

    // MARK: - Local record of what is owed

    /// Achievement progress earned on this device, 0 to 100. Kept for every player, signed in or not.
    private var earned: [String: Double] {
        get { defaults.dictionary(forKey: "gc.earned") as? [String: Double] ?? [:] }
        set { defaults.set(newValue, forKey: "gc.earned") }
    }

    private func raise(_ id: String, to value: Double) {
        guard value > 0 else { return }
        var e = earned
        if value > (e[id] ?? 0) { e[id] = value; earned = e }
    }

    /// What this Game Center player has already been sent, so nothing is sent twice. Kept per player,
    /// so someone who signs in with another account gets their own records sent.
    private var sentKey: String { "gc.sent." + GKLocalPlayer.local.teamPlayerID }
    private var sent: [String: Double] {
        get { defaults.dictionary(forKey: sentKey) as? [String: Double] ?? [:] }
        set { defaults.set(newValue, forKey: sentKey) }
    }

    // MARK: - Sending

    /// After sign-in, learn what the server already has, then send the rest.
    private func syncWithServer() {
        GKAchievement.loadAchievements { [weak self] list, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                var s = self.sent
                for a in list ?? [] where a.percentComplete > (s[a.identifier] ?? 0) { s[a.identifier] = a.percentComplete }
                self.sent = s
                self.flush()
            }
        }
    }

    /// Sends whatever is owed. Safe to call often; does nothing while signed out or while a send is out.
    private func flush() {
        guard ready, !sending, let store else { return }
        var s = sent
        // Leaderboards: the device's bests, sent when they beat what this player last sent.
        var scores: [(String, Int)] = []
        for t in Tier.allCases {
            let b = store.best(t)
            for board in Board.allCases {
                let v = board.value(b)
                guard v > 0 else { continue }
                let id = board.id(t), last = Int(s[id] ?? 0)
                if last == 0 || (board.lowerIsBetter ? v < last : v > last) { scores.append((id, v)) }
            }
        }
        // Achievements: anything further along here than on the server.
        let owed = earned.filter { $0.value > (s[$0.key] ?? 0) }
        guard !scores.isEmpty || !owed.isEmpty else { return }
        sending = true
        let group = DispatchGroup()
        var done: [String: Double] = [:]
        let lock = NSLock()
        for (id, v) in scores {
            group.enter()
            GKLeaderboard.submitScore(v, context: 0, player: GKLocalPlayer.local, leaderboardIDs: [id]) { error in
                if error == nil { lock.lock(); done[id] = Double(v); lock.unlock() }
                group.leave()
            }
        }
        if !owed.isEmpty {
            let list = owed.map { id, value -> GKAchievement in
                let a = GKAchievement(identifier: id)
                a.percentComplete = value
                a.showsCompletionBanner = true
                return a
            }
            group.enter()
            GKAchievement.report(list) { error in
                if error == nil { lock.lock(); for (id, v) in owed { done[id] = v }; lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            s = self.sent
            for (id, v) in done { s[id] = v }
            self.sent = s
            self.sending = false
        }
    }

    // MARK: - Presenting the sign-in sheet

    private var pendingSignIn: UIViewController?

    private func present(_ vc: UIViewController) {
        // Wait for Home: the sheet never covers a puzzle that is running.
        guard store?.screen == .home, let top = Self.topViewController() else {
            pendingSignIn = vc
            return
        }
        pendingSignIn = nil
        top.present(vc, animated: true)
    }

    /// Called by Home when it appears, in case the sign-in sheet had to wait.
    func homeAppeared() {
        if let vc = pendingSignIn { present(vc) }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

/// Achievement identifiers. Names, descriptions, points and images live in the GameKit bundle
/// (GameCenter.gamekit), generated from docs/game-center.json.
enum Achievement {
    struct Count { let id: String; let target: Int }

    static func counts(_ t: Tier) -> [Count] {
        [Count(id: "ihs.ach.first.\(t.rawValue)", target: 1),
         Count(id: "ihs.ach.solve10.\(t.rawValue)", target: 10),
         Count(id: "ihs.ach.solve100.\(t.rawValue)", target: 100),
         Count(id: "ihs.ach.solve500.\(t.rawValue)", target: 500),
         Count(id: "ihs.ach.solveall.\(t.rawValue)", target: 1500)]
    }
    static func clean(_ t: Tier) -> String { "ihs.ach.clean.\(t.rawValue)" }
    static func par(_ t: Tier) -> String { "ihs.ach.par.\(t.rawValue)" }
    static func run5(_ t: Tier) -> String { "ihs.ach.run5.\(t.rawValue)" }

    static let combo5 = "ihs.ach.combo5"
    static let comeback = "ihs.ach.comeback"
    static let run10 = "ihs.ach.run10"
    static let chains: [(String, Int)] = [("ihs.ach.chain10", 10), ("ihs.ach.chain20", 20), ("ihs.ach.chain40", 40)]
    static let scores: [(String, Int)] = [("ihs.ach.score50k", 50_000), ("ihs.ach.score250k", 250_000), ("ihs.ach.score1m", 1_000_000)]
}
#endif

import Foundation

enum Tier: String, Codable, CaseIterable, Identifiable {
    case hard, expert, nightmare
    var id: String { rawValue }
    var name: String {
        switch self { case .hard: "Hard"; case .expert: "Expert"; case .nightmare: "Nightmare" }
    }
    var range: String {
        switch self { case .hard: "4.0 to 4.4"; case .expert: "4.5 to 4.9"; case .nightmare: "5.0 and up" }
    }
    /// Number of coral cells in the tier glyph.
    var level: Int {
        switch self { case .hard: 1; case .expert: 2; case .nightmare: 3 }
    }
    var blurb: String {
        switch self {
        case .hard: "W-Wings, XY-Wings and the odd unique rectangle or X-Wing."
        case .expert: "Skyscrapers, kites and longer chains. The odd swordfish."
        case .nightmare: "XY-Chains. Half of these go past what hints can explain."
        }
    }
}

struct PuzzleEntry {
    let puzzle: String
    let rating: Double
    let tech: String
}

struct UndoEntry: Codable {
    var notes: [Int]
    var cross: [Int]
}

struct GameState: Codable {
    var index: Int
    var puzzle: String
    var rating: Double
    var tech: String
    var vals: [Int]
    var notes: [Int]
    var cross: [Int]
    /// Per cell, the digits the player noted and then removed by hand. With the crossed-out notes they are
    /// the digits the player has ruled out, which is what lets a cell with one note left fill itself.
    var gone: [Int] = Array(repeating: 0, count: 81)
    var elapsed: Double = 0
    var mistakes = 0
    var hints = 0
    var combo = 1
    var lastAt: Double = -1
    var points = 0
    var penalties = 0
    var reveals = 0
    var undo: [UndoEntry] = []

    func isGiven(_ i: Int) -> Bool {
        let u = puzzle.utf8
        return u[u.index(u.startIndex, offsetBy: i)] != 48
    }
}

extension GameState {
    enum CodingKeys: String, CodingKey { case index, puzzle, rating, tech, vals, notes, cross, gone, elapsed, mistakes, hints, combo, lastAt, points, penalties, reveals, undo }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let blank = [Int](repeating: 0, count: 81)
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? -1
        puzzle = try c.decode(String.self, forKey: .puzzle)
        rating = try c.decode(Double.self, forKey: .rating)
        tech = try c.decodeIfPresent(String.self, forKey: .tech) ?? ""
        vals = try c.decodeIfPresent([Int].self, forKey: .vals) ?? Sudoku.parse(puzzle)
        notes = try c.decodeIfPresent([Int].self, forKey: .notes) ?? blank
        cross = try c.decodeIfPresent([Int].self, forKey: .cross) ?? blank
        let g = (try? c.decodeIfPresent([Int].self, forKey: .gone)) ?? blank
        gone = g.count == 81 ? g : blank
        elapsed = try c.decodeIfPresent(Double.self, forKey: .elapsed) ?? 0
        mistakes = try c.decodeIfPresent(Int.self, forKey: .mistakes) ?? 0
        hints = try c.decodeIfPresent(Int.self, forKey: .hints) ?? 0
        combo = try c.decodeIfPresent(Int.self, forKey: .combo) ?? 1
        lastAt = try c.decodeIfPresent(Double.self, forKey: .lastAt) ?? -1
        points = try c.decodeIfPresent(Int.self, forKey: .points) ?? 0
        penalties = try c.decodeIfPresent(Int.self, forKey: .penalties) ?? 0
        reveals = try c.decodeIfPresent(Int.self, forKey: .reveals) ?? 0
        undo = (try? c.decodeIfPresent([UndoEntry].self, forKey: .undo)) ?? []
    }
    /// Shape and consistency check for a decoded game.
    var isWellFormed: Bool {
        guard puzzle.utf8.count == 81, vals.count == 81, notes.count == 81, cross.count == 81,
              vals.allSatisfy({ (0...9).contains($0) }),
              let sol = Sudoku.solve(Sudoku.parse(puzzle)).solution else { return false }
        return (0..<81).allSatisfy { vals[$0] == 0 || vals[$0] == sol[$0] }
    }
}

struct RunState: Codable {
    var tier: Tier
    var score = 0
    var hearts = Rules.hearts
    var solved = 0
    var bestCombo = 1
    /// Most cells filled by one action in this run: the digit placed plus every cell that filled itself after it.
    var bestChain = 0
    var game: GameState
}

extension RunState {
    /// Nothing has happened in this run yet, so replacing it loses nothing.
    var untouched: Bool {
        solved == 0 && score == 0 && hearts == Rules.hearts
            && game.points == 0 && game.mistakes == 0 && game.hints == 0 && game.reveals == 0
    }
}

/// What the store reports for Game Center. The app turns these into achievements and leaderboard scores.
enum RecordEvent {
    /// A puzzle was solved. `heartsLeft` is before a heart came back for a clean solve.
    case solved(tier: Tier, clean: Bool, underPar: Bool, heartsLeft: Int, runSolved: Int, runScore: Int)
    /// The run's longest chain or best combo went up.
    case moves(tier: Tier, chain: Int, combo: Int)
    /// The run ended, by running out of hearts, by the player, or by starting another run.
    case runEnded(tier: Tier, score: Int, solved: Int)
}

struct Best: Codable {
    var run = 0
    var fastest = 0
    var solved = 0
    var combo = 0
    var chain = 0
}

struct SaveData: Codable {
    var run: RunState?
    var bests: [String: Best] = [:]
    var played: [String: [Int]] = [:]
    /// A hint the player paid for and has not used yet, with the puzzle it belongs to.
    var hint: HintInfo?
    var hintPuzzle: String?
}

extension SaveData {
    enum CodingKeys: String, CodingKey { case run, bests, played, hint, hintPuzzle }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        run = try? c.decodeIfPresent(RunState.self, forKey: .run)   // a bad run never costs the bests
        bests = (try? c.decodeIfPresent([String: Best].self, forKey: .bests)) ?? [:]
        played = (try? c.decodeIfPresent([String: [Int]].self, forKey: .played)) ?? [:]
        hint = try? c.decodeIfPresent(HintInfo.self, forKey: .hint)
        hintPuzzle = try? c.decodeIfPresent(String.self, forKey: .hintPuzzle)
    }
}

extension Best {
    enum CodingKeys: String, CodingKey { case run, fastest, solved, combo, chain }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        run = try c.decodeIfPresent(Int.self, forKey: .run) ?? 0
        fastest = try c.decodeIfPresent(Int.self, forKey: .fastest) ?? 0
        solved = try c.decodeIfPresent(Int.self, forKey: .solved) ?? 0
        combo = try c.decodeIfPresent(Int.self, forKey: .combo) ?? 0
        chain = try c.decodeIfPresent(Int.self, forKey: .chain) ?? 0
    }
}

enum Rules {
    static let comboWindow: Double = 20
    static let maxCombo = 5
    static let hearts = 3
    static let mistakeCost = 250
    static let hintCost = 300
    static let revealCost = 500
    /// Points per minute under par, and for a solve with no wrong digits and no hints. Both are times the multiplier.
    static let timeBonusPerMinute: Double = 400
    static let cleanBonus: Double = 3000

    // Auto fill
    static let autoFillKey = "autoFill"
    /// How long a cell that rests on the player's cross-outs shows its cue before it fills.
    static let autoFillWait: Double = 0.8
    /// The same wait with VoiceOver or Switch Control running.
    static let autoFillWaitAssistive: Double = 3.0
    /// When the k-th self-filled cell of a cascade appears (k from 1), in seconds after the action.
    /// Early cells are easy to follow, a long cascade still lands inside a second and a half.
    static func cascadeDelay(_ k: Int) -> Double { k <= 0 ? 0 : 1.5 * (1 - pow(0.9, Double(k))) }
    /// The screen stays awake this long after the last touch, then the system's own timer takes over.
    static let awakeFor: Double = 300
    static let startNotesKey = "startNotes"

    // Economy switches. Each is one owner decision; the rest of the code reads prices and bonuses through them.
    /// Wrong digit, hint and reveal cost their base price times the multiplier, rounded to 10.
    static let costsScale = true
    /// The score stops at zero instead of going into debt.
    static let scoreFloor = true
    /// A puzzle solved with a hint earns no time bonus (it already earns no clean bonus).
    static let hintForfeitsTimeBonus = true
    /// Each reveal in one puzzle costs double the one before.
    static let revealDoubles = true
    /// New puzzles open with every possible digit noted, when the player has not chosen otherwise.
    static let startNotesDefault = true

    static func cost(_ base: Int, rating: Double) -> Int {
        guard costsScale else { return base }
        // Worked in tenths of a rating point, so a price that lands on a 5 rounds up
        // whatever the rating's binary fraction does (250 at 4.1 is 280, not 270).
        let tenths = max(10, Int((rating * 10).rounded()) - 30)
        return (base * tenths + 50) / 100 * 10
    }
    static func revealPrice(rating: Double, reveals: Int) -> Int {
        let base = cost(revealCost, rating: rating)
        return revealDoubles ? base << min(max(0, reveals), 6) : base
    }

    static func multiplier(_ rating: Double) -> Double { max(1, rating - 3) }
    /// Par time in seconds: 15 minutes at 4.0, plus 15 minutes per rating point.
    static func par(_ rating: Double) -> Double { ((15 + (rating - 4) * 15) * 60).rounded() }
}

struct HintInfo: Codable {
    enum Kind: String, Codable { case place, stuck }
    var kind: Kind
    var cell: Int
    var digit: Int
    var title: String
    var body: String
    var keyCells: Set<Int>

    /// A hint for a single already names the cell and the digit, so there is nothing left to reveal.
    var canReveal: Bool { kind == .stuck || (title != "Hidden Single" && title != "Naked Single") }
}

struct SolvedSummary {
    var puzzleNumber: Int
    var previousRunScore: Int
    var rating: Double
    var tech: String
    var elapsed: Double
    var par: Double
    var points: Int
    var timeBonus: Int
    var cleanBonus: Int?
    var mistakes: Int
    var hints: Int
    var reveals: Int
    var penalties: Int
    var heartRestored: Bool
    var hearts: Int
    var runScore: Int
    var fastestPB: Bool
    /// The best finished run in this tier, to show how far this run has to go. 0 when there is none.
    var bestRun = 0
    /// Why there is no time bonus when the solve was under par (a hint was used and hints forfeit it).
    var timeBonusForfeit = false
}

struct RunOverSummary {
    var previousBest: Int
    var tier: Tier
    var rating: Double
    var tech: String
    var solved: Int
    var bestCombo: Int
    var score: Int
    var newBest: Bool
    /// False when the player ended the run themselves.
    var outOfHearts = true
    var bestChain = 0
    /// The digit that took the last heart, where it went and what belonged there.
    var lastWrong: (cell: Int, digit: Int, answer: Int)? = nil
    /// The last heart went to a cell that filled itself from the player's notes.
    var byAutoFill = false
}

enum Overlay {
    case solved(SolvedSummary)
    case runOver(RunOverSummary)
    case paused
}

enum GameEvent {
    case select, note
    case placed(cell: Int, digit: Int, points: Int, combo: Int, revealed: Bool)
    case unitComplete
    case digitComplete(Int)
    case mistake(cell: Int, heartsLeft: Int)
    case hint, solved, newBest, runOver, pause
    /// One cell that filled itself: the `index`-th of `count` in its cascade, drawn `delay` seconds after the action.
    case autoFilled(cell: Int, digit: Int, index: Int, count: Int, combo: Int, delay: Double)
    /// A whole cascade, for one announcement: `typed` is the points of the digit the player placed, if any.
    case cascade(cells: Int, points: Int, combo: Int, typed: Int?, first: (cell: Int, digit: Int))
    /// A cell filled itself from a wrong note.
    case wrongFill(cell: Int, digit: Int, heartsLeft: Int)
    /// Cells are showing the cue and will fill after the wait.
    case armed(cells: [Int], digit: Int)
    /// The player stopped a cell that was about to fill.
    case stopped
    /// The last digit of a puzzle went in.
    case boardComplete
    /// The combo ran out. `from` is the multiplier that was lost.
    case comboLost(from: Int)
}

/// A wrong digit shown briefly in its cell.
struct WrongEntry: Equatable {
    let cell: Int
    let digit: Int
    let token: Int
}

/// Rows, columns and boxes completed by the last action.
struct UnitFlash: Equatable {
    let cells: Set<Int>
    let origin: Int
    let token: Int
}

/// All nine of one or more digits placed.
struct DigitPulse: Equatable {
    let digits: Set<Int>
    let token: Int
}

struct ScorePop: Identifiable {
    enum Kind { case points, penalty, hint }
    let id = UUID()
    let cell: Int
    let text: String
    var combo: Int = 1
    var kind: Kind = .points
    /// Seconds before the chip shows, and how long it stays.
    var delay: Double = 0
    var life: Double = 0.95
    /// A second, quieter label, such as the number of cells in a cascade.
    var detail: String? = nil
}

/// The drawing schedule of the last action: which cells filled themselves, and when each one appears.
/// The board is already final; this only staggers what the eye sees.
struct FillWave: Equatable {
    var token = 0
    var delays: [Int: Double] = [:]
}

/// The wait before armed cells fill. The cue animates over `duration` each time `token` changes.
struct ArmWait: Equatable {
    var token = 0
    var duration: Double = 0
}

/// Shown once, the first time a cell fills itself from a wrong note.
struct AutoFillNotice: Equatable {
    let cell: Int
    let digit: Int
}

func formatTime(_ seconds: Double) -> String {
    let s = Int(seconds)
    let h = s / 3600, m = (s / 60) % 60, x = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
}

extension RunState {
    enum CodingKeys: String, CodingKey { case tier, score, hearts, solved, bestCombo, bestChain, game }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tier = try c.decode(Tier.self, forKey: .tier)
        score = try c.decodeIfPresent(Int.self, forKey: .score) ?? 0
        hearts = try c.decodeIfPresent(Int.self, forKey: .hearts) ?? Rules.hearts
        solved = try c.decodeIfPresent(Int.self, forKey: .solved) ?? 0
        bestCombo = try c.decodeIfPresent(Int.self, forKey: .bestCombo) ?? 1
        bestChain = try c.decodeIfPresent(Int.self, forKey: .bestChain) ?? 0
        game = try c.decode(GameState.self, forKey: .game)
    }
}

/// Reader-facing name for a bank technique tag.
func techDisplayName(_ tech: String) -> String {
    switch tech {
    case "Beyond": return "Beyond chains"
    case "": return "Hard logic"
    default: return tech
    }
}

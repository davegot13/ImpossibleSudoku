import Foundation
#if canImport(Combine)
import Combine
#endif

enum Screen { case home, game }

/// Game time, published separately so the 4-per-second clock only redraws the timer and combo ring.
final class GameClock: ObservableObject {
    @Published var elapsed: Double = 0
}

/// All game state and rules. Views read from it and call its actions.
final class GameStore: ObservableObject {
    // Persistent
    @Published var run: RunState?
    @Published var bests: [String: Best] = [:]
    private var played: [String: [Int]] = [:]

    // Session UI state
    @Published var screen: Screen = .home
    @Published var selection: Set<Int> = []
    @Published var primary = -1
    @Published var notesMode = false
    @Published var digitHighlight = 0
    @Published var paused = false
    @Published var hint: HintInfo?
    @Published var hintCardOpen = false
    @Published var overlay: Overlay?
    @Published var pops: [ScorePop] = []
    @Published private(set) var bankLoaded = false
    @Published var showSettings = false
    @Published var showHowTo = false
    /// App Clip only: presents the App Store overlay for the full app.
    @Published var showFullApp = false
    /// A tier picked before the first "How to play"; the run starts when it closes.
    @Published var pendingTierAfterHowTo: Tier?

    // Feedback state for animations
    @Published var wrongEntry: WrongEntry?
    @Published var unitFlash: UnitFlash?
    @Published var digitPulse: DigitPulse?
    @Published var solveToken = 0
    /// True from the last placement until the summary shows; input and the clock stop meanwhile.
    @Published var celebrating = false
    /// The run as it looked when the puzzle was solved or the run ended, shown behind the summary.
    @Published var frozen: RunState?

    // Auto fill
    /// Cells fill themselves when one note is left and every other possible digit has been ruled out.
    @Published var autoFill = true {
        didSet {
            guard booted, autoFill != oldValue else { return }
            defaults.set(autoFill, forKey: Rules.autoFillKey)
            // Turning it on never spends a heart on cross-outs made before: those cells wait for the player,
            // and so does anything the first cascade leaves one note away from filling.
            held = autoFill ? Set(armedCells(ignoringHold: true)) : []
            quiet = autoFill
            armWait.token += 1
            armedShown = []
        }
    }
    /// Cells that could fill from the player's notes but won't until the player touches their notes again.
    @Published private(set) var held: Set<Int> = []
    /// The wait before armed cells fill. The cue on the board animates from it.
    @Published private(set) var armWait = ArmWait()
    /// Which cells of the last action filled themselves, and when each one is drawn.
    @Published private(set) var fillWave = FillWave()
    /// Explains the first wrong fill. The game stands still while it shows.
    @Published var autoFillNotice: AutoFillNotice?
    /// A short line for the status row under the score.
    @Published private(set) var tip: String?
    /// Set by the layout: the hint card has its own slot beside the pad, so the board stays in normal use under it.
    var hintCardBeside = false
    /// True while a puzzle is in play and was touched in the last few minutes: the app keeps the screen on.
    @Published private(set) var keepAwake = false

    let clock = GameClock()
    var onEvent: ((GameEvent) -> Void)?
    /// Milestones for Game Center achievements and leaderboards. Set by the full app; the App Clip leaves it nil.
    var onRecord: ((RecordEvent) -> Void)?
    /// Set by the app from scenePhase; the clock only runs while the app is in front.
    var appActive = true { didSet { if appActive && !oldValue { lastTick = Date() } } }
    /// Set by the app: VoiceOver or Switch Control is running, so waits are longer.
    var assistive: () -> Bool = { false }
    /// Set by the app: Reduce Motion is on, so nothing is staggered.
    var motionReduced: () -> Bool = { false }
    private var timer: Timer?
    private var lastTick = Date()
    private var token = 0

    private(set) var bank: [Tier: [PuzzleEntry]] = [:]
    private(set) var solution: [Int] = []
    private var dragMode: Bool? = nil   // true adds cells, false removes
    private var dragLast = -1
    private var dragStart = -1
    /// A digit has gone into the cells picked in Notes; the next tap elsewhere starts a new pick.
    private var notesUsed = false
    private var sinceSave: Double = 0
    private let saveURL: URL
    private let defaults: UserDefaults
    private var booted = false

    private var armedShown: Set<Int> = []
    /// Game time when the wait last restarted. An armed fill is scored as if it landed then, so the wait never costs a combo.
    private var armedClock: Double = 0
    /// The first board after a launch holds whatever was armed, so opening the app never fires a risky fill.
    private var holdOnEnter = false
    /// No edit by the player since the board came back from disk or Auto fill was switched on.
    /// While it holds, cells the board forces still fill, but nothing that rests on cross-outs does:
    /// not the cells that were ready then, and not the ones those fills make ready.
    private var quiet = false
    /// Whether the last batch of armed cells ended in a wrong fill.
    private(set) var lastFireWrong = false
    private var lastTouch: Double = 0
    private var comboLossTold: Double = -2
    private var tipToken = 0
    private var settleToken = 0

    init(saveURL: URL? = nil, startClock: Bool = true, defaults: UserDefaults = .standard) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.saveURL = saveURL ?? dir.appendingPathComponent("impossible-sudoku-save.json")
        self.defaults = defaults
        autoFill = defaults.object(forKey: Rules.autoFillKey) as? Bool ?? true
        load()
        booted = true
        if startClock {
            let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.clockFired() }
            RunLoop.main.add(t, forMode: .common)   // keeps ticking while a scroll view is tracking
            timer = t
        }
    }

    private func clockFired() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        if appActive { tick(dt) }
        let awake = appActive && isInteractive && clock.elapsed - lastTouch < Rules.awakeFor
        if awake != keepAwake { keepAwake = awake }
    }

    private func touched() { lastTouch = clock.elapsed }

    private func nextToken() -> Int { token += 1; return token }

    // MARK: - Bank and persistence

    func loadBank(from url: URL) {
        guard let data = try? Data(contentsOf: url),
              let rows = try? JSONDecoder().decode([String].self, from: data) else { return }
        var b: [Tier: [PuzzleEntry]] = [.hard: [], .expert: [], .nightmare: []]
        for line in rows {
            let p = line.split(separator: "|").map(String.init)
            guard p.count == 4, let tier = Tier(rawValue: p[0]), let r = Double(p[2]), p[1].utf8.count == 81 else { continue }
            b[tier]!.append(PuzzleEntry(puzzle: p[1], rating: r / 10, tech: p[3]))
        }
        bank = b
        bankLoaded = true
        // A saved run that no longer makes sense (corrupted file) is dropped.
        if let r = run, !(isValid(r.game) && r.game.isWellFormed && (0...Rules.hearts).contains(r.hearts)
                          && abs(r.score) < 1_000_000_000) { run = nil; save() }
    }

    private func isValid(_ g: GameState) -> Bool {
        g.puzzle.utf8.count == 81 && g.vals.count == 81 && g.notes.count == 81 && g.cross.count == 81 && g.gone.count == 81
            && Sudoku.solve(Sudoku.parse(g.puzzle)).count == 1
    }

    private func load() {
        guard let data = try? Data(contentsOf: saveURL),
              let s = try? JSONDecoder().decode(SaveData.self, from: data) else { return }
        run = s.run; bests = s.bests; played = s.played
        clock.elapsed = s.run?.game.elapsed ?? 0
        // A hint that was paid for comes back with its puzzle.
        if let h = s.hint, let g = s.run?.game, s.hintPuzzle == g.puzzle,
           g.vals.count == 81, (0..<81).contains(h.cell), g.vals[h.cell] == 0 { hint = h }
        holdOnEnter = true
    }

    func save() {
        sinceSave = 0
        syncElapsed()
        var s = SaveData(run: run, bests: bests, played: played)
        if let h = hint, let g = run?.game, frozen == nil { s.hint = h; s.hintPuzzle = g.puzzle }
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: saveURL, options: .atomic) }
    }

    /// Copies the live clock into the saved game state.
    private func syncElapsed() {
        if let r = run, r.game.elapsed != clock.elapsed { run!.game.elapsed = clock.elapsed }
    }

    func best(_ t: Tier) -> Best { bests[t.rawValue] ?? Best() }
    private func updateBest(_ t: Tier, _ f: (inout Best) -> Void) {
        var b = best(t); f(&b); bests[t.rawValue] = b
    }

    func resetStatistics() {
        bests = [:]
        save()
    }

    // MARK: - Runs

    private func newGame(_ tier: Tier) -> GameState? {
        let list = bank[tier] ?? []
        guard !list.isEmpty else { return nil }
        var used = played[tier.rawValue] ?? []
        if used.count >= list.count { used = [] }
        let usedSet = Set(used)
        let open = (0..<list.count).filter { !usedSet.contains($0) }
        let i = open.randomElement() ?? 0
        used.append(i)
        played[tier.rawValue] = used
        let e = list[i]
        return GameState(index: i, puzzle: e.puzzle, rating: e.rating, tech: e.tech,
                         vals: Sudoku.parse(e.puzzle), notes: Array(repeating: 0, count: 81), cross: Array(repeating: 0, count: 81))
    }

    private var lastStart = Date.distantPast

    func startRun(_ tier: Tier) {
        guard Date().timeIntervalSince(lastStart) > 0.6 else { return }   // a double tap must not burn two puzzles
        guard bankLoaded, let g = newGame(tier) else { return }
        lastStart = Date()
        if run != nil { _ = finishRun() }
        holdOnEnter = false; lastWrong = nil
        hint = nil; hintCardOpen = false   // before the save below, so the file never pairs the old hint with the new puzzle
        run = RunState(tier: tier, game: g)
        clock.elapsed = 0
        save()
        enterGame()
    }

    func resumeRun() { if run != nil { enterGame(keepHint: true) } }

    /// Ends the current run, recording its score. Returns whether it set a new best.
    @discardableResult
    func finishRun() -> Bool {
        guard let r = run else { return false }
        var pb = false
        if r.score > 0 && r.score > best(r.tier).run { updateBest(r.tier) { $0.run = r.score }; pb = true }
        run = nil
        save()
        onRecord?(.runEnded(tier: r.tier, score: r.score, solved: r.solved))
        return pb
    }

    private func enterGame(keepHint: Bool = false) {
        showFullApp = false
        guard let r = run else { return }
        let keptHint = keepHint ? hint : nil
        solution = Sudoku.solve(Sudoku.parse(r.game.puzzle)).solution ?? []
        clock.elapsed = r.game.elapsed
        selection = []; primary = -1; digitHighlight = 0; notesUsed = false
        if !keepHint { notesMode = false }   // coming back to the same puzzle keeps the mode the player left it in
        paused = false; hint = keptHint; hintCardOpen = false; overlay = nil
        frozen = nil; celebrating = false; wrongEntry = nil; unitFlash = nil; digitPulse = nil; pops = []
        dragMode = nil
        fillWave = FillWave(token: fillWave.token + 1)
        armWait.token += 1; armedShown = []; tip = nil; lastFireWrong = false
        if !keepHint { held = []; quiet = false }   // a new puzzle starts with nothing on hold
        screen = .game
        touched()
        // A save taken between the last move and its summary (app killed) would otherwise leave a dead board.
        if r.hearts <= 0 { runOver(); return }
        if !r.game.vals.contains(0) { puzzleSolved(); return }
        if holdOnEnter {
            // Nothing risky fires because the app was opened: cells that rest on old cross-outs wait for the player.
            held = Set(armedCells(ignoringHold: true))
            holdOnEnter = false
            quiet = true
        }
        // Once the board is on screen: an untouched puzzle gets its opening notes, and cells the board forces fill.
        settleToken += 1
        let t = settleToken
        let fresh = r.game.points == 0 && r.game.elapsed < 1 && !r.game.notes.contains { $0 != 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.settleToken == t, self.isInteractive else { return }
            if fresh && self.autoFill && self.startNotes { self.openingNotes() } else { self.settleBoard() }
        }
    }

    /// New puzzles open with every possible digit noted (a Settings switch, and only while Auto fill is on).
    var startNotes: Bool { defaults.object(forKey: Rules.startNotesKey) as? Bool ?? Rules.startNotesDefault }

    func goHome() {
        save()
        hintCardOpen = false; frozen = nil; celebrating = false; pops = []
        armWait.token += 1; armedShown = []; settleToken += 1
        screen = .home
    }

    /// The run shown on the game screen: the frozen snapshot during a summary, otherwise the live run.
    var shownRun: RunState? { frozen ?? run }

    // MARK: - Derived state

    var focusDigit: Int {
        guard let g = shownRun?.game else { return 0 }
        if selection.count == 1, primary >= 0, g.vals[primary] != 0 { return g.vals[primary] }
        return digitHighlight
    }

    /// The time the combo is judged at. A cell that is waiting on its cue will be scored from the moment
    /// its wait began, so the ring stands still meanwhile instead of running out and coming back.
    private var comboClock: Double { armedShown.isEmpty ? clock.elapsed : min(clock.elapsed, armedClock) }

    var comboShown: Int {
        guard frozen == nil, let g = run?.game, g.lastAt >= 0, comboClock - g.lastAt <= Rules.comboWindow else { return 1 }
        return g.combo
    }

    var comboFraction: Double {
        guard frozen == nil, let g = run?.game, g.lastAt >= 0 else { return 0 }
        // lastAt can sit a moment ahead of the clock while a cascade is still being drawn.
        return min(1, max(0, Rules.comboWindow - (comboClock - g.lastAt)) / Rules.comboWindow)
    }

    func remaining(_ d: Int) -> Int {
        guard let g = shownRun?.game else { return 0 }
        return 9 - g.vals.filter { $0 == d }.count
    }

    /// The player can act on the board.
    var isInteractive: Bool {
        screen == .game && !paused && overlay == nil && !celebrating && frozen == nil && (run?.hearts ?? 0) > 0
            && autoFillNotice == nil
    }

    // MARK: - Prices

    /// What a hint, a reveal and a wrong digit would take off the score right now on the puzzle in play.
    /// The buttons show these, so a label never names more than the press will cost.
    var hintPrice: Int { taking(Rules.cost(Rules.hintCost, rating: shownRun?.game.rating ?? 4)) }
    var revealPrice: Int { taking(Rules.revealPrice(rating: shownRun?.game.rating ?? 4, reveals: shownRun?.game.reveals ?? 0)) }
    var mistakePrice: Int { taking(Rules.cost(Rules.mistakeCost, rating: shownRun?.game.rating ?? 4)) }

    /// Takes points off the run and records them as a penalty for the summary. Returns what it took,
    /// which the floor can make less than the price.
    @discardableResult
    private func charge(_ r: inout RunState, _ cost: Int) -> Int {
        let before = r.score
        r.score -= cost   // may go negative unless the floor is on: early penalties are a debt
        if Rules.scoreFloor { r.score = max(0, r.score) }
        r.game.penalties += before - r.score
        return before - r.score
    }

    /// What a price would take right now: with the floor on, never more than the score holds.
    private func taking(_ price: Int) -> Int {
        Rules.scoreFloor ? min(price, max(0, shownRun?.score ?? 0)) : price
    }

    var isActive: Bool { isInteractive }

    // MARK: - Clock

    func tick(_ dt: Double) {
        guard isActive, dt > 0 else { return }
        let step = min(dt, 1)
        clock.elapsed += step
        sinceSave += step
        if sinceSave > 5 { save() }
        // The combo running out is an event of its own, so the ring and the hand can mark the loss.
        if let g = run?.game, g.combo >= 2, g.lastAt >= 0, g.lastAt != comboLossTold, comboClock - g.lastAt > Rules.comboWindow {
            comboLossTold = g.lastAt
            onEvent?(.comboLost(from: g.combo))
        }
    }

    func setPaused(_ p: Bool) {
        guard run != nil, screen == .game else { return }
        if p {
            guard overlay == nil, !celebrating else { return }
            paused = true
            overlay = .paused
            dragMode = nil
            onEvent?(.pause)
        } else {
            paused = false
            if case .paused? = overlay { overlay = nil }
            lastTick = Date()
            touched()
            // Cells the board forces fill now (the switch may have been turned on in Settings), and a wait starts over.
            settleBoard()
        }
        save()
    }

    /// Called when the app leaves the foreground mid-game.
    func appWentToBackground() {
        if isInteractive { setPaused(true) } else { save() }
    }

    // MARK: - Selection

    func touchBegan(_ i: Int) {
        guard isInteractive, (0..<81).contains(i), let g = run?.game else { return }
        touched()
        // A tap on a cell that is about to fill stops it. The tap then does what a tap does.
        if armedCells.contains(i) { stopFill(i) }
        let v = g.vals[i]
        let loneFilled = selection.count == 1 && primary >= 0 && g.vals[primary] != 0
        if v != 0 {
            // A number on the board is a highlight switch: one tap lights up every match,
            // a tap on any lit number turns the highlight off again. Same in both modes.
            dragMode = nil
            if focusDigit == v {
                digitHighlight = 0
                if loneFilled || !notesMode { selection = []; primary = -1 }
            } else if notesMode {
                // Keep the empty cells picked for notes; only the highlight changes.
                if loneFilled { selection = []; primary = -1 }
                digitHighlight = v
            } else {
                selection = [i]; primary = i
                digitHighlight = 0
            }
            onEvent?(.select)
            return
        }
        if notesMode {
            // Notes view: tap toggles an empty cell in the selection, drag sweeps cells in or out.
            if loneFilled { selection = []; primary = -1 }
            // Once a digit has gone into the picked cells, a tap elsewhere starts a new pick instead of growing the old one.
            if notesUsed && !selection.contains(i) { selection = []; primary = -1; notesUsed = false }
            dragMode = !selection.contains(i)
            dragStart = i; dragLast = -1
            dragTo(i)
        } else {
            // Tapping the selected empty cell keeps it selected, so a quick second tap before a digit never drops the target.
            selection = [i]; primary = i
            onEvent?(.select)
        }
    }

    func touchMoved(_ i: Int) {
        guard dragMode != nil, isInteractive else { return }
        // A drag that starts on a picked cell and moves onto an unpicked one is growing the pick, not shrinking it.
        if dragMode == false, dragLast == dragStart, i != dragStart, (0..<81).contains(i), (0..<81).contains(dragStart),
           !selection.contains(i) {
            dragMode = true
            selection.insert(dragStart)
        }
        dragTo(i)
    }

    func touchEnded() { dragMode = nil; dragLast = -1; dragStart = -1 }

    private func dragTo(_ i: Int) {
        guard let add = dragMode, i != dragLast, (0..<81).contains(i) else { return }
        dragLast = i
        // Notes only go in empty cells, so a sweep passes over filled ones.
        if add, let g = run?.game, g.vals[i] != 0 { return }
        let before = selection.count
        if add { selection.insert(i); primary = i }
        else { selection.remove(i); primary = selection.sorted().last ?? -1 }
        if selection.count != before { onEvent?(.select) }
    }

    /// One tap on a cell (VoiceOver activation and keyboard).
    func tapCell(_ i: Int) { touchBegan(i); touchEnded() }

    /// Makes `i` part of the selection without toggling it off.
    func select(_ i: Int) {
        guard isInteractive, (0..<81).contains(i) else { return }
        if !selection.contains(i) {
            if notesMode { selection.insert(i) } else { selection = [i] }
        }
        primary = i
    }

    /// VoiceOver digit action on a cell.
    func accessibilityInput(_ d: Int, at i: Int) {
        guard isInteractive, (0..<81).contains(i) else { return }
        selection = [i]; primary = i      // the action was named for this cell only
        input(d)
    }

    func clearSelection() { selection = []; primary = -1; notesUsed = false }

    /// A tap on empty background: nothing stays selected or lit.
    func clearAll() {
        guard isInteractive, !hintCardOpen || hintCardBeside else { return }
        clearSelection()
        digitHighlight = 0
    }

    func toggleNotes() {
        touched()
        notesMode.toggle()
        notesUsed = false
        onEvent?(.select)
        // Leaving Notes with several cells picked drops them all, so no stray cell is left armed for a real digit.
        if !notesMode && selection.count > 1 { selection = []; primary = -1 }
    }

    /// Whether Undo and Erase have anything to act on (the buttons dim when they don't).
    var canUndo: Bool { run?.game.undo.isEmpty == false }
    var canErase: Bool {
        guard let g = run?.game else { return false }
        return selection.contains { g.vals[$0] == 0 && g.notes[$0] != 0 }
    }

    func moveSelection(dr: Int, dc: Int) {
        guard isInteractive else { return }
        let cur = primary >= 0 ? primary : 40
        let r = (Sudoku.row[cur] + dr + 9) % 9, c = (Sudoku.col[cur] + dc + 9) % 9
        primary = r * 9 + c
        selection = [primary]
        if let g = run?.game, g.vals[primary] != 0 { digitHighlight = 0 }
    }

    // MARK: - Input

    func input(_ d: Int) {
        guard (1...9).contains(d), var r = run else { return }
        touched()
        let b = Sudoku.bit(d)
        let targets = selection.filter { r.game.vals[$0] == 0 }.sorted()
        if targets.isEmpty || !isInteractive {
            // With nothing to fill, a digit key just lights up that digit (allowed any time the board is visible).
            // Pressing the lit digit again turns the highlight off.
            if frozen == nil && !paused {
                let wasOn = focusDigit == d
                if isInteractive { clearSelection() }   // only filled cells can be selected here
                digitHighlight = wasOn ? 0 : d
            }
            return
        }
        if notesMode {
            // One key walks a note through its three states: add it, cross it out, remove it.
            // A digit goes into every picked cell that lacks it first, so a mixed pick never crosses anything out by accident.
            pushUndo(&r.game)
            quiet = false
            let lacking = targets.filter { r.game.notes[$0] & b == 0 }
            if !lacking.isEmpty {
                for i in lacking { r.game.notes[i] |= b; r.game.cross[i] &= ~b; r.game.gone[i] &= ~b }
                held.subtract(lacking)
            } else if targets.allSatisfy({ r.game.cross[$0] & b != 0 }) {
                for i in targets {
                    r.game.notes[i] &= ~b; r.game.cross[i] &= ~b; r.game.gone[i] |= b
                    // With its last note gone the cell is blank again and remembers nothing: a first note there never fills it.
                    if r.game.notes[i] == 0 { r.game.gone[i] = 0 }
                }
                held.subtract(targets)
            } else {
                held.subtract(targets.filter { r.game.cross[$0] & b == 0 })
                for i in targets { r.game.cross[i] |= b }
            }
            digitHighlight = d
            notesUsed = true
            onEvent?(.note)
            settle(r, Batch(), noteEdit: true)
            return
        }
        let cell = targets[0]
        if r.game.vals.filter({ $0 == d }).count == 9 {
            // All nine are placed, so this can only be wrong: light the digit up (or switch it off) instead of costing a heart.
            digitHighlight = digitHighlight == d ? 0 : d
            return
        }
        guard cell < solution.count else { return }
        if d == solution[cell] {
            digitHighlight = d
            var out = Batch()
            quiet = false
            put(&r, cell, d, typed: true, scored: true, at: clock.elapsed, into: &out)
            settle(r, out, noteEdit: false)
        } else {
            // The digit that was just rejected here is still showing: a repeat (a double tap) must not cost a second heart.
            if let w = wrongEntry, w.cell == cell, w.digit == d { return }
            mistake(cell, d)
        }
    }

    private func pushUndo(_ g: inout GameState) {
        g.undo.append(UndoEntry(notes: g.notes, cross: g.cross))
        if g.undo.count > 60 { g.undo.removeFirst() }
    }

    /// Drops undo steps that would change nothing, so Undo never has a dead press and its button dims when it should.
    private func pruneUndo(_ g: inout GameState) {
        var kept: [UndoEntry] = []
        for u in g.undo where kept.last.map({ $0.notes != u.notes || $0.cross != u.cross }) ?? true { kept.append(u) }
        while let top = kept.last, top.notes == g.notes, top.cross == g.cross { kept.removeLast() }
        g.undo = kept
    }

    // MARK: - Placing digits

    /// One digit that went on the board during an action.
    private struct Fill {
        let cell: Int, digit: Int, points: Int, combo: Int
        /// The player's own digit (typed or revealed), as opposed to a cell that filled itself.
        let typed: Bool
        let scored: Bool
    }

    /// Everything one action put on the board, collected first and shown once.
    private struct Batch {
        var fills: [Fill] = []
        var wrong: WrongEntry? = nil
        var wrongByFill = false
        /// Points the wrong digit took, which the floor can make less than its price.
        var wrongCost = 0
        var units: Set<Int> = []
        var unitOrigin = -1
        var digitsDone: Set<Int> = []
        /// The fills a new puzzle makes from its opening notes, before the player has done anything:
        /// drawn like any cascade, but they score nothing, leave the combo alone and are not a chain.
        var unscored = false
    }

    /// Board, notes, undo history and score for one digit. No published state, no save, no timer.
    private func put(_ r: inout RunState, _ i: Int, _ d: Int, typed: Bool, scored: Bool, at now: Double, into out: inout Batch) {
        guard r.game.vals[i] == 0 else { return }
        r.game.vals[i] = d; r.game.notes[i] = 0; r.game.cross[i] = 0; r.game.gone[i] = 0
        let nb = ~Sudoku.bit(d)
        for p in Sudoku.peers[i] { r.game.notes[p] &= nb; r.game.cross[p] &= nb; r.game.gone[p] &= nb }
        // Keep the undo history consistent with the placement, so Undo can't bring back notes it just cleared.
        for k in r.game.undo.indices where r.game.undo[k].notes.count == 81 && r.game.undo[k].cross.count == 81 {
            r.game.undo[k].notes[i] = 0; r.game.undo[k].cross[i] = 0
            for p in Sudoku.peers[i] { r.game.undo[k].notes[p] &= nb; r.game.undo[k].cross[p] &= nb }
        }
        var pts = 0
        if scored {
            let g = r.game
            // The 20 second test uses `now`; a cell that waited on its cue is judged from when the wait began.
            r.game.combo = g.lastAt >= 0 && now - g.lastAt <= Rules.comboWindow ? min(Rules.maxCombo, g.combo + 1) : 1
            r.game.lastAt = clock.elapsed
            pts = Int((100 * Rules.multiplier(g.rating) * Double(r.game.combo)).rounded())
            r.score += pts; r.game.points += pts
            if r.game.combo > r.bestCombo { r.bestCombo = r.game.combo }
        }
        out.fills.append(Fill(cell: i, digit: d, points: pts, combo: r.game.combo, typed: typed, scored: scored))
        // Completed rows, columns and boxes, and digits with all nine placed.
        for u in Sudoku.units where u.contains(i) && u.allSatisfy({ r.game.vals[$0] != 0 }) {
            out.units.formUnion(u); out.unitOrigin = i
        }
        if r.game.vals.filter({ $0 == d }).count == 9 { out.digitsDone.insert(d) }
    }

    // MARK: - Auto fill

    private func live(_ g: GameState, _ i: Int) -> Int { g.notes[i] & ~g.cross[i] & 511 }

    /// The digit cell `i` would fill itself with, or nil. Reads placed digits and the player's notes only, never the answer.
    /// A cell is ready when it has one live note, the board allows that digit there, and the player has
    /// ruled out every other digit the board allows (crossed it out, or noted it and removed it).
    /// `c` is `Sudoku.basicCandidates` of the board.
    private func readyDigit(_ g: GameState, _ i: Int, _ c: [Int]) -> Int? {
        guard autoFill, g.vals[i] == 0 else { return nil }
        let m = live(g, i)
        guard Sudoku.popcount[m] == 1, m & c[i] != 0, c[i] & ~(g.notes[i] | g.gone[i]) == 0 else { return nil }
        return Sudoku.digitsOf[m][0]
    }

    /// The board itself leaves this cell one digit, and it is the cell's one live note. Such a fill cannot be wrong.
    private func isSure(_ g: GameState, _ i: Int, _ c: [Int]) -> Bool {
        readyDigit(g, i, c) != nil && c[i] == live(g, i)
    }

    private func armedCells(ignoringHold: Bool) -> [Int] {
        guard autoFill, frozen == nil, let g = run?.game, g.vals.count == 81 else { return [] }
        let c = Sudoku.basicCandidates(g.vals)
        return (0..<81).filter { readyDigit(g, $0, c) != nil && !isSure(g, $0, c) && (ignoringHold || !held.contains($0)) }
    }

    /// Cells showing the cue: ready to fill, resting on the player's own cross-outs, and not on hold.
    /// Derived from the board every time, never stored.
    var armedCells: [Int] { armedCells(ignoringHold: false) }

    /// Every sure cell, wave after wave in reading order, until none is left.
    private func fillSure(_ r: inout RunState, at now: Double, into out: inout Batch) {
        let scored = !out.unscored
        guard autoFill, solution.count == 81 else { return }
        while true {
            let c0 = Sudoku.basicCandidates(r.game.vals)
            let wave = (0..<81).filter { isSure(r.game, $0, c0) }
            if wave.isEmpty { return }
            var placed = false
            for i in wave {
                let c = Sudoku.basicCandidates(r.game.vals)
                // The last test only guards a damaged save: a sure digit is always the answer.
                guard isSure(r.game, i, c), let d = readyDigit(r.game, i, c), d == solution[i] else { continue }
                put(&r, i, d, typed: false, scored: scored, at: now, into: &out)
                placed = true
            }
            if !placed { return }
        }
    }

    /// The end of every action that changes digits or notes: cells the board forces fill at once,
    /// everything is shown and saved in one step, and cells resting on cross-outs start their wait.
    /// `holdNewExcept`: for actions that never start a risky fill themselves (Undo, opening the app, switching
    /// Auto fill on). Whatever their cascade leaves one note away from filling waits for the player, except the given cells.
    private func settle(_ r: RunState, _ out: Batch, noteEdit: Bool, holdNewExcept keep: Set<Int>? = nil) {
        var r = r, out = out
        fillSure(&r, at: clock.elapsed, into: &out)
        let span = commit(r, out)
        if let keep { held.formUnion(armedCells(ignoringHold: true).filter { !keep.contains($0) }) }
        rearm(restart: noteEdit, after: span)
    }

    /// Runs the auto fill test on the board as it stands. Used when the board comes back into play.
    func settleBoard() {
        guard isInteractive, let r = run else { return }
        settle(r, Batch(), noteEdit: true, holdNewExcept: quiet ? [] : nil)
    }

    /// Starts, keeps or cancels the wait for armed cells.
    private func rearm(restart: Bool, after lead: Double = 0) {
        let now = Set(armedCells)
        defer { armedShown = now }
        guard !now.isEmpty else { armWait.token += 1; return }               // cancels a wait in flight
        guard restart || !now.isSubset(of: armedShown) else { return }       // nothing new: let the wait run on
        let wait = assistive() ? Rules.autoFillWaitAssistive : Rules.autoFillWait
        armWait = ArmWait(token: armWait.token + 1, duration: lead + wait)
        armedClock = clock.elapsed
        let t = armWait.token
        DispatchQueue.main.asyncAfter(deadline: .now() + lead + wait) { [weak self] in
            guard let self, self.armWait.token == t else { return }
            self.fireArmed()
        }
        let fresh = now.subtracting(armedShown).sorted()
        if let first = fresh.first, let g = run?.game {
            onEvent?(.armed(cells: fresh, digit: Sudoku.digitsOf[live(g, first)].first ?? 0))
        }
    }

    /// The wait is over: armed cells fill as one batch, in reading order. The first wrong one ends the batch.
    /// Not private, so tests can call it without timers.
    func fireArmed() {
        lastFireWrong = false
        guard autoFill, isInteractive, appActive, var r = run, solution.count == 81 else { return }   // not in play: the wait restarts on return
        let batch = armedCells
        guard !batch.isEmpty else { return }
        var out = Batch()
        let now = min(clock.elapsed, armedClock)
        for (k, i) in batch.enumerated() {
            let c = Sudoku.basicCandidates(r.game.vals)
            guard let d = readyDigit(r.game, i, c) else { continue }            // an earlier fill changed it
            if d == solution[i] {
                put(&r, i, d, typed: false, scored: true, at: now, into: &out)
                fillSure(&r, at: now, into: &out)
            } else {
                // A wrong last note is a wrong digit: same heart, same price. One action never costs more than one heart,
                // so the cells behind it are not looked at and wait for the player.
                out.wrongCost = wrongDigit(&r, i, d)
                out.wrong = WrongEntry(cell: i, digit: d, token: nextToken())
                out.wrongByFill = true
                held.formUnion(batch[(k + 1)...])
                // Also the cells this batch's right fills have just left with one note: no second heart without a move.
                let c2 = Sudoku.basicCandidates(r.game.vals)
                held.formUnion((0..<81).filter { readyDigit(r.game, $0, c2) != nil && !isSure(r.game, $0, c2) })
                lastFireWrong = true
                break
            }
        }
        let span = commit(r, out)
        rearm(restart: false, after: span)
    }

    /// Stops a cell that is about to fill. It keeps its notes and waits for the player.
    func stopFill(_ i: Int) {
        guard armedCells.contains(i) else { return }
        held.insert(i)
        onEvent?(.stopped)
        rearm(restart: false)
    }

    /// What a wrong digit costs, typed or filled from the notes, and the mark it leaves:
    /// the digit stays in the cell as a crossed-out note, on the board and in the undo history.
    @discardableResult
    private func wrongDigit(_ r: inout RunState, _ i: Int, _ d: Int) -> Int {
        r.game.mistakes += 1
        r.hearts = max(0, r.hearts - 1)
        let took = charge(&r, Rules.cost(Rules.mistakeCost, rating: r.game.rating))
        r.game.combo = 1; r.game.lastAt = -1
        let b = Sudoku.bit(d)
        r.game.notes[i] |= b; r.game.cross[i] |= b; r.game.gone[i] &= ~b
        for k in r.game.undo.indices where r.game.undo[k].notes.count == 81 && r.game.undo[k].cross.count == 81
            && r.game.undo[k].notes[i] & b != 0 { r.game.undo[k].cross[i] |= b }
        return took
    }

    /// Publishes one action: the board, the selection, the feedback and the save. Returns how long the drawing takes.
    @discardableResult
    private func commit(_ r: RunState, _ out: Batch) -> Double {
        var r = r
        let own = out.fills.filter { !$0.typed }
        let typed = out.fills.first { $0.typed }
        let solvedNow = !r.game.vals.contains(0)
        // When each self-filled cell is drawn. The board is already final; only the eye is staggered.
        let still = motionReduced() || out.wrong != nil
        var delays: [Int: Double] = [:]
        for (k, f) in own.enumerated() { delays[f.cell] = still ? 0 : Rules.cascadeDelay(typed == nil ? k : k + 1) }
        let span = own.last.flatMap { delays[$0.cell] } ?? 0

        if !own.isEmpty {
            // A cell that fills itself leaves the selection, and never moves the lit digit.
            let cells = own.map(\.cell)
            selection.subtract(cells)
            if cells.contains(primary) { primary = selection.sorted().last ?? -1 }
            if selection.isEmpty { notesUsed = false }
            // The combo window opens when the last cell lands, not while the cascade is still being drawn.
            if r.game.lastAt >= 0 { r.game.lastAt = clock.elapsed + span }
        }
        if out.fills.count > r.bestChain && !own.isEmpty && !out.unscored { r.bestChain = out.fills.count }
        held.subtract(out.fills.map(\.cell))
        pruneUndo(&r.game)
        let before = run
        run = r
        if let b = before, r.bestChain > b.bestChain || r.bestCombo > b.bestCombo {
            onRecord?(.moves(tier: r.tier, chain: r.bestChain, combo: r.bestCombo))
        }
        if r.bestCombo > best(r.tier).combo { updateBest(r.tier) { $0.combo = r.bestCombo } }
        if r.bestChain > best(r.tier).chain { updateBest(r.tier) { $0.chain = r.bestChain } }
        // A paid hint stays until the board moves on from it: its own cell is filled, or one of its pattern cells is.
        // A free card goes with the next digit of any kind.
        if let h = hint, h.kind == .stuck ? !out.fills.isEmpty : out.fills.contains(where: { $0.cell == h.cell || h.keyCells.contains($0.cell) }) {
            hint = nil; hintCardOpen = false
        }
        if let w = wrongEntry, out.fills.contains(where: { $0.cell == w.cell }) { wrongEntry = nil }

        if !own.isEmpty { fillWave = FillWave(token: fillWave.token + 1, delays: delays) }
        present(out, typed: typed, own: own, delays: delays, span: span, solved: solvedNow)
        save()

        if let w = out.wrong {
            showWrong(w, hearts: r.hearts, byFill: out.wrongByFill, cost: out.wrongCost)
        } else if solvedNow {
            celebrating = true
            selection = []; primary = -1; digitHighlight = 0
            onEvent?(.boardComplete)
            // The wave follows the last cell of the cascade, and the finished board is held a moment before the summary.
            let lead = own.isEmpty ? 0 : span + 0.25
            if lead == 0 { solveToken += 1 }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + lead) { [weak self] in self?.solveToken += 1 } }
            let puzzle = r.game.puzzle
            DispatchQueue.main.asyncAfter(deadline: .now() + lead + 1.45) { [weak self] in
                guard let self, self.run?.game.puzzle == puzzle else { return }   // summed up already, or another run
                self.puzzleSolved()
            }
        }
        return span
    }

    /// Chips, flashes, haptics and the one announcement for an action.
    private func present(_ out: Batch, typed: Fill?, own: [Fill], delays: [Int: Double], span: Double, solved: Bool) {
        if let f = typed {
            if f.scored { addPop(f.cell, "+\(f.points.formatted())", combo: f.combo, kind: .points) }
            onEvent?(.placed(cell: f.cell, digit: f.digit, points: f.points, combo: f.combo, revealed: !f.scored))
        }
        // Chips: one per cell for a short cascade. A long one gets its first four and one total for the rest.
        // The opening fills earn nothing, so they get no chips.
        let chips = out.unscored ? [] : own
        let single = chips.count <= 5 ? chips : Array(chips.prefix(4))
        for f in single {
            addPop(f.cell, "+\(f.points.formatted())", combo: f.combo, kind: .points, delay: delays[f.cell] ?? 0)
        }
        if chips.count > 5, let last = chips.last {
            let rest = chips.dropFirst(4)
            addPop(last.cell, "+\(rest.reduce(0) { $0 + $1.points }.formatted())", combo: last.combo, kind: .points,
                   delay: delays[last.cell] ?? 0, life: 1.5, detail: "\(rest.count) cells")
        }
        for (k, f) in own.enumerated() {
            onEvent?(.autoFilled(cell: f.cell, digit: f.digit, index: k + 1, count: own.count, combo: f.combo, delay: delays[f.cell] ?? 0))
        }
        if let first = own.first {
            onEvent?(.cascade(cells: own.count, points: own.reduce(0) { $0 + $1.points }, combo: own.last?.combo ?? 1,
                              typed: typed.map { $0.points }, first: (first.cell, first.digit)))
        }
        guard !solved else { return }
        // Completed units and digits: at once for the player's own digit, once more at the end of a cascade for the rest.
        if !out.units.isEmpty || !out.digitsDone.isEmpty {
            let units = out.units, origin = out.unitOrigin, digits = out.digitsDone
            let show = { [weak self] in
                guard let self, self.frozen == nil, !self.paused else { return }
                if !units.isEmpty {
                    self.unitFlash = UnitFlash(cells: units, origin: origin, token: self.nextToken())
                    self.onEvent?(.unitComplete)
                }
                if !digits.isEmpty {
                    self.digitPulse = DigitPulse(digits: digits, token: self.nextToken())
                    for d in digits.sorted() { self.onEvent?(.digitComplete(d)) }
                }
            }
            if span == 0 { show() } else { DispatchQueue.main.asyncAfter(deadline: .now() + span) { show() } }
        }
    }

    /// The red digit, the lost heart and what follows it.
    private func showWrong(_ w: WrongEntry, hearts: Int, byFill: Bool, cost: Int) {
        wrongEntry = w
        if cost > 0 { addPop(w.cell, "−\(cost.formatted())", kind: .penalty) }
        onEvent?(byFill ? .wrongFill(cell: w.cell, digit: w.digit, heartsLeft: hearts) : .mistake(cell: w.cell, heartsLeft: hearts))
        lastWrong = (w.cell, w.digit, byFill)
        if hearts > 0 {
            // On the last heart the wrong digit stays in its cell, so the result card shows where the run ended.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                if self?.wrongEntry == w { self?.wrongEntry = nil }
            }
            if byFill && !defaults.bool(forKey: "autoFillNoticeSeen") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                    // If the game was paused or left meanwhile it stays unseen, and the next wrong fill explains.
                    guard let self, self.screen == .game, self.overlay == nil, self.frozen == nil, !self.paused else { return }
                    self.defaults.set(true, forKey: "autoFillNoticeSeen")
                    self.autoFillNotice = AutoFillNotice(cell: w.cell, digit: w.digit)
                }
            } else if hearts == 1 {
                showTip("Last heart.", for: 6)
            } else if !byFill && !defaults.bool(forKey: "wrongTipSeen") {
                defaults.set(true, forKey: "wrongTipSeen")
                showTip("A wrong digit costs a heart. Try Notes.", for: 8)
            }
        } else {
            celebrating = true   // blocks input while the last heart breaks
            let puzzle = run?.game.puzzle
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, self.run?.game.puzzle == puzzle else { return }
                self.runOver()
            }
        }
    }

    /// The last wrong digit of the run, for the run over card.
    private var lastWrong: (cell: Int, digit: Int, byFill: Bool)?

    /// Closes the notice about the first wrong fill.
    func closeAutoFillNotice(turnOff: Bool) {
        autoFillNotice = nil
        if turnOff { autoFill = false }
        lastTick = Date()
        settleBoard()
    }

    private func showTip(_ text: String, for seconds: Double) {
        tipToken += 1
        let t = tipToken
        tip = text
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.tipToken == t else { return }
            self.tip = nil
        }
    }

    private func mistake(_ i: Int, _ d: Int) {
        guard var r = run else { return }
        let took = wrongDigit(&r, i, d)
        run = r
        quiet = false
        // No fill follows a lost heart without a new move from the player.
        held.formUnion(armedCells)
        showWrong(WrongEntry(cell: i, digit: d, token: nextToken()), hearts: r.hearts, byFill: false, cost: took)
        save()
        rearm(restart: false)
    }

    func erase() {
        guard isInteractive, var r = run else { return }
        touched()
        let ts = selection.filter { r.game.vals[$0] == 0 && r.game.notes[$0] != 0 }
        if ts.isEmpty { return }
        pushUndo(&r.game)
        for i in ts { r.game.notes[i] = 0; r.game.cross[i] = 0; r.game.gone[i] = 0 }
        quiet = false
        held.subtract(ts)
        if notesMode { notesUsed = true }
        onEvent?(.note)
        settle(r, Batch(), noteEdit: true)
    }

    func undo() {
        guard isInteractive, var r = run, let u = r.game.undo.popLast() else { return }
        touched()
        guard u.notes.count == 81, u.cross.count == 81 else { run = r; return }
        let armedBefore = Set(armedCells)
        // Notes can't come back for cells that have since been filled.
        r.game.notes = (0..<81).map { r.game.vals[$0] == 0 ? u.notes[$0] : 0 }
        r.game.cross = (0..<81).map { r.game.vals[$0] == 0 ? u.cross[$0] : 0 }
        // A note that is back is no longer one the player removed.
        for i in 0..<81 { r.game.gone[i] &= ~r.game.notes[i] }
        // Undo is a step back, not an elimination: a cell it leaves with one note waits for the player.
        // A cell that was already about to fill, and still is, carries on.
        let c = Sudoku.basicCandidates(r.game.vals)
        held.formUnion((0..<81).filter { readyDigit(r.game, $0, c) != nil && !isSure(r.game, $0, c) && !armedBefore.contains($0) })
        quiet = false
        onEvent?(.note)
        // The same goes for cells left with one note by the cells Undo makes the board fill.
        settle(r, Batch(), noteEdit: true, holdNewExcept: armedBefore)
    }

    func autoNotes() {
        guard isInteractive, var r = run else { return }
        touched()
        let c = Sudoku.basicCandidates(r.game.vals)
        var g = r.game
        for i in 0..<81 where g.vals[i] == 0 { g.notes[i] = c[i]; g.cross[i] &= c[i] }
        guard g.notes != r.game.notes || g.cross != r.game.cross else { return }   // nothing to add: no empty Undo step
        pushUndo(&r.game)
        quiet = false
        // Auto notes never ends a hold: a cell the player stopped stays stopped. A cell whose kept cross-outs
        // leave it one live note shows the cue and fills like any other.
        r.game.notes = g.notes; r.game.cross = g.cross
        for i in 0..<81 { r.game.gone[i] = 0 }   // every possible digit is back on the page
        onEvent?(.note)
        settle(r, Batch(), noteEdit: true)
    }

    /// The notes a new puzzle opens with when that setting is on. No undo step: there is nothing to go back to.
    private func openingNotes() {
        guard isInteractive, var r = run else { return }
        let c = Sudoku.basicCandidates(r.game.vals)
        // They are written a moment after the board appears. Anything the player did in that moment stays:
        // a crossed-out digit (a wrong digit leaves one) keeps its mark, and what they ruled out stays ruled out.
        for i in 0..<81 where r.game.vals[i] == 0 {
            let marked = r.game.notes[i] & r.game.cross[i]
            r.game.notes[i] = (c[i] & ~r.game.gone[i]) | marked
            r.game.cross[i] = marked
        }
        onEvent?(.note)
        // Cells these notes force fill at once, as always, but the player has not done anything yet, so they score nothing.
        var out = Batch(); out.unscored = true
        settle(r, out, noteEdit: true)
    }

    // MARK: - Hints

    func requestHint() {
        guard isInteractive, run?.game.vals.contains(0) == true else { return }
        touched()
        // A hint already paid for opens again for free. Revealing is only ever the priced button on the card.
        // A free "no hint for this step" card is not kept: the next press asks the engine again.
        if let h = hint, h.kind == .place { hintCardOpen = true; return }
        hint = nil
        // Cells that are about to fill go first, so points never buy a hint for a cell that fills itself a moment later.
        // If that costs a heart or finishes the puzzle, no hint is taken.
        if !armedCells.isEmpty {
            fireArmed()
            guard !lastFireWrong, isInteractive, run?.game.vals.contains(0) == true else { return }
        }
        guard var r = run else { return }
        // The engine is asked before anything is charged: when it has nothing to say, the card is free.
        switch Grader.hint(r.game.vals) {
        case let .place(cell, digit, tech, key):
            r.game.hints += 1; r.game.combo = 1; r.game.lastAt = -1
            let cost = charge(&r, Rules.cost(Rules.hintCost, rating: r.game.rating))
            run = r
            let extra = key.tech != tech ? " After that, a \(tech.lowercased()) places a digit in the cell with the solid outline." : ""
            hint = HintInfo(kind: .place, cell: cell, digit: digit, title: key.tech, body: key.desc + extra, keyCells: Set(key.cells))
            if cost > 0 { addPop(cell, "−\(cost.formatted())", kind: .hint) }
        case .stuck:
            let c = Sudoku.basicCandidates(r.game.vals)
            var bestCell = -1, bestN = 10
            for i in 0..<81 where r.game.vals[i] == 0 && Sudoku.popcount[c[i]] < bestN { bestN = Sudoku.popcount[c[i]]; bestCell = i }
            guard bestCell >= 0, bestCell < solution.count else { return }
            hint = HintInfo(kind: .stuck, cell: bestCell, digit: solution[bestCell], title: "No hint for this step",
                            body: "The next step needs a chain longer than hints can explain, so this one is free. You can reveal the outlined cell, the one with the fewest possible digits.",
                            keyCells: [])
        }
        // The outlined cell becomes the selected one, so the next digit goes where the hint points.
        if !notesMode, let h = hint { selection = [h.cell]; primary = h.cell }
        digitHighlight = 0   // the hint's outlines are the only highlight while it is fresh
        hintCardOpen = true
        onEvent?(.hint)
        save()
    }

    func revealHint(_ cell: Int) {
        guard isInteractive, var r = run, (0..<81).contains(cell), r.game.vals[cell] == 0, cell < solution.count else { return }
        touched()
        quiet = false
        let cost = charge(&r, Rules.revealPrice(rating: r.game.rating, reveals: r.game.reveals))
        r.game.reveals += 1
        // A revealed digit scores nothing and ends the combo, whether or not a paid hint came first.
        r.game.combo = 1; r.game.lastAt = -1
        if cost > 0 { addPop(cell, "−\(cost.formatted())", kind: .hint) }
        var out = Batch()
        put(&r, cell, solution[cell], typed: true, scored: false, at: clock.elapsed, into: &out)
        settle(r, out, noteEdit: false)
    }

    /// Closes the card; the hint keeps its outlines and the Hint button opens it again for free.
    func closeHintCard() {
        hintCardOpen = false
        if hint?.kind == .stuck { hint = nil }
    }

    // MARK: - End of puzzle and run

    private func puzzleSolved() {
        syncElapsed()
        guard var r = run, !r.game.vals.contains(0), overlay == nil else { celebrating = false; return }
        let previousRunScore = r.score
        let g = r.game, m = Rules.multiplier(g.rating)
        let helped = g.hints > 0 || g.reveals > 0
        let forfeit = helped && Rules.hintForfeitsTimeBonus
        let underPar = max(0, Int(((Rules.par(g.rating) - g.elapsed) / 60 * Rules.timeBonusPerMinute * m).rounded()))
        let timeBonus = forfeit ? 0 : underPar
        let clean = g.mistakes == 0 && !helped
        let cleanBonus = clean ? Int((Rules.cleanBonus * m).rounded()) : 0
        r.score += timeBonus + cleanBonus
        r.solved += 1
        let heartsBefore = r.hearts
        let healed = g.mistakes == 0 && r.hearts < Rules.hearts
        if healed { r.hearts += 1 }
        var fastPB = false
        let b = best(r.tier)
        if !helped && (b.fastest == 0 || Int(g.elapsed) < b.fastest) { fastPB = true }
        updateBest(r.tier) {
            $0.solved += 1
            if fastPB { $0.fastest = max(1, Int(g.elapsed)) }
        }
        frozen = r                      // keep the finished board on screen behind the summary
        hint = nil; hintCardOpen = false
        held = []; armWait.token += 1; armedShown = []; tip = nil
        if let next = newGame(r.tier) {
            r.game = next
            solution = Sudoku.solve(Sudoku.parse(next.puzzle)).solution ?? []
        }
        clock.elapsed = 0
        run = r
        save()
        celebrating = false
        onEvent?(.solved)
        onRecord?(.solved(tier: r.tier, clean: clean, underPar: !helped && underPar > 0, heartsLeft: heartsBefore,
                          runSolved: r.solved, runScore: r.score))
        overlay = .solved(SolvedSummary(puzzleNumber: r.solved, previousRunScore: previousRunScore,
                                        rating: g.rating, tech: g.tech, elapsed: g.elapsed, par: Rules.par(g.rating),
                                        points: g.points, timeBonus: timeBonus, cleanBonus: clean ? cleanBonus : nil,
                                        mistakes: g.mistakes, hints: g.hints, reveals: g.reveals, penalties: g.penalties, heartRestored: healed, hearts: r.hearts,
                                        runScore: r.score, fastestPB: fastPB, bestRun: b.run,
                                        timeBonusForfeit: forfeit && underPar > 0))
    }

    func nextPuzzle() {
        guard run != nil else { return }
        overlay = nil
        enterGame()
    }

    private func runOver() {
        guard let r = run, r.hearts <= 0, overlay == nil else { celebrating = false; return }
        showRunResult(r, outOfHearts: true)
    }

    /// The player chose to end the run. On the game screen they get the same result card as running out of hearts.
    func endRun() {
        guard let r = run else { return }
        if screen == .game {
            paused = false; overlay = nil
            showRunResult(r, outOfHearts: false)
        } else {
            finishRun()
            hint = nil; hintCardOpen = false
        }
    }

    private func showRunResult(_ r: RunState, outOfHearts: Bool) {
        let previousBest = best(r.tier).run
        frozen = r
        let pb = finishRun()
        celebrating = false
        hint = nil; hintCardOpen = false
        selection = []; primary = -1; digitHighlight = 0; notesUsed = false
        held = []; armWait.token += 1; armedShown = []; tip = nil; autoFillNotice = nil
        onEvent?(.runOver)
        var summary = RunOverSummary(previousBest: previousBest, tier: r.tier, rating: r.game.rating, tech: r.game.tech,
                                     solved: r.solved, bestCombo: r.bestCombo, score: r.score, newBest: pb,
                                     outOfHearts: outOfHearts, bestChain: r.bestChain)
        if outOfHearts, let w = lastWrong, w.cell < solution.count {
            summary.lastWrong = (w.cell, w.digit, solution[w.cell])
            summary.byAutoFill = w.byFill
        }
        lastWrong = nil
        overlay = .runOver(summary)
        if pb { DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.onEvent?(.newBest) } }
    }

    func closeOverlayToHome() {
        overlay = nil
        showFullApp = false
        paused = false
        goHome()
    }

    // MARK: - Score pops

    private func addPop(_ cell: Int, _ text: String, combo: Int = 1, kind: ScorePop.Kind,
                        delay: Double = 0, life: Double? = nil, detail: String? = nil) {
        // Charges stay up a little longer than points, so a loss is never missed.
        let life = life ?? (kind == .points ? 0.95 : 1.5)
        let p = ScorePop(cell: cell, text: text, combo: combo, kind: kind, delay: delay, life: life, detail: detail)
        pops.append(p)
        if pops.count > 6 { pops.removeFirst(pops.count - 6) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + life) { [weak self] in
            self?.pops.removeAll { $0.id == p.id }
        }
    }

    // MARK: - Debug helpers

    #if DEBUG
    /// Fills every empty cell but one with its answer, for testing the end of a puzzle.
    func debugFillAllButOne() {
        guard var r = run else { return }
        let empties = (0..<81).filter { r.game.vals[$0] == 0 }
        for i in empties.dropLast() where i < solution.count {
            r.game.vals[i] = solution[i]; r.game.notes[i] = 0; r.game.cross[i] = 0
        }
        run = r
        hint = nil; hintCardOpen = false
        if let last = empties.last { selection = [last]; primary = last }
        setPaused(false)
        save()
    }

    /// Sets up a good-looking mid-run board for App Store screenshots: every easy step done,
    /// candidates filled in, the next step needs a named technique, a live x4 combo and a focus digit.
    func debugShowcase() {
        guard var r = run else { return }
        let s = GraderState(r.game.vals)
        var nextHard: Step? = nil
        for _ in 0..<400 {
            guard let st = Grader.nextStep(s) else { break }
            if (Grader.weights[st.tech] ?? 0) >= 4.0 { nextHard = st; break }
            s.apply(st)
        }
        for i in 0..<81 where r.game.vals[i] == 0 && s.vals[i] != 0 {
            r.game.vals[i] = s.vals[i]
        }
        for i in 0..<81 {
            r.game.notes[i] = r.game.vals[i] == 0 ? s.cand[i] : 0
            r.game.cross[i] = 0
        }
        // Cross out what the technique removes, so the notes look worked on.
        if let st = nextHard {
            for e in st.elim where r.game.vals[e.cell] == 0 { r.game.cross[e.cell] |= Sudoku.bit(e.digit) }
        }
        r.game.elapsed = 402
        r.game.combo = 4
        r.game.lastAt = 400
        r.game.mistakes = 0; r.game.hints = 0; r.game.reveals = 0; r.game.penalties = 0
        r.score = 18_640
        r.solved = max(r.solved, 3)
        r.bestCombo = max(r.bestCombo, 5)
        r.hearts = 3
        run = r
        clock.elapsed = r.game.elapsed
        hint = nil; hintCardOpen = false
        notesMode = false
        if let st = nextHard, let d = st.elim.first?.digit ?? st.place.first?.digit {
            digitHighlight = d
        }
        selection = []; primary = -1
        setPaused(false)
        save()
    }

    /// Leaves one heart, for testing the end of a run.
    func debugOneHeart() {
        guard var r = run else { return }
        r.hearts = 1
        run = r
        setPaused(false)
        save()
    }
    #endif
}

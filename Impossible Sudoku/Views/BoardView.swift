import SwiftUI

enum CellFocus: Equatable { case none, placed, candidate, dim }

/// Geometry of the "nine paper tiles" board: 3x3 boxes separated by gutters that show the ground.
struct BoardGeometry {
    let side: CGFloat
    let gutter: CGFloat
    let outerRadius: CGFloat
    /// A touch this far outside the board still lands on the nearest cell, so a near miss doesn't count as a background tap.
    static let slop: CGFloat = 8

    var box: CGFloat { (side - 2 * gutter) / 3 }
    var cell: CGFloat { box / 3 }

    func boxOrigin(_ b: Int) -> CGPoint {
        CGPoint(x: CGFloat(b % 3) * (box + gutter), y: CGFloat(b / 3) * (box + gutter))
    }

    func center(_ i: Int) -> CGPoint {
        let r = Sudoku.row[i], c = Sudoku.col[i]
        return CGPoint(x: CGFloat(c / 3) * (box + gutter) + (CGFloat(c % 3) + 0.5) * cell,
                       y: CGFloat(r / 3) * (box + gutter) + (CGFloat(r % 3) + 0.5) * cell)
    }

    /// Touches in a gutter snap to the nearest cell, so drags across boxes never drop out.
    func index(at p: CGPoint) -> Int? {
        func axis(_ v: CGFloat) -> Int? {
            guard v >= -BoardGeometry.slop, v < side + BoardGeometry.slop else { return nil }
            let v = min(max(v, 0), side - 0.01)
            var b = min(2, Int(v / (box + gutter)))
            var within = v - CGFloat(b) * (box + gutter)
            if within >= box {
                if within - box > gutter / 2 && b < 2 { b += 1; within = 0 } else { within = box - 0.01 }
            }
            return b * 3 + min(2, max(0, Int(within / cell)))
        }
        guard let c = axis(p.x), let r = axis(p.y) else { return nil }
        return r * 9 + c
    }

    func tileRect(_ b: Int) -> CGRect {
        let o = boxOrigin(b)
        return CGRect(x: o.x, y: o.y, width: box, height: box)
    }

    func tileShape(_ b: Int) -> UnevenRoundedRectangle {
        let bx = b % 3, by = b / 3, R = outerRadius, r: CGFloat = 3
        return UnevenRoundedRectangle(topLeadingRadius: bx == 0 && by == 0 ? R : r,
                                      bottomLeadingRadius: bx == 0 && by == 2 ? R : r,
                                      bottomTrailingRadius: bx == 2 && by == 2 ? R : r,
                                      topTrailingRadius: bx == 2 && by == 0 ? R : r,
                                      style: .continuous)
    }
}

/// The nine tiles as one shape (fill and mask).
struct TilesShape: Shape {
    let g: BoardGeometry
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for b in 0..<9 { p.addPath(g.tileShape(b).path(in: g.tileRect(b))) }
        return p
    }
}

/// 1pt rules between cells inside each box.
struct HairlinesShape: Shape {
    let g: BoardGeometry
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for b in 0..<9 {
            let o = g.boxOrigin(b)
            for k in 1...2 {
                let x = o.x + CGFloat(k) * g.cell
                p.move(to: CGPoint(x: x, y: o.y)); p.addLine(to: CGPoint(x: x, y: o.y + g.box))
                let y = o.y + CGFloat(k) * g.cell
                p.move(to: CGPoint(x: o.x, y: y)); p.addLine(to: CGPoint(x: o.x + g.box, y: y))
            }
        }
        return p
    }
}

struct BoardView: View {
    @EnvironmentObject var store: GameStore
    let game: GameState
    let side: CGFloat
    let gutter: CGFloat
    let outerRadius: CGFloat
    @State var dragStart: CGPoint? = nil
    @GestureState var dragActive = false
    @Namespace var rotorNS

    private var g: BoardGeometry { BoardGeometry(side: side, gutter: gutter, outerRadius: outerRadius) }

    var body: some View {
        let geo = g
        let focus = store.focusDigit
        let fb = focus > 0 ? Sudoku.bit(focus) : 0
        let multi = store.selection.count > 1
        let p = store.primary
        let hidden = store.paused
        let isRunOver: Bool = { if case .runOver? = store.overlay { return true }; return false }()
        let flash = store.unitFlash
        let pulse = store.digitPulse
        let wrong = store.wrongEntry
        let armed = hidden ? Set<Int>() : Set(store.armedCells)

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous).fill(Palette.boardBed)
                .frame(width: side, height: side)
            TilesShape(g: geo).fill(Palette.paper)

            // Full-bleed layer: peers and completed-unit sweeps.
            ZStack(alignment: .topLeading) {
                ForEach(0..<81, id: \.self) { i in
                    CellBackground(peer: !hidden && isPeerHighlight(i, primary: p, multi: multi),
                                   flashActive: flash?.cells.contains(i) ?? false,
                                   flashToken: flash?.token ?? 0,
                                   flashDelay: flashDelay(i, flash))
                        .frame(width: geo.cell, height: geo.cell)
                        .position(geo.center(i))
                }
            }
            .frame(width: side, height: side, alignment: .topLeading)
            .mask(TilesShape(g: geo))
            .accessibilityHidden(true)

            HairlinesShape(g: geo).stroke(Palette.gridLine, lineWidth: 1).accessibilityHidden(true)

            // Chips and content.
            ForEach(0..<81, id: \.self) { i in
                makeCell(i, cell: geo.cell, focus: focus, fb: fb, hidden: hidden, wrong: wrong, pulse: pulse, armed: armed.contains(i))
                .equatable()
                .frame(width: geo.cell, height: geo.cell)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Row \(Sudoku.row[i] + 1), column \(Sudoku.col[i] + 1)")
                .accessibilityValue(cellValue(i) + (armed.contains(i) ? ". About to fill" : ""))
                .accessibilityAddTraits(store.selection.contains(i) ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(store.notesMode ? "Double-tap to add to or remove from the selection." : "Double-tap to select.")
                .accessibilityAction { store.tapCell(i) }
                .accessibilityActions { digitActions(i, armed: armed.contains(i)) }
                .accessibilityRotorEntry(id: i, in: rotorNS)
                .position(geo.center(i))
            }

            ForEach(store.pops) { pop in
                // Centered over its cell, but held inside the screen whatever its width: a chip in the first or
                // last column may hang over the board's edge by the side margin (8), never more.
                let c = geo.center(pop.cell)
                Color.clear.frame(width: side, height: 22)
                    .overlay(alignment: .leading) {
                        ScoreChip(pop: pop)
                            .alignmentGuide(.leading) { d in -min(max(c.x - d.width / 2, -8), side + 8 - d.width) }
                    }
                    .position(x: side / 2, y: c.y - geo.cell * 0.5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: side, height: side, alignment: .topLeading)
        .blur(radius: hidden ? 6 : 0)
        .saturation(isRunOver ? 0 : 1)
        .brightness(isRunOver ? -0.06 : 0)
        .animation(.easeOut(duration: 0.6), value: isRunOver)
        .compositingGroup()
        .shadow(color: Palette.boardShadow, radius: 18, y: 10)
        .contentShape(Rectangle().inset(by: -BoardGeometry.slop))
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($dragActive) { _, state, _ in state = true }
                .onChanged { v in
                    guard let i = geo.index(at: v.location) else { return }
                    // A new start point means a new touch, even if the last one was cancelled.
                    if dragStart != v.startLocation { dragStart = v.startLocation; store.touchBegan(i) }
                    else { store.touchMoved(i) }
                }
                .onEnded { _ in
                    dragStart = nil
                    store.touchEnded()
                }
        )
        .onChange(of: dragActive) { _, active in
            if !active { dragStart = nil; store.touchEnded() }   // also runs when the system cancels the drag
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sudoku board")
        .accessibilityRotor("Empty cells") {
            ForEach((0..<81).filter { game.vals[$0] == 0 }, id: \.self) { i in
                AccessibilityRotorEntry("Row \(Sudoku.row[i] + 1), column \(Sudoku.col[i] + 1)", id: i, in: rotorNS)
            }
        }
        .accessibilityRotor("Selected cells") {
            ForEach(store.selection.sorted(), id: \.self) { i in
                AccessibilityRotorEntry("Row \(Sudoku.row[i] + 1), column \(Sudoku.col[i] + 1)", id: i, in: rotorNS)
            }
        }
    }

    private func makeCell(_ i: Int, cell: CGFloat, focus: Int, fb: Int, hidden: Bool, wrong: WrongEntry?, pulse: DigitPulse?, armed: Bool) -> CellView {
        let isWrong = wrong?.cell == i
        let wrongDigit: Int? = isWrong ? wrong?.digit : nil
        let wrongToken: Int = wrong?.token ?? 0   // same for every cell, so clearing never re-triggers the shake
        let pulseActive: Bool = pulse?.digits.contains(game.vals[i]) ?? false
        // A cell that filled itself in the last action appears at its own moment in the cascade.
        let fillDelay: Double? = store.fillWave.delays[i]
        let hintKey: Bool = store.hint?.keyCells.contains(i) ?? false
        let hintTarget: Bool = store.hint?.cell == i
        let waveDelay: Double = 0.035 * Double(Sudoku.row[i] + Sudoku.col[i])
        let pulseDelay: Double = 0.02 * Double(i / 9)
        return CellView(size: cell, value: game.vals[i], given: game.isGiven(i), notes: game.notes[i], cross: game.cross[i],
                        focusDigit: focus, focus: focusState(i, focus: focus, fb: fb), selected: store.selection.contains(i),
                        hintKey: hintKey, hintTarget: hintTarget, wrongDigit: wrongDigit, wrongToken: wrongToken,
                        hidden: hidden, waveToken: store.solveToken, waveDelay: waveDelay,
                        pulseActive: pulseActive, pulseToken: pulse?.token ?? 0, pulseDelay: pulseDelay,
                        fillToken: fillDelay == nil ? 0 : store.fillWave.token, fillDelay: fillDelay ?? 0,
                        armed: armed, armToken: armed ? store.armWait.token : 0, armDuration: store.armWait.duration)
    }

    private func flashDelay(_ i: Int, _ f: UnitFlash?) -> Double {
        guard let f else { return 0 }
        let d = max(abs(Sudoku.row[i] - Sudoku.row[f.origin]), abs(Sudoku.col[i] - Sudoku.col[f.origin]))
        return 0.025 * Double(d)
    }

    private func isPeerHighlight(_ i: Int, primary p: Int, multi: Bool) -> Bool {
        guard !multi, p >= 0, i != p, store.selection.contains(p) else { return false }
        return Sudoku.isPeer[p][i]
    }

    private func focusState(_ i: Int, focus: Int, fb: Int) -> CellFocus {
        guard focus > 0, !store.paused else { return .none }
        if game.vals[i] == focus { return .placed }
        if let h = store.hint, h.cell == i || h.keyCells.contains(i) { return .none }   // hint cells never dim
        if game.vals[i] == 0 && game.notes[i] & fb != 0 && game.cross[i] & fb == 0 { return .candidate }
        return store.selection.contains(i) ? .none : .dim
    }

    // MARK: Accessibility

    private func list(_ mask: Int) -> String {
        Sudoku.digitsOf[mask].map(String.init).formatted(.list(type: .and))
    }

    private func cellValue(_ i: Int) -> String {
        if store.paused { return "Hidden" }
        var parts: [String] = []
        let v = game.vals[i]
        if v != 0 {
            parts.append(game.isGiven(i) ? "Given \(v)" : "\(v)")
        } else {
            parts.append("Empty")
            let live = game.notes[i] & ~game.cross[i] & 511, crossed = game.notes[i] & game.cross[i]
            if live != 0 { parts.append("Candidates \(list(live))") }
            if crossed != 0 { parts.append("Crossed out \(list(crossed))") }
        }
        if store.hint?.cell == i { parts.append("Hint target") }
        else if store.hint?.keyCells.contains(i) == true { parts.append("Hint pattern cell") }
        return parts.joined(separator: ". ")
    }

    @ViewBuilder private func digitActions(_ i: Int, armed: Bool) -> some View {
        if armed { Button("Stop auto fill") { store.stopFill(i) } }
        if game.vals[i] == 0 {
            ForEach(1...9, id: \.self) { d in
                Button(actionName(i, d)) { store.accessibilityInput(d, at: i) }
            }
        }
    }

    private func actionName(_ i: Int, _ d: Int) -> String {
        guard store.notesMode else { return "Place \(d)" }
        let b = Sudoku.bit(d)
        if game.notes[i] & b == 0 { return "Add note \(d)" }
        return game.cross[i] & b == 0 ? "Cross out \(d)" : "Remove note \(d)"
    }
}

/// Full-bleed cell layer under the hairlines: peer tint and the gold completed-unit sweep.
struct CellBackground: View, Equatable {
    let peer: Bool
    let flashActive: Bool
    let flashToken: Int
    let flashDelay: Double
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    nonisolated static func == (a: CellBackground, b: CellBackground) -> Bool {
        a.peer == b.peer && a.flashActive == b.flashActive && a.flashToken == b.flashToken && a.flashDelay == b.flashDelay
    }

    var body: some View {
        ZStack {
            if peer { Palette.peer }
            Palette.gold
                .phaseAnimator([0, 1, 2], trigger: flashToken) { v, phase in
                    v.opacity(phase == 1 && flashActive ? 0.38 : 0)
                } animation: { [rm = reduceMotion, flashDelay] phase in
                    phase == 1 ? .easeOut(duration: 0.12).delay(rm ? 0 : flashDelay) : .easeIn(duration: 0.38)
                }
        }
    }
}

struct CellView: View, Equatable {
    let size: CGFloat
    let value: Int
    let given: Bool
    let notes: Int
    let cross: Int
    let focusDigit: Int
    let focus: CellFocus
    let selected: Bool
    let hintKey: Bool
    let hintTarget: Bool
    let wrongDigit: Int?
    let wrongToken: Int
    let hidden: Bool
    let waveToken: Int
    let waveDelay: Double
    let pulseActive: Bool
    let pulseToken: Int
    let pulseDelay: Double
    /// Set when this cell filled itself in the last action: the wave's token, and when in the cascade it appears.
    var fillToken = 0
    var fillDelay: Double = 0
    /// The cell has one note left and is about to fill. The cue runs for `armDuration` each time `armToken` changes.
    var armed = false
    var armToken = 0
    var armDuration: Double = 0

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.legibilityWeight) var legibility

    nonisolated static func == (a: CellView, b: CellView) -> Bool {
        a.size == b.size && a.value == b.value && a.given == b.given && a.notes == b.notes && a.cross == b.cross
            && a.focusDigit == b.focusDigit && a.focus == b.focus && a.selected == b.selected && a.hintKey == b.hintKey
            && a.hintTarget == b.hintTarget && a.wrongDigit == b.wrongDigit && a.wrongToken == b.wrongToken
            && a.hidden == b.hidden && a.waveToken == b.waveToken && a.pulseActive == b.pulseActive && a.pulseToken == b.pulseToken
            && a.fillToken == b.fillToken && a.armed == b.armed && a.armToken == b.armToken
    }

    private var chip: RoundedRectangle { RoundedRectangle(cornerRadius: size * 0.14, style: .continuous) }

    var body: some View {
        ZStack {
            if !hidden {
                if let fill = chipFill {
                    chip.fill(fill).padding(2)
                }
                // About to fill: a tint climbs the cell for as long as the wait lasts. It is the same
                // whether the last note is right or wrong.
                if armed && value == 0 {
                    // A fresh view for every wait, so the tint always starts over from the bottom.
                    // When the cell fills, the tint stays until the digit's own moment in the cascade.
                    ArmWash(token: armToken, duration: armDuration)
                        .id(armToken)
                        .clipShape(chip).padding(2)
                        .transition(.opacity.animation(.easeOut(duration: 0.12).delay(fillDelay)))
                }
                // Filled itself: a short flash of the pencil color under the new digit.
                chip.fill(Palette.pencil).padding(2)
                    .phaseAnimator([0, 1, 2], trigger: fillToken) { v, phase in
                        v.opacity(phase == 1 && fillToken > 0 ? 0.28 : 0)
                    } animation: { [fillDelay] phase in
                        phase == 1 ? .easeOut(duration: 0.10).delay(fillDelay) : .easeIn(duration: 0.40)
                    }
                    .allowsHitTesting(false)
                content
            }
            // Solve celebration: a diagonal coral wave across every cell.
            chip.fill(Palette.focusFill).padding(2)
                .phaseAnimator([0, 1, 2], trigger: waveToken) { v, phase in
                    v.opacity(phase == 1 && waveToken > 0 ? 0.55 : 0)
                } animation: { [rm = reduceMotion, waveDelay] phase in
                    phase == 1 ? .easeOut(duration: 0.12).delay(rm ? 0 : waveDelay) : .easeIn(duration: 0.30)
                }
                .allowsHitTesting(false)
        }
        .overlay { if !hidden { ring } }
        .keyframeAnimator(initialValue: 0.0, trigger: wrongToken) { [rm = reduceMotion, wrongDigit] v, x in
            v.offset(x: rm || wrongDigit == nil ? 0 : x)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(-6, duration: 0.06)
                LinearKeyframe(6, duration: 0.07)
                LinearKeyframe(-4, duration: 0.07)
                LinearKeyframe(4, duration: 0.07)
                LinearKeyframe(0, duration: 0.08)
            }
        }
        .keyframeAnimator(initialValue: 1.0, trigger: pulseToken) { [rm = reduceMotion, pulseActive] v, s in
            v.scaleEffect(pulseActive && !rm ? s : 1)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(1.0, duration: max(0.001, pulseDelay))
                CubicKeyframe(1.12, duration: 0.12)
                SpringKeyframe(1.0, duration: 0.3)
            }
        }
        // A cell that filled itself keeps showing its notes until its turn in the cascade.
        .animation((reduceMotion ? Animation.easeOut(duration: 0.15) : Motion.pop).delay(fillDelay), value: value)
        .animation(.easeOut(duration: 0.15), value: wrongDigit)
        .animation(reduceMotion ? nil : Motion.pop, value: armed)
    }

    private var chipFill: Color? {
        if wrongDigit != nil && value == 0 { return Palette.errorFill }
        if focus == .placed { return Palette.focusFill }
        if selected { return Palette.selectFill }
        if hintTarget { return Palette.hintFill }
        if hintKey { return Palette.hintFill.opacity(0.6) }
        if focus == .candidate { return Palette.candidate }
        return nil
    }

    @ViewBuilder var ring: some View {
        if hintTarget {
            chip.strokeBorder(Palette.hint, lineWidth: 2.5).padding(2)
        } else if hintKey {
            chip.strokeBorder(Palette.hint, style: StrokeStyle(lineWidth: 2, dash: [4, 3])).padding(2)
        } else if selected {
            chip.strokeBorder(Palette.selectRing, lineWidth: 2).padding(2)
        }
    }

    @ViewBuilder var content: some View {
        if value != 0 {
            Text("\(value)")
                .font(.rounded(size * 0.62, given ? .bold : .medium))
                .foregroundStyle(valueColor)
                .opacity(focus == .dim ? 0.7 : 1)
                .offset(y: -size * 0.01)
                .transition(digitTransition)
        } else if let w = wrongDigit {
            Text("\(w)")
                .font(.rounded(size * 0.62, .bold))
                .foregroundStyle(Palette.error)
                .transition(.opacity)
        } else if notes != 0 {
            notesGrid
        }
    }

    /// A digit the player placed grows from the middle of the cell. One that filled itself grows out of
    /// the note it came from, so the eye can tell the two apart by motion alone.
    private var digitTransition: AnyTransition {
        if reduceMotion { return .opacity }
        guard fillToken != 0, value != 0 else { return .scale(scale: 0.4).combined(with: .opacity) }
        let slot = size * 0.8 / 3
        let from = CGSize(width: (CGFloat((value - 1) % 3) - 1) * slot, height: (CGFloat((value - 1) / 3) - 1) * slot)
        return .asymmetric(insertion: .modifier(active: GrowFromNote(t: 0, from: from), identity: GrowFromNote(t: 1, from: from)),
                           removal: .opacity)
    }

    private var valueColor: Color {
        if focus == .placed { return Palette.onFocus }
        return given ? Palette.ink : Palette.pencil
    }

    private var notesGrid: some View {
        let inset = size * 0.10   // keeps corner notes clear of selection and hint rings
        let slot = (size - 2 * inset) / 3
        let bold = legibility == .bold
        return ZStack(alignment: .topLeading) {
            ForEach(1...9, id: \.self) { d in
                if notes & Sudoku.bit(d) != 0 {
                    note(d, slot: slot, bold: bold)
                        .frame(width: slot, height: slot)
                        .position(x: inset + (CGFloat((d - 1) % 3) + 0.5) * slot,
                                  y: inset + (CGFloat((d - 1) / 3) + 0.5) * slot)
                }
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder private func note(_ d: Int, slot: CGFloat, bold: Bool) -> some View {
        let b = Sudoku.bit(d)
        let isFocus = d == focusDigit
        let fontSize = size * (bold || size < 36 ? 0.30 : 0.28)
        if cross & b != 0 {
            // A ruled-out note sits behind the live ones, but stays readable: with auto-fill,
            // which notes are crossed out decides when the cell fills. It comes forward when its digit is in focus.
            let fade: Double = isFocus ? 0.7 : (focus == .dim ? 0.5 : 0.6)
            Text("\(d)")
                .font(.rounded(fontSize, bold ? .semibold : .medium)).monospacedDigit()
                .foregroundStyle(Palette.note)
                .opacity(fade)
                .frame(width: slot, height: slot)
                .overlay(
                    Slash()
                        .stroke(Palette.slash.opacity(isFocus ? 0.9 : (focus == .dim ? 0.65 : 0.8)),
                                style: StrokeStyle(lineWidth: max(1.25, size * 0.04), lineCap: .round))
                        .padding(slot * 0.12)
                )
        } else if armed {
            // The one note left, about to become the digit.
            Text("\(d)")
                .font(.rounded(fontSize, .bold)).monospacedDigit()
                .foregroundStyle(Palette.pencil)
                .scaleEffect(reduceMotion ? 1 : 1.4)
        } else if isFocus {
            Text("\(d)")
                .font(.rounded(size * 0.23, .bold)).monospacedDigit()
                .foregroundStyle(Palette.onBadge)
                .frame(width: size * 0.27, height: size * 0.27)
                .background(Palette.badge, in: RoundedRectangle(cornerRadius: size * 0.075, style: .continuous))
        } else {
            Text("\(d)")
                .font(.rounded(fontSize, bold ? .semibold : .medium)).monospacedDigit()
                .foregroundStyle(Palette.note)
                .opacity(focus == .dim ? 0.9 : 1)
        }
    }
}

/// The cue on a cell that is about to fill itself: a tint that rises from the bottom edge over the wait.
struct ArmWash: View {
    let token: Int
    let duration: Double
    @State private var level: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var scheme
    @Environment(\.colorSchemeContrast) var contrast

    private var strength: Double {
        let more = contrast == .increased
        return scheme == .dark ? (more ? 0.36 : 0.26) : (more ? 0.30 : 0.18)
    }

    var body: some View {
        Rectangle().fill(Palette.pencil.opacity(strength))
            .scaleEffect(x: 1, y: level, anchor: .bottom)
            .onAppear { rise() }
            .onChange(of: token) { _, _ in rise() }
            .allowsHitTesting(false)
    }

    private func rise() {
        guard !reduceMotion, duration > 0 else { level = 1; return }
        level = 0
        withAnimation(.linear(duration: duration)) { level = 1 }
    }
}

/// Insertion of a digit that filled itself: it starts small in its note's slot and grows to fill the cell.
struct GrowFromNote: ViewModifier {
    let t: CGFloat
    let from: CGSize
    func body(content: Content) -> some View {
        content
            .scaleEffect(0.45 + 0.55 * t)
            .offset(x: from.width * (1 - t), y: from.height * (1 - t))
            .opacity(Double(0.2 + 0.8 * t))
    }
}

/// A shallow strike from lower left to upper right. Flatter than a true diagonal, so it crosses
/// the stems of 1, 4 and 7 instead of running along them.
struct Slash: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY - rect.height * 0.22))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.22))
        return p
    }
}

/// Floating score feedback: "+480 ×3", "−250", "−300", or the total of a cascade with its cell count.
struct ScoreChip: View {
    let pop: ScorePop
    @State var shown = false
    @State var go = false
    @State var popped = false
    @State var fade = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    private var fill: Color {
        switch pop.kind {
        case .points: Palette.badge
        case .penalty: Palette.chipLoss
        case .hint: Palette.chipHint
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(pop.text)
            if let detail = pop.detail {
                Text("· \(detail)").opacity(0.85)
            }
            if pop.kind == .points && pop.combo > 1 {
                // The multiplier on its own gold pill: it is the reason to play fast, so it has to be readable.
                Text("×\(pop.combo)")
                    .foregroundStyle(Palette.goldInk)
                    .padding(.horizontal, 4)
                    .background(Palette.gold, in: Capsule())
            }
        }
        .font(.rounded(13, .heavy)).monospacedDigit()
        .foregroundStyle(pop.kind == .points ? Palette.onBadge : Palette.onChip)
        .padding(.leading, 7)
        .padding(.trailing, pop.kind == .points && pop.combo > 1 ? 4 : 7)
        .frame(height: 22)
        .background(fill, in: Capsule())
        .fixedSize()
        .scaleEffect(popped || reduceMotion ? 1 : 0.6)
        .offset(y: go && !reduceMotion ? -28 : 0)
        .opacity(shown && !fade ? 1 : 0)
        .allowsHitTesting(false)
        .onAppear {
            // Pop to full size first, drift up, and only then fade. A charge holds longer than points, so it gets read.
            // A chip for a cell later in a cascade waits for that cell.
            let d = pop.delay
            withAnimation(.linear(duration: 0.01).delay(d)) { shown = true }
            withAnimation(Motion.pop.delay(d)) { popped = true }
            withAnimation(.easeOut(duration: 0.85).delay(d)) { go = true }
            withAnimation(.easeIn(duration: 0.4).delay(d + max(0.3, pop.life - 0.45))) { fade = true }
        }
    }
}

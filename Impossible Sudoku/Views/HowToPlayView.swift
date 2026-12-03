import SwiftUI

/// Five short cards, each with a small live demo drawn with the real board cells.
struct HowToPlayView: View {
    @EnvironmentObject var store: GameStore
    @Environment(\.dismiss) var dismiss
    @AppStorage(SettingsKey.seenHowTo) var seenHowTo = false
    @State var page = 0

    private let pages: [(title: String, body: String)] = [
        ("Right scores, wrong costs a heart", "Every digit is checked as you place it. A right one scores, and the next one within 20 seconds grows your combo, up to ×5. A wrong one is rejected and costs a heart. You have 3 hearts per run."),
        ("Notes", "Turn on Notes, then tap or drag across cells. A digit you press goes into all of them. Auto notes writes every possible digit into every empty cell."),
        ("Cross out, and cells fill themselves", "In Notes, press a digit that's already noted to cross it out. Press it again to remove it. When a cell has one note left and you have ruled out every other possible digit, it fills itself and scores. If that last note is wrong, it costs a heart."),
        ("Spot a digit", "Tap a number on the board, or press a key with no cell selected. Every copy lights up, and so does every cell that still notes it. If a row, column or box has one lit cell, the number goes there. Tap again to turn the light off."),
        ("Scoring", ""),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { finish() } label: {
                    // The frame sits inside the label so the whole 44 pt square takes the tap.
                    Text(store.pendingTierAfterHowTo == nil ? "Close" : "Skip")
                        .font(Typo.headline)
                        .foregroundStyle(Palette.onGround2)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(page < pages.count - 1 ? 1 : 0)
                .disabled(page >= pages.count - 1)
                .accessibilityHidden(page >= pages.count - 1)
            }
            .padding(.horizontal, 16)

            TabView(selection: $page) {
                ForEach(0..<pages.count, id: \.self) { k in
                    GeometryReader { pageGeo in
                    ScrollView {
                        pageContent(k, wide: k < 4 && pageGeo.size.width > pageGeo.size.height * 1.25 && pageGeo.size.width >= 600,
                                    big: pageGeo.size.width >= 700 && pageGeo.size.height >= 800)
                            .padding(.horizontal, 28)
                            .padding(.top, 24)
                            .padding(.bottom, 44)   // clear of the page dots, also when the text is long enough to scroll
                            .frame(maxWidth: .infinity, minHeight: pageGeo.size.height - 40)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // A long page fades out where it runs under the page dots instead of colliding with them.
                    .mask(VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                    })
                    }
                    .tag(k)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .interactive))

            PrimaryButton(title: page < pages.count - 1 ? "Next" : (store.pendingTierAfterHowTo == nil ? "Done" : "Let's play")) {
                if page < pages.count - 1 { withAnimation(Motion.settle) { page += 1 } } else { finish() }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: 520)
        }
        .background(Palette.groundGradient.ignoresSafeArea())
    }

    /// One tutorial page. Wide, short screens (iPhone Duo inner display in landscape)
    /// put the demo board beside the text instead of above it.
    @ViewBuilder
    private func pageContent(_ k: Int, wide: Bool, big: Bool) -> some View {
        if wide {
            HStack(spacing: 40) {
                DemoBoard(kind: k).frame(width: 230, height: 230)
                VStack(alignment: .leading, spacing: 14) {
                    Text(pages[k].title).font(Typo.title).foregroundStyle(Palette.onGround)
                        .accessibilityAddTraits(.isHeader)
                    Text(pages[k].body).font(Typo.body).foregroundStyle(Palette.onGround2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 360, alignment: .leading)
            }
            .frame(maxWidth: 680)
        } else {
            VStack(spacing: 20) {
                if k < 4 {
                    DemoBoard(kind: k)
                        .scaleEffect(big ? 1.4 : 1)
                        .frame(height: big ? 350 : 250)
                }
                Text(pages[k].title).font(Typo.title).foregroundStyle(Palette.onGround)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if k < 4 {
                    Text(pages[k].body).font(Typo.body).foregroundStyle(Palette.onGround2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScoringList()
                }
            }
            .frame(maxWidth: 520)
        }
    }

    private func finish() {
        seenHowTo = true
        // Whoever has read these pages has met Auto fill, so the one-time note about it is not needed.
        UserDefaults.standard.set(true, forKey: SettingsKey.autoFillIntroSeen)
        dismiss()
        if let t = store.pendingTierAfterHowTo {
            // Cleared only when the run starts, so the buttons keep their labels while this screen slides away.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                store.pendingTierAfterHowTo = nil
                withAnimation(Motion.settle) { store.startRun(t) }
            }
        }
    }
}

private struct ScoringList: View {
    /// The rules as the game applies them, built from the same numbers the game uses.
    private var rules: [(String, String)] {
        let wrong = Rules.costsScale
            ? "A wrong digit, placed or filled from your notes, costs a heart and points, more on harder puzzles."
            : "A wrong digit, placed or filled from your notes, costs a heart and \(Rules.mistakeCost) points."
        let debt = Rules.scoreFloor ? "" : " Your score can drop below zero."
        let more = Rules.revealDoubles ? "costs more, doubles each time and scores nothing." : "costs more and scores nothing."
        let hint = Rules.costsScale
            ? "A hint costs the price on its button. Revealing a digit " + more
            : "A hint costs \(Rules.hintCost) points. Revealing a digit costs \(Rules.revealCost) more and scores nothing."
        let forfeit = Rules.hintForfeitsTimeBonus ? " A puzzle solved with a hint earns no time bonus." : ""
        return [
            ("star.fill", "A right digit scores 100 times the puzzle's multiplier times your combo. The multiplier is the rating minus 3. A cell that fills itself scores the same."),
            ("timer", "Each right digit within 20 seconds of the last one grows the combo, up to ×5. A longer wait, a hint or a wrong digit resets it."),
            ("heart.fill", wrong + " Lose all 3 hearts and the run ends." + debt),
            ("sparkles", "Solve with no wrong digits to win a heart back. Use no hints either for the clean bonus."),
            ("stopwatch.fill", "Every minute under par earns a time bonus. Par starts at 15 minutes for a 4.0."),
            ("lightbulb.fill", hint + forfeit),
        ]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rules, id: \.1) { r in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: r.0).foregroundStyle(r.0 == "heart.fill" ? Palette.accent : Palette.gold).frame(width: 24)
                    Text(r.1).font(Typo.body).foregroundStyle(Palette.onGround2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 4)
    }
}

/// A 3x3 board of real cells that loops through a short demo.
private struct DemoBoard: View {
    let kind: Int
    @State var step = 0
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    let cell: CGFloat = 64

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.paper)
                Path { p in
                    for k in 1...2 {
                        p.move(to: CGPoint(x: CGFloat(k) * cell, y: 0)); p.addLine(to: CGPoint(x: CGFloat(k) * cell, y: 3 * cell))
                        p.move(to: CGPoint(x: 0, y: CGFloat(k) * cell)); p.addLine(to: CGPoint(x: 3 * cell, y: CGFloat(k) * cell))
                    }
                }
                .stroke(Palette.gridLine, lineWidth: 1)
                ForEach(0..<9, id: \.self) { i in
                    demoCell(i)
                        .frame(width: cell, height: cell)
                        .position(x: (CGFloat(i % 3) + 0.5) * cell, y: (CGFloat(i / 3) + 0.5) * cell)
                }
            }
            .frame(width: 3 * cell, height: 3 * cell)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            // Palettes that rule their boxes in ink give the card an ink edge. Clear in the others.
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.boardBed, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            if kind == 0 {
                ComboRing(combo: step >= 2 ? 2 : 1, fraction: step >= 1 ? (step >= 2 ? 0.95 : 0.7) : 0, diameter: 44)
            }
        }
        .accessibilityHidden(true)
        .task {
            if reduceMotion { step = 2; return }
            while !Task.isCancelled {
                for s in 0...3 {
                    withAnimation(Motion.pop) { step = s }
                    try? await Task.sleep(for: .milliseconds(900))
                }
            }
        }
    }

    // Demo states per card.
    @ViewBuilder private func demoCell(_ i: Int) -> some View {
        switch kind {
        case 0:
            let vals = [5, 0, 0, 0, 7, 0, 0, 0, 3]
            let placed = (step >= 1 && i == 1 ? 9 : 0) + (step >= 2 && i == 5 ? 2 : 0)
            CellView(size: cell, value: vals[i] != 0 ? vals[i] : placed, given: vals[i] != 0,
                     notes: 0, cross: 0, focusDigit: 0, focus: .none,
                     selected: (step == 0 && i == 1) || (step == 1 && i == 5), hintKey: false, hintTarget: false,
                     wrongDigit: nil, wrongToken: 0, hidden: false, waveToken: 0, waveDelay: 0,
                     pulseActive: false, pulseToken: 0, pulseDelay: 0)
        case 1:
            // Three cells are picked one after the other, then one key puts a 5 in all of them.
            let sel: Set<Int> = step == 0 ? [] : step == 1 ? [0, 1] : [0, 1, 2]
            let noted = step >= 3 && [0, 1, 2].contains(i)
            CellView(size: cell, value: i == 4 ? 6 : 0, given: true,
                     notes: noted ? Sudoku.bit(5) : 0, cross: 0, focusDigit: 0, focus: .none,
                     selected: sel.contains(i) || (step >= 3 && [0, 1, 2].contains(i)), hintKey: false, hintTarget: false,
                     wrongDigit: nil, wrongToken: 0, hidden: false, waveToken: 0, waveDelay: 0,
                     pulseActive: false, pulseToken: 0, pulseDelay: 0)
        case 2:
            // A 2 is crossed out of three cells. The one that is left with a single note shows the cue, then fills itself.
            let picked = [1, 2, 5].contains(i)
            let wide = Sudoku.bit(2) | Sudoku.bit(5) | Sudoku.bit(7), narrow = Sudoku.bit(2) | Sudoku.bit(7)
            let filled = step == 3 && i == 1
            let givens = [3, 0, 0, 0, 1, 0, 0, 0, 9]
            let value: Int = givens[i] != 0 ? givens[i] : (filled ? 7 : 0)
            // Once the 7 is placed, its box mates lose their 7, as on the real board.
            let own: Int = i == 1 ? narrow : (step == 3 ? wide & ~Sudoku.bit(7) : wide)
            let notes: Int = picked && !filled ? own : 0
            let cross: Int = picked && step >= 1 && !filled ? Sudoku.bit(2) : 0
            let arming = step == 2 && i == 1
            CellView(size: cell, value: value, given: !picked, notes: notes, cross: cross, focusDigit: 0, focus: .none,
                     selected: picked && step < 2, hintKey: false, hintTarget: false,
                     wrongDigit: nil, wrongToken: 0, hidden: false, waveToken: 0, waveDelay: 0,
                     pulseActive: false, pulseToken: 0, pulseDelay: 0,
                     fillToken: filled ? 1 : 0, fillDelay: 0, armed: arming, armToken: arming ? 1 : 0, armDuration: 0.8)
                .equatable()
        default:
            let vals = [0, 0, 0, 0, 7, 0, 0, 0, 5]
            let b = Sudoku.bit
            let notes = [b(5) | b(9), b(2) | b(5), b(3), b(3) | b(5), 0, b(2) | b(9), b(1) | b(5), b(2) | b(3), 0]
            let cross = i == 6 ? b(5) : 0
            let on = step >= 1
            let f: CellFocus = !on ? .none
                : vals[i] == 5 ? .placed
                : (vals[i] == 0 && notes[i] & b(5) != 0 && cross & b(5) == 0 ? .candidate : .dim)
            CellView(size: cell, value: vals[i], given: true, notes: notes[i], cross: cross,
                     focusDigit: on ? 5 : 0, focus: f,
                     selected: false, hintKey: false, hintTarget: false,
                     wrongDigit: nil, wrongToken: 0, hidden: false, waveToken: 0, waveDelay: 0,
                     pulseActive: false, pulseToken: 0, pulseDelay: 0)
        }
    }
}

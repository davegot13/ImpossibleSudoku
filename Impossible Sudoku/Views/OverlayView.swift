import SwiftUI

struct OverlayView: View {
    @EnvironmentObject var store: GameStore
    let overlay: Overlay
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.horizontalSizeClass) var hSize
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AccessibilityFocusState var titleFocused: Bool
    @State var shown = false

    private var scrimOpacity: Double {
        if reduceTransparency { return 0.92 }
        if case .paused = overlay { return 0.78 }
        return 0.55
    }

    var body: some View {
        GeometryReader { geo in
            overlayBody(fold: Fold.region(in: geo), size: geo.size)
        }
    }

    /// On a partly open iPhone Duo the card moves to one half so it never sits across the fold:
    /// the right half like a book, the flat lower half like a laptop.
    private func overlayBody(fold: CGRect?, size: CGSize) -> some View {
        let isPad = hSize == .regular
        let vertical = fold.map { $0.height >= $0.width } ?? false
        // The tallest the card may be: the flat half when partly open like a laptop.
        let maxCardH: CGFloat = {
            guard let f = fold, !vertical else { return .infinity }
            return max(200, size.height - f.maxY - 16)
        }()
        return ZStack(alignment: isPad ? .center : .bottom) {
            Palette.scrim.opacity(scrimOpacity)
                .ignoresSafeArea()
                .accessibilityHidden(true)
                .onTapGesture { if case .paused = overlay { store.setPaused(false) } }

            CapHeight(maxHeight: maxCardH) {
                ViewThatFits(in: .vertical) {
                    card(isPad)
                    ScrollView { card(isPad) }
                }
            }
            .frame(maxWidth: 440)
            .background {
                if isPad {
                    RoundedRectangle(cornerRadius: Metrics.sheetRadius, style: .continuous).fill(Palette.paper)
                } else {
                    UnevenRoundedRectangle(topLeadingRadius: Metrics.sheetRadius, topTrailingRadius: Metrics.sheetRadius, style: .continuous)
                        .fill(Palette.paper)
                        .ignoresSafeArea(edges: [.bottom, .horizontal])
                }
            }
            .compositingGroup()   // one shadow for the sheet, not one per label on it
            .shadow(color: .black.opacity(0.35), radius: 32, y: 16)
            .padding(.horizontal, isPad ? 24 : 0)
            .offset(y: shown ? 0 : 40)
            .opacity(shown ? 1 : 0)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { escapeAction() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isPad ? .center : .bottom)
            .padding(.leading, vertical ? (fold?.maxX ?? 0) : 0)
            .padding(.top, !vertical ? (fold?.maxY ?? 0) : 0)

            if case .runOver(let r) = overlay, r.newBest {
                // Timed to land with the New best badge, not before anything says why.
                ConfettiView(delay: 1.5).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Palette.ink)
        .onAppear {
            // Rebuilt behind Settings by a palette pick: already in place, no second entrance, no focus grab.
            if store.showSettings { shown = true; return }
            withAnimation(Motion.pick(Motion.sheet, reduceMotion)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { titleFocused = true }
        }
    }

    private func card(_ isPad: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(.horizontal, 24)
        .padding(.top, 26)
        .padding(.bottom, isPad ? 24 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func escapeAction() {
        switch overlay {
        case .paused: store.setPaused(false)
        case .solved: store.nextPuzzle()
        case .runOver: store.closeOverlayToHome()
        }
    }

    @ViewBuilder var content: some View {
        switch overlay {
        case .paused: PauseContent(titleFocused: $titleFocused)
        case .solved(let s): SolvedContent(s: s, titleFocused: $titleFocused)
        case .runOver(let r): RunOverContent(r: r, titleFocused: $titleFocused)
        }
    }
}

// MARK: - Shared pieces

struct PrimaryButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typo.headline)
                .foregroundStyle(Palette.onAction)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Palette.action, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ToolPressStyle())
        .keyboardShortcut(.defaultAction)
    }
}

struct SecondaryButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typo.headline)
                .foregroundStyle(Palette.ink2)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Badge: View {
    let text: String
    let symbol: String
    let fill: Color
    let ink: Color
    var body: some View {
        Label(text, systemImage: symbol)
            .font(Typo.footnote.weight(.bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(fill, in: Capsule())
    }
}

struct SummaryRow: View {
    let label: String
    let value: String
    var caption: String? = nil
    var valueColor: Color = Palette.ink
    /// A subtotal, set a step heavier than the rows it adds up.
    var strong = false
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(strong ? Typo.headline : Typo.body)
                if let caption { Text(caption).font(Typo.footnote).foregroundStyle(Palette.ink2) }
            }
            Spacer()
            Text(value).font(Typo.headline).monospacedDigit().foregroundStyle(valueColor)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pause

struct PauseContent: View {
    @EnvironmentObject var store: GameStore
    var titleFocused: AccessibilityFocusState<Bool>.Binding
    @State var confirmEnd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Paused").font(Typo.title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(titleFocused)
            if let r = store.run {
                Text("\(r.tier.name) · Puzzle \(r.solved + 1) · \(r.score.formatted()) points · \(formatTime(store.clock.elapsed))")
                    .font(Typo.callout).foregroundStyle(Palette.ink2)
                    .padding(.top, 4)
            }
            Color.clear.frame(height: 20)

            PrimaryButton(title: "Resume") { store.setPaused(false) }

            VStack(spacing: 0) {
                MenuRow(title: "How to play", symbol: "questionmark.circle") { store.showHowTo = true }
                Divider()
                MenuRow(title: "Settings", symbol: "gearshape") { store.showSettings = true }
                Divider()
                MenuRow(title: "Home", symbol: "house") { store.closeOverlayToHome() }
                Divider()
                MenuRow(title: "End run", symbol: "flag.checkered", destructive: true) { confirmEnd = true }
            }
            .padding(.top, 12)

            #if DEBUG
            HStack(spacing: 8) {
                Button("Debug: fill all but one") { store.debugFillAllButOne() }
                Button("Debug: 1 heart") { store.debugOneHeart() }
                Button("Debug: showcase") { store.debugShowcase() }
                Button("Debug: theme") {
                    let cur = UserDefaults.standard.integer(forKey: SettingsKey.appearance)
                    UserDefaults.standard.set((cur + 1) % 3, forKey: SettingsKey.appearance)
                }
                Button("Debug: palette") {
                    let ids = PaletteDef.all.map(\.id)
                    let k = ids.firstIndex(of: Palette.current.id) ?? 0
                    UserDefaults.standard.set(ids[(k + 1) % ids.count], forKey: SettingsKey.palette)
                }
            }
            .font(Typo.footnote)
            .padding(.top, 10)
            #endif
        }
        .alert("End this run?", isPresented: $confirmEnd) {
            Button("End run", role: .destructive) { store.endRun() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(endRunMessage(store.run))
        }
    }
}

/// What ending a run costs, in the confirmation.
func endRunMessage(_ run: RunState?) -> String {
    guard let r = run, r.score > 0 else { return "This puzzle and your hearts are lost." }
    return "This puzzle and your hearts are lost. Your \(r.score.formatted()) points still count toward your best."
}

struct MenuRow: View {
    let title: String
    let symbol: String
    var destructive = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24)
                Text(title)
                Spacer()
                if !destructive { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink2) }
            }
            .font(Typo.body)
            .foregroundStyle(destructive ? Palette.error : Palette.ink)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Solved

struct SolvedContent: View {
    @EnvironmentObject var store: GameStore
    let s: SolvedSummary
    var titleFocused: AccessibilityFocusState<Bool>.Binding
    @State var revealed = 0
    @State var total: Int
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    init(s: SolvedSummary, titleFocused: AccessibilityFocusState<Bool>.Binding) {
        self.s = s
        self.titleFocused = titleFocused
        // The count starts from the run score before this puzzle, the number the caption under "This puzzle" names.
        _total = State(initialValue: s.runScore - (s.points + s.timeBonus + (s.cleanBonus ?? 0) - s.penalties))
    }

    private var underPar: Bool { s.elapsed <= s.par }

    private func signed(_ n: Int) -> String { n < 0 ? "−\(abs(n).formatted())" : "+\(n.formatted())" }

    /// Everything this puzzle added to the run: digits, bonuses and penalties.
    private var puzzleNet: Int { s.points + s.timeBonus + (s.cleanBonus ?? 0) - s.penalties }
    /// The run score before this puzzle began. `previousRunScore` can't be used here:
    /// it is taken at the last digit, so it already holds this puzzle's digits and penalties.
    private var earlierScore: Int { s.runScore - puzzleNet }
    private var earlierText: String { earlierScore < 0 ? "−\(abs(earlierScore).formatted())" : earlierScore.formatted() }

    private var penaltyCaption: String {
        var parts: [String] = []
        if s.mistakes > 0 { parts.append(s.mistakes == 1 ? "1 mistake" : "\(s.mistakes) mistakes") }
        if s.hints > 0 { parts.append(s.hints == 1 ? "1 hint" : "\(s.hints) hints") }
        if s.reveals > 0 { parts.append(s.reveals == 1 ? "1 reveal" : "\(s.reveals) reveals") }
        // The clean bonus can only be missed when there is a penalty, so it is said here, once.
        return (parts + ["no clean bonus"]).joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Puzzle \(s.puzzleNumber) solved").eyebrowStyle(Palette.accentText)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(titleFocused)
            Text(formatTime(s.elapsed))
                .font(Typo.scoreHero)
                .padding(.top, 2)
                .accessibilityLabel("Time \(formatTime(s.elapsed))")

            // Elapsed against par.
            HStack(spacing: 10) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.paper2)
                        Capsule().fill(underPar ? Palette.hint : Palette.accent)
                            .frame(width: g.size.width * min(1, s.elapsed / max(1, s.par)))
                    }
                }
                .frame(height: 6)
                Text(underPar ? "par \(formatTime(s.par))" : "over par \(formatTime(s.par))").font(Typo.footnote).foregroundStyle(Palette.ink2).monospacedDigit()
            }
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(underPar ? "Under par of \(formatTime(s.par))" : "Over par of \(formatTime(s.par))")

            // Technique, rating and earned badges.
            FlowRow {
                Badge(text: techDisplayName(s.tech), symbol: "puzzlepiece.extension.fill", fill: Palette.paper2, ink: Palette.ink)
                Badge(text: String(format: "%.1f", s.rating), symbol: "flame.fill", fill: Palette.gold, ink: Palette.goldInk)
                if s.fastestPB { Badge(text: "Fastest", symbol: "stopwatch.fill", fill: Palette.gold, ink: Palette.goldInk) }
                if s.cleanBonus != nil { Badge(text: "Clean", symbol: "sparkles", fill: Palette.hintFill, ink: Palette.hint) }
                if s.heartRestored { Badge(text: "Heart back", symbol: "heart.fill", fill: Palette.candidate, ink: Palette.accentText) }
            }
            .padding(.top, 14)
            .padding(.bottom, 10)

            VStack(spacing: 0) {
                // Only rows that moved the score. A bonus that was missed is said by the par bar and the penalty line.
                row(0) { SummaryRow(label: "Digits and combos", value: "+\(s.points.formatted())") }
                if s.timeBonus > 0 {
                    row(1) { SummaryRow(label: "Time bonus", value: "+\(s.timeBonus.formatted())") }
                } else if s.timeBonusForfeit {
                    row(1) { SummaryRow(label: "Time bonus", value: "+0", caption: "Not earned with a hint") }
                }
                if let c = s.cleanBonus {
                    row(2) { SummaryRow(label: "Clean bonus", value: "+\(c.formatted())") }
                }
                if s.penalties > 0 {
                    row(3) { SummaryRow(label: "Penalties", value: "−\(s.penalties.formatted())", caption: penaltyCaption, valueColor: Palette.error) }
                }
                Divider().padding(.vertical, 4)
                // From the second puzzle on, say what the rows above add up to, as a subtotal under the rule.
                if s.puzzleNumber > 1 {
                    row(4) {
                        SummaryRow(label: "This puzzle", value: signed(puzzleNet),
                                   caption: "Added to \(earlierText) from earlier puzzles", strong: true)
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("Run score").font(Typo.title2)
                    Spacer()
                    Text(total, format: .number)
                        .font(Typo.title2).monospacedDigit()
                        .contentTransition(.numericText(value: Double(total)))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Run score \(s.runScore.formatted())")
                // The best finished run in this tier: a target for the next puzzle.
                if s.bestRun > 0 {
                    Group {
                        if s.runScore > s.bestRun {
                            Badge(text: "Past your best run", symbol: "crown.fill", fill: Palette.gold, ink: Palette.goldInk)
                        } else if s.runScore == s.bestRun {
                            Text("Level with your best run.").font(Typo.footnote).foregroundStyle(Palette.ink2)
                        } else {
                            Text("Best run \(s.bestRun.formatted()). \((s.bestRun - s.runScore).formatted()) to go.")
                                .font(Typo.footnote).foregroundStyle(Palette.ink2).monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 4)
                }
            }

            PrimaryButton(title: "Next puzzle") { store.nextPuzzle() }
                .padding(.top, 18)
            if Edition.isClip {
                SecondaryButton(title: "Get the full app") { store.showFullApp = true }
                    .padding(.top, 4)
            }
            SecondaryButton(title: "Home") { store.closeOverlayToHome() }
                .padding(.top, 4)
        }
        .task {
            if reduceMotion { revealed = 5; total = s.runScore; return }
            for k in 1...5 {
                try? await Task.sleep(for: .milliseconds(110))
                withAnimation(Motion.count) { revealed = k }
            }
            withAnimation(.easeOut(duration: 0.6)) { total = s.runScore }
        }
    }

    @ViewBuilder private func row<V: View>(_ k: Int, @ViewBuilder _ v: () -> V) -> some View {
        v()
            .opacity(revealed > k ? 1 : 0)
            .offset(y: revealed > k ? 0 : 6)
    }
}

/// Offers its child at most `maxHeight`, so a ViewThatFits inside can fall back to scrolling.
struct CapHeight: Layout {
    var maxHeight: CGFloat
    private func capped(_ p: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: p.width, height: p.height.map { min($0, maxHeight) } ?? (maxHeight.isFinite ? maxHeight : nil))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(capped(proposal)) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// Wraps badges onto multiple lines.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Run over

struct RunOverContent: View {
    @EnvironmentObject var store: GameStore
    let r: RunOverSummary
    var titleFocused: AccessibilityFocusState<Bool>.Binding
    @State var total = 0
    @State var badgeIn = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// How the run ended, in one or two sentences, and the digit that ended it.
    private var story: String {
        guard r.outOfHearts else { return "You ended this \(r.tier.name) run. Final score:" }
        var t = r.byAutoFill ? "A cell filled itself from a wrong note and took your last heart." : "A wrong digit took your last heart."
        if let w = r.lastWrong {
            let place = "row \(Sudoku.row[w.cell] + 1), column \(Sudoku.col[w.cell] + 1)"
            t = (r.byAutoFill ? "A \(w.digit) filled itself from your notes in \(place)" : "You placed \(w.digit) in \(place)")
                + " and it took your last heart. It was \(w.answer)."
        }
        return t + " Final \(r.tier.name) score:"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A record leads with the record. The hearts are in the sentence under it.
            Group {
                if r.newBest { Text("New best").eyebrowStyle(Palette.accentText) }
                else { Text(r.outOfHearts ? "Out of hearts" : "Run ended").eyebrowStyle(Palette.error) }
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(titleFocused)
            Text(story)
                .font(Typo.footnote).foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            Text(total, format: .number)
                .font(Typo.scoreHero)
                .contentTransition(.numericText(value: Double(total)))
                .padding(.top, 4)
                .accessibilityLabel("Final score \(r.score.formatted())")
            Group {
                if r.newBest {
                    Badge(text: r.previousBest > 0 ? "\((r.score - r.previousBest).formatted()) past your best" : "First score on the board",
                          symbol: "crown.fill", fill: Palette.gold, ink: Palette.goldInk)
                        .scaleEffect(badgeIn ? 1 : 0.6)
                        .opacity(badgeIn ? 1 : 0)
                } else if r.score <= 0 {
                    Text("A run needs a score above zero to count as a best.").font(Typo.footnote).foregroundStyle(Palette.ink2)
                } else if r.previousBest > r.score {
                    Text("\((r.previousBest - r.score).formatted()) short of your best.").font(Typo.footnote).foregroundStyle(Palette.ink2)
                }
            }
            .padding(.top, 6)

            HStack(spacing: 8) {
                StatTile(value: "\(r.solved)", label: "Solved")
                if r.bestChain > 1 { StatTile(value: "\(r.bestChain)", label: "Longest chain") }
                else { StatTile(value: "×\(r.bestCombo)", label: "Best combo") }
                if r.previousBest > 0 {
                    StatTile(value: r.previousBest.formatted(), label: r.newBest ? "Previous best" : "Best")
                } else {
                    StatTile(value: String(format: "%.1f", r.rating), label: "Puzzle rating")
                }
            }
            .padding(.top, 18)

            PrimaryButton(title: "New run") { store.startRun(r.tier) }
                .padding(.top, 20)
            if Edition.isClip {
                SecondaryButton(title: "Get the full app") { store.showFullApp = true }
                    .padding(.top, 4)
            }
            SecondaryButton(title: "Home") { store.closeOverlayToHome() }
                .padding(.top, 4)
        }
        .task {
            if reduceMotion { total = r.score; badgeIn = true; return }
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.easeOut(duration: 1.2)) { total = r.score }
            try? await Task.sleep(for: .milliseconds(1250))
            withAnimation(Motion.pop) { badgeIn = true }
        }
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(Typo.headline).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(Typo.footnote).foregroundStyle(Palette.ink2).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .padding(.horizontal, 6)
        .background(Palette.paper2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Falling paper squares, only for a new best.
struct ConfettiView: View {
    private struct Piece {
        let x: Double, delay: Double, speed: Double, spin: Double, size: Double, drift: Double, color: Color
    }
    private let pieces: [Piece] = (0..<44).map { _ in
        Piece(x: .random(in: 0...1), delay: .random(in: 0...0.5), speed: .random(in: 0.7...1.2),
              spin: .random(in: -4...4), size: .random(in: 6...10), drift: .random(in: -30...30),
              color: [Palette.accent, Palette.gold, Palette.markTile, Palette.hint].randomElement()!)
    }
    /// Seconds to hold back, so the confetti lands with whatever it celebrates.
    var delay: Double = 0
    @State var start = Date()
    @State var done = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        if !reduceMotion && !done {
            TimelineView(.animation) { tl in
                let t = tl.date.timeIntervalSince(start) - delay
                Canvas { ctx, size in
                    for p in pieces {
                        let lt = t - p.delay
                        guard lt > 0, lt < 2.4 else { continue }
                        let y = -20 + lt * p.speed * size.height * 0.55
                        let x = p.x * size.width + sin(lt * 3 + p.spin) * p.drift
                        var c = ctx
                        c.translateBy(x: x, y: y)
                        c.rotate(by: .radians(lt * p.spin))
                        c.opacity = max(0, min(1, 2.4 - lt))
                        c.fill(Path(roundedRect: CGRect(x: -p.size / 2, y: -p.size / 2, width: p.size, height: p.size * 0.7), cornerRadius: 2),
                               with: .color(p.color))
                    }
                }
            }
            .ignoresSafeArea()
            .task { try? await Task.sleep(for: .seconds(3 + delay)); done = true }
        }
    }
}

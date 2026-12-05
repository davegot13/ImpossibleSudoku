import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: GameStore
    #if !APPCLIP
    @ObservedObject var gameCenter = GameCenter.shared
    #endif
    @AppStorage(SettingsKey.seenHowTo) var seenHowTo = false
    @AppStorage(SettingsKey.autoFillIntroSeen) var autoFillIntroSeen = false
    @State var pendingTier: Tier?
    @State var confirmEnd = false
    @State var markIn = false
    @State var autoFillIntro = false
    @Environment(\.horizontalSizeClass) var hSize

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 760 && geo.size.width > geo.size.height
            // iPad sized: wider columns and one step up in type, so Home is not a phone column on a 13 inch screen.
            let big = min(geo.size.width, geo.size.height) >= 760
            let fold = Fold.region(in: geo).flatMap { $0.height >= $0.width ? $0 : nil }
            ScrollView {
                if wide, let fold {
                    // Partly open like a book: one column on each half, nothing across the fold.
                    HStack(alignment: .top, spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            brandHeader(big: false)
                            tagline(big: false)
                            if store.bankLoaded {
                                if let run = store.run {
                                    ResumeCard(run: run, onEnd: { confirmEnd = true }).padding(.top, 24)
                                }
                                howToRow.padding(.top, 24)
                            }
                        }
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 24)
                        .frame(width: fold.minX)
                        Color.clear.frame(width: fold.width)
                        VStack(alignment: .leading, spacing: 0) {
                            if store.bankLoaded { tierList(big: false).padding(.top, 20) }
                        }
                        .frame(maxWidth: 460)
                        .padding(.horizontal, 24)
                        .frame(width: max(0, geo.size.width - fold.maxX))
                    }
                    .padding(.bottom, 32)
                    .frame(minHeight: geo.size.height, alignment: .center)
                } else if wide {
                    // Landscape on iPad and the iPhone Duo inner display: brand on the left, tiers on the right.
                    HStack(alignment: .top, spacing: 40) {
                        VStack(alignment: .leading, spacing: 0) {
                            // The gear moves to the corner of the screen here; in this column it would sit dead center.
                            brandHeader(big: big, gear: false)
                            tagline(big: big)
                            if store.bankLoaded {
                                if let run = store.run {
                                    ResumeCard(run: run, big: big, onEnd: { confirmEnd = true }).padding(.top, 24)
                                }
                                howToRow.padding(.top, 24)
                            }
                        }
                        .frame(maxWidth: big ? 480 : 420)
                        VStack(alignment: .leading, spacing: 0) {
                            if store.bankLoaded {
                                tierList(big: big).padding(.top, 20)
                            } else {
                                ProgressView().tint(Palette.onGround).frame(maxWidth: .infinity).padding(40)
                            }
                        }
                        .frame(maxWidth: big ? 560 : 460)
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 32)
                    .frame(maxWidth: big ? 1168 : 1000)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: geo.size.height, alignment: .center)
                    .overlay(alignment: .topTrailing) { headerButtons.padding(.top, 20).padding(.trailing, 24) }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        brandHeader(big: big)
                        tagline(big: big)
                        if !store.bankLoaded {
                            ProgressView().tint(Palette.onGround).frame(maxWidth: .infinity).padding(40)
                        } else {
                            if let run = store.run {
                                ResumeCard(run: run, big: big, onEnd: { confirmEnd = true })
                                    .padding(.top, 24)
                            }
                            tierList(big: big).padding(.top, 28)
                            // On a phone the three tiers and a run in progress fill the screen. How to play is one tap away
                            // in Settings and in the pause menu, and opens by itself before the first run.
                            if hSize == .regular { howToRow.padding(.top, 24) }
                        }
                    }
                    .padding(.horizontal, hSize == .regular ? 32 : 16)
                    .padding(.bottom, hSize == .regular ? 40 : 24)
                    .frame(maxWidth: big ? 720 : 560)
                    .frame(maxWidth: .infinity)
                    // Big portrait screens (iPad): sit in the middle instead of leaving the lower half empty.
                    .frame(minHeight: hSize == .regular ? geo.size.height : 0, alignment: .center)
                }
            }
            .scrollIndicators(.hidden)
        }
        .alert("Start a new run?", isPresented: Binding(get: { pendingTier != nil }, set: { if !$0 { pendingTier = nil } }),
               presenting: pendingTier) { t in
            Button("Start new run", role: .destructive) { begin(t) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This ends your current run. " + endRunMessage(store.run))
        }
        .alert("End this run?", isPresented: $confirmEnd) {
            Button("End run", role: .destructive) { store.endRun() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(endRunMessage(store.run))
        }
        // Players who learned the game before Auto fill existed are told once, before a cell fills itself on them.
        .alert("New: Auto fill", isPresented: $autoFillIntro) {
            Button("OK") { autoFillIntroSeen = true }
            Button("Turn it off") { autoFillIntroSeen = true; store.autoFill = false }
        } message: {
            Text("A cell now fills itself when one note is left and you have ruled out every other possible digit. It scores like a digit you place, and a wrong last note costs a heart. The switch is in Settings.")
        }
        .onAppear {
            #if !APPCLIP
            GameCenter.shared.homeAppeared()
            #endif
            guard seenHowTo, !autoFillIntroSeen, store.autoFill, !store.showHowTo else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                // Not on Home any more, or busy with something else: it is said the next time Home shows.
                guard store.screen == .home, !store.showSettings, !store.showHowTo, pendingTier == nil, !confirmEnd else { return }
                autoFillIntro = true
            }
        }
    }

    private func brandHeader(big: Bool, gear: Bool = true) -> some View {
        HStack(alignment: .top) {
            HStack(alignment: .center, spacing: big ? 18 : 14) {
                MarkView(size: big ? 76 : 56, coral: [1, 5, 6], animateIn: !store.showSettings)
                VStack(alignment: .leading, spacing: big ? -10 : -8) {
                    Text("IMPOSSIBLE").foregroundStyle(Palette.onGround)
                    Text("SUDOKU").foregroundStyle(Palette.accent)
                }
                .font(big ? Typo.wordmarkBig : Typo.wordmark)
                .tracking(-1)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            if gear { headerButtons }
        }
        .padding(.top, 20)
    }

    /// Game Center (once the player is signed in) and Settings, top right.
    private var headerButtons: some View {
        HStack(spacing: 10) {
            #if !APPCLIP
            if gameCenter.ready { gameCenterButton }
            #endif
            settingsButton
        }
    }

    #if !APPCLIP
    private var gameCenterButton: some View {
        Button { gameCenter.openDashboard() } label: {
            Image(systemName: "trophy.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.onGround)
                .frame(width: 44, height: 44)
                .background(Palette.surface, in: Circle())
                .overlay(Circle().strokeBorder(Palette.hairline))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Game Center")
        .accessibilityHint("Leaderboards and achievements")
    }
    #endif

    private var settingsButton: some View {
        Button { store.showSettings = true } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.onGround)
                .frame(width: 44, height: 44)
                .background(Palette.surface, in: Circle())
                .overlay(Circle().strokeBorder(Palette.hairline))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel("Settings")
    }

    private func tagline(big: Bool) -> some View {
        Text("Only the hardest puzzles. Rated 4.0 and up.")
            .font(big ? Typo.r(.title3, .regular) : Typo.body)
            .foregroundStyle(Palette.onGround2)
            .padding(.top, 14)
    }

    private func tierList(big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose a tier").eyebrowStyle()
                .padding(.bottom, 10)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 12) {
                ForEach(Tier.allCases) { tier in
                    Button { tapTier(tier) } label: {
                        TierCard(tier: tier, best: store.best(tier), count: store.bank[tier]?.count ?? 0, locked: Edition.isLocked(tier), big: big)
                    }
                    .buttonStyle(CardPressStyle())
                    .hoverEffect(.lift)
                }
            }
        }
    }

    private var howToRow: some View {
        Button { store.showHowTo = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "questionmark.circle").font(.system(size: 20))
                Text("How to play").font(Typo.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.onGround3)
            }
            .foregroundStyle(Palette.onGround)
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Palette.hairline))
        }
        .buttonStyle(CardPressStyle())
    }

    private func tapTier(_ t: Tier) {
        if Edition.isLocked(t) { store.showFullApp = true; return }
        // Only ask when there is something to lose: a run with nothing done yet is replaced without a warning.
        if let r = store.run, !r.untouched { pendingTier = t } else { begin(t) }
    }

    private func begin(_ t: Tier) {
        store.showFullApp = false
        if !seenHowTo {
            store.pendingTierAfterHowTo = t
            store.showHowTo = true
        } else {
            withAnimation(Motion.settle) { store.startRun(t) }
        }
    }
}

struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .brightness(configuration.isPressed ? 0.04 : 0)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// The brand mark: nine paper tiles, some of them coral.
struct MarkView: View {
    let size: CGFloat
    var coral: Set<Int> = [4]
    var animateIn = false
    @State var shown = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        let gap = max(2, size * 0.05)
        let tile = (size - 2 * gap) / 3
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { c in
                        let k = r * 3 + c
                        RoundedRectangle(cornerRadius: tile * 0.22, style: .continuous)
                            .fill(coral.contains(k) ? Palette.accent : Palette.markTile)
                            .frame(width: tile, height: tile)
                            .scaleEffect(shown || !animateIn || reduceMotion ? 1 : 0.4)
                            .opacity(shown || !animateIn ? 1 : 0)
                            .animation(reduceMotion ? .easeOut(duration: 0.2) : Motion.pop.delay(0.03 * Double(k)), value: shown)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear { shown = true }
    }
}

struct TierCard: View {
    let tier: Tier
    let best: Best
    let count: Int
    var locked = false
    /// iPad sized screens: one step up in type.
    var big = false

    private var stats: [String] {
        var s: [String] = []
        if best.run > 0 { s.append("Best \(best.run.formatted())") }
        if best.fastest > 0 { s.append("Fastest \(formatTime(Double(best.fastest)))") }
        if best.solved > 0 { s.append("\(best.solved) of \(count.formatted()) solved") }
        // The longest run of cells from one move. (The old "Combo ×5" read ×5 for everyone.)
        if best.chain > 1 { s.append("Chain \(best.chain)") }
        return s
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            MarkView(size: big ? 52 : 40, coral: tierCells)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(tier.name).font(big ? Typo.title : Typo.title2).foregroundStyle(Palette.onGround)
                    Text(tier.range)
                        .font((big ? Typo.callout : Typo.footnote).weight(.semibold))
                        .foregroundStyle(Palette.gold)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Palette.gold.opacity(0.10), in: Capsule())
                }
                Text(tier.blurb).font(big ? Typo.body : Typo.callout).foregroundStyle(Palette.onGround2).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4)
                Text(locked ? "\(count.formatted()) puzzles in the full app" : stats.isEmpty ? "\(count.formatted()) puzzles · Not played yet" : stats.joined(separator: " · "))
                    .font(big ? Typo.callout : Typo.footnote).monospacedDigit()
                    .foregroundStyle(Palette.onGround2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: locked ? "lock.fill" : "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.onGround3)
        }
        .padding(big ? 22 : 16)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Palette.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(tier.name), rated \(tier.range)")
        .accessibilityValue(locked ? "In the full app" : stats.isEmpty ? "Not played yet" : stats.joined(separator: ", "))
        .accessibilityHint(locked ? "Shows the full app in the App Store" : "Starts a run")
    }

    private var tierCells: Set<Int> {
        switch tier { case .hard: [4]; case .expert: [2, 6]; case .nightmare: [0, 4, 8] }
    }
}

struct ResumeCard: View {
    @EnvironmentObject var store: GameStore
    let run: RunState
    var big = false
    let onEnd: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            MiniBoardView(game: run.game, size: big ? 104 : 72)
            VStack(alignment: .leading, spacing: 3) {
                Text("Continue run").eyebrowStyle(Palette.onAction)
                Text("\(run.tier.name) · Puzzle \(run.solved + 1)").font(Typo.headline).foregroundStyle(Palette.onAction)
                HStack(spacing: 8) {
                    Text(run.score, format: .number).monospacedDigit().layoutPriority(1)
                    HStack(spacing: 2) {
                        ForEach(0..<Rules.hearts, id: \.self) { k in
                            Image(systemName: k < run.hearts ? "heart.fill" : "heart").font(.system(size: 11, weight: .bold))
                        }
                    }
                    .fixedSize()
                    // A run of hours has a long clock. On a narrow screen it shrinks before it would wrap.
                    Text(formatTime(run.game.elapsed)).monospacedDigit().minimumScaleFactor(0.7)
                }
                .lineLimit(1)
                .font(Typo.footnote)
                .foregroundStyle(Palette.onAction)
            }
            Spacer(minLength: 4)
            VStack(spacing: 0) {
                Image(systemName: "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Palette.action)
                    .frame(width: 44, height: 44)
                    .background(Palette.onAction, in: Circle())
                Menu {
                    Button("End run", systemImage: "flag.checkered", role: .destructive) { onEnd() }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Palette.onAction)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More")
            }
        }
        .padding(16)
        .background(Palette.action, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Palette.onAction.opacity(0.15)))
        .contentShape(RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .onTapGesture { withAnimation(Motion.settle) { store.resumeRun() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Continue \(run.tier.name) run, puzzle \(run.solved + 1)")
        .accessibilityValue("\(run.score.formatted()) points, \(run.hearts) of \(Rules.hearts) hearts")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { store.resumeRun() }
        .accessibilityAction(named: "End run") { onEnd() }
    }
}

/// A tiny picture of a board: givens and player digits as small squares.
struct MiniBoardView: View {
    let game: GameState
    let size: CGFloat

    var body: some View {
        let gap: CGFloat = 1.5
        let box = (size - 2 * gap) / 3
        let cell = box / 3
        Canvas { ctx, _ in
            for b in 0..<9 {
                let o = CGPoint(x: CGFloat(b % 3) * (box + gap), y: CGFloat(b / 3) * (box + gap))
                ctx.fill(Path(roundedRect: CGRect(x: o.x, y: o.y, width: box, height: box), cornerRadius: 2), with: .color(Palette.paper))
            }
            for i in 0..<81 where game.vals[i] != 0 {
                let r = i / 9, c = i % 9
                let x = CGFloat(c / 3) * (box + gap) + CGFloat(c % 3) * cell
                let y = CGFloat(r / 3) * (box + gap) + CGFloat(r % 3) * cell
                let inset = cell * 0.2
                let color = game.isGiven(i) ? Palette.ink.opacity(0.55) : Palette.pencil
                ctx.fill(Path(roundedRect: CGRect(x: x + inset, y: y + inset, width: cell - 2 * inset, height: cell - 2 * inset), cornerRadius: 1),
                         with: .color(color))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

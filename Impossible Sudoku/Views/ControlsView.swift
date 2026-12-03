import SwiftUI

struct ControlsView: View {
    @EnvironmentObject var store: GameStore
    let layout: GameLayout
    let padColumns: Int
    /// Height the hint card may use, measured up from the bottom of the controls (nil: the controls' own frame).
    var hintRoom: CGFloat? = nil
    /// False where the layout shows the hint card in its own slot beside the pad, and the pad stays in use.
    var cardOverPad = true
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    private var keyH: CGFloat { padColumns == 3 ? layout.panelKey : layout.keyH }
    private var spacing: CGFloat { padColumns == 3 ? 10 : layout.keySpacing }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: layout.toolGap) {
                ToolRow(spacing: 4) {
                    ToolButton(title: "Undo", symbol: "arrow.uturn.backward", height: layout.toolH, enabled: store.canUndo, big: layout.big,
                               hint: "Undoes the last change to your notes.") { store.undo() }
                    ToolButton(title: "Erase", symbol: "eraser", height: layout.toolH, enabled: store.canErase, big: layout.big,
                               hint: "Clears notes in the selected cells.") { store.erase() }
                    ToolButton(title: "Notes", symbol: "pencil", height: layout.toolH, isToggle: true, on: store.notesMode, big: layout.big,
                               hint: "When on, digits add, cross out or remove notes.") { store.toggleNotes() }
                    ToolButton(title: "Auto notes", symbol: "wand.and.stars", height: layout.toolH, big: layout.big,
                               hint: "Fills every empty cell with its possible digits.") { store.autoNotes() }
                    // The price is on the button before the tap. A hint already paid for opens again for free.
                    let hiding = !cardOverPad && store.hintCardOpen
                    ToolButton(title: hiding ? "Hide hint" : hintPaid ? "Show hint" : store.hintPrice > 0 ? "Hint −\(store.hintPrice.formatted())" : "Hint",
                               symbol: hintPaid || hiding ? "lightbulb.fill" : "lightbulb",
                               height: layout.toolH, spokenTitle: hiding ? "Hide hint" : hintPaid ? "Show hint" : "Hint", alwaysLabel: true, big: layout.big,
                               hint: hiding ? "Puts the hint card away." : hintPaid ? "Opens the hint you already paid for." : store.hintPrice > 0 ? "Names the next step. Costs \(store.hintPrice.formatted()) points." : "Names the next step. Costs no points while the score is zero.") {
                        // Beside the pad the card can stay up while you play, so the same button puts it away.
                        if !cardOverPad && store.hintCardOpen { store.closeHintCard() } else { store.requestHint() }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: padColumns), spacing: spacing) {
                    ForEach(1...9, id: \.self) { d in
                        PadKey(digit: d, remaining: store.remaining(d), highlighted: store.focusDigit == d,
                               notesMode: store.notesMode, height: keyH,
                               digitSize: padColumns == 3 ? layout.panelDigit : layout.padDigit) {
                            store.input(d)
                        }
                    }
                }
            }
            // A tap that lands between two keys does nothing, instead of falling through to the background.
            .contentShape(Rectangle())
            .onTapGesture {}
            // A card shorter than a 3x3 pad would leave half-covered keys showing around it.
            .opacity(padColumns == 3 && cardOverPad && store.hintCardOpen ? 0 : 1)
            .accessibilityHidden(cardOverPad && store.hintCardOpen)

            if cardOverPad, store.hintCardOpen, let h = store.hint {
                // The card covers the controls and may grow upward into the gap under the board, never past the screen edge.
                // If the text doesn't fit the room, it scrolls and the buttons stay put.
                // Over a row of keys the card is at least as tall as what it covers. Over a 3x3 pad it is as tall as its text.
                let cover = padColumns == 3 ? 0 : layout.toolH + layout.toolGap + keyH
                let tight = (hintRoom ?? .infinity) < 200
                let wide = padColumns == 9 && layout.roomy
                Color.clear
                    .frame(height: hintRoom.map { max($0, cover) })
                    .overlay(alignment: .bottom) {
                        ViewThatFits(in: .vertical) {
                            HintCard(hint: h, minHeight: cover, tight: tight, wide: wide)
                            HintCard(hint: h, minHeight: cover, tight: tight, wide: wide, scrolls: true)
                        }
                    }
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.pick(Motion.sheet, reduceMotion), value: store.hintCardOpen)
    }

    private var hintPaid: Bool { store.hint?.kind == .place }
}

struct ToolButton: View {
    let title: String
    let symbol: String
    let height: CGFloat
    var isToggle = false
    var on = false
    /// False when the tool has nothing to act on: it dims and ignores taps.
    var enabled = true
    /// VoiceOver name when the visible title carries extras such as a price.
    var spokenTitle: String? = nil
    /// Keeps the title at the largest text sizes, for a tool whose title is the only place its price shows.
    var alwaysLabel = false
    /// iPad sized screens: larger symbol and label.
    var big = false
    var hint: String = ""
    let action: () -> Void
    @Environment(\.dynamicTypeSize) var typeSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: big ? 25 : 21, weight: .medium))
                    .symbolEffect(.bounce, value: on)
                    .frame(height: big ? 28 : 24)   // one baseline for all five labels, whatever the symbol's height
                if alwaysLabel || !typeSize.isAccessibilitySize {
                    Text(title).font(.rounded(big ? 13 : 11, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(on ? Palette.onAction : Palette.onGround2)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: Metrics.toolRadius, style: .continuous)
                    .fill(on ? Palette.action : Color.clear)
                    .padding(2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ToolPressStyle())
        .hoverEffect(.highlight)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .animation(.easeOut(duration: 0.15), value: enabled)
        .accessibilityLabel(spokenTitle ?? title)
        .accessibilityValue(isToggle ? (on ? "On" : "Off") : "")
        .accessibilityAddTraits(isToggle ? .isToggle : [])
        .accessibilityHint(hint)
        .accessibilityShowsLargeContentViewer()
    }
}

/// Lays the tools out in equal columns when every title fits. In a narrow column the long titles
/// get their own width and the others share what is left, so no title has to shrink.
struct ToolRow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let free = bounds.width - spacing * CGFloat(subviews.count - 1)
        let equal = free / CGFloat(subviews.count)
        // What each title needs, measured at its natural width.
        let ideal = subviews.map { $0.sizeThatFits(ProposedViewSize(width: nil, height: bounds.height)).width }
        let long = ideal.filter { $0 > equal }
        let shortCount = subviews.count - long.count
        let rest = shortCount > 0 ? (free - long.reduce(0, +)) / CGFloat(shortCount) : equal
        // If the long titles leave the others under a finger's width, fall back to equal columns.
        let split = !long.isEmpty && rest >= 44
        var x = bounds.minX
        for (v, w0) in zip(subviews, ideal) {
            let w = split ? (w0 > equal ? w0 : rest) : equal
            v.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

struct ToolPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

struct PadKey: View {
    let digit: Int
    let remaining: Int
    let highlighted: Bool
    let notesMode: Bool
    let height: CGFloat
    let digitSize: CGFloat
    let action: () -> Void

    private var roomy: Bool { height >= 60 }
    private var countSize: CGFloat { max(roomy ? 14 : 12, digitSize * 0.33) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text("\(digit)")
                    .font(.rounded(notesMode ? digitSize - 4 : digitSize, notesMode ? .medium : .semibold))
                    .foregroundStyle(highlighted ? Palette.onFocus : (notesMode || remaining == 0 ? Palette.note : Palette.pencil))
                // How many are left decides which digit to chase next, so it gets real type on keys with the room.
                Group {
                    if remaining == 0 {
                        Image(systemName: "checkmark").font(.system(size: countSize, weight: .heavy))
                    } else {
                        Text("\(remaining)").font(.rounded(countSize, .bold)).monospacedDigit()
                    }
                }
                .frame(height: countSize + 4)
                .foregroundStyle(highlighted ? Palette.onFocus : Palette.note)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(KeyStyle(face: highlighted ? Palette.focusFill : (notesMode ? Palette.keyFaceNotes : Palette.keyFace),
                              done: remaining == 0 && !highlighted))
        .frame(height: height)
        .hoverEffect(.highlight)
        .accessibilityLabel("\(digit)")
        .accessibilityValue(remaining == 0 ? "All placed" : "\(remaining) left")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .accessibilityHint(notesMode ? "Adds, crosses out or removes this note in the selected cells." : "Places this digit in the selected cell.")
        .accessibilityShowsLargeContentViewer()
    }
}

/// A paper key with a solid lip underneath (no drop shadow on the text).
struct KeyStyle: ButtonStyle {
    let face: Color
    let done: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let drop: CGFloat = 3
        let sink: CGFloat = pressed ? 2 : 0
        let shape = RoundedRectangle(cornerRadius: Metrics.keyRadius, style: .continuous)
        return ZStack {
            shape.fill(Palette.keyLip).offset(y: drop)
            shape.fill(face).offset(y: sink)
            configuration.label.offset(y: sink)
        }
        .padding(.bottom, drop)
        // A finished digit fades as one piece, so its number stays readable on its key.
        .compositingGroup()
        .opacity(done ? 0.8 : 1)
        .animation(Motion.press, value: pressed)
        .contentShape(Rectangle().inset(by: -2.5))
    }
}

struct HintCard: View {
    @EnvironmentObject var store: GameStore
    let hint: HintInfo
    let minHeight: CGFloat
    /// Short screens: slimmer padding so one more line of text fits.
    var tight = false
    /// A card as wide as an iPad board: larger text on a readable measure, buttons grouped at the trailing edge.
    var wide = false
    /// The fallback when the text is taller than the room available: the text scrolls, the buttons stay.
    var scrolls = false
    @AccessibilityFocusState var focused: Bool

    private var closeTitle: String { hint.kind == .place ? "Got it" : "Keep trying" }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Palette.hint).frame(width: 4)
            VStack(alignment: .leading, spacing: tight ? 6 : 8) {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(Palette.hint)
                    Text(hint.title).font(Typo.headline).foregroundStyle(Palette.ink)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focused)
                if scrolls {
                    ScrollView { explanation }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollIndicators(.visible)
                        .scrollIndicatorsFlash(onAppear: true)
                } else {
                    explanation
                    Spacer(minLength: 0)
                }
                // The free button is the loud one. Reveal costs points and can't be taken back, so it is the quiet one,
                // and it sits on the side away from where the card rises over the pad's busiest keys.
                HStack(spacing: 8) {
                    if hint.canReveal {
                        Button(action: { store.revealHint(hint.cell) }) {
                            Text(store.revealPrice > 0 ? "Reveal −\(store.revealPrice.formatted())" : "Reveal")
                                .font(Typo.headline).foregroundStyle(Palette.accentText)
                                .lineLimit(1).fixedSize(horizontal: true, vertical: false)   // the price stays on one line; the free button gives way
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Palette.accentText.opacity(0.5), lineWidth: 1.5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ToolPressStyle())
                        .accessibilityLabel(store.revealPrice > 0 ? "Reveal the digit, costs \(store.revealPrice.formatted()) points" : "Reveal the digit")
                    }
                    Button(action: { store.closeHintCard() }) {
                        Text(closeTitle).font(Typo.headline).foregroundStyle(Palette.onAction)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: 340, minHeight: 44)
                            .background(Palette.action, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(ToolPressStyle())
                    .accessibilitySortPriority(1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(tight ? 10 : 12)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, minHeight: scrolls ? nil : minHeight, maxHeight: scrolls ? .infinity : nil, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: !scrolls)
        .background(Palette.paper)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.30), radius: 10, y: 8)   // tight, so it doesn't gray the bottom row of the board
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onAppear { focused = true }
    }

    private var explanation: some View {
        Text(hint.body).font(wide && !tight ? Typo.body : Typo.callout).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

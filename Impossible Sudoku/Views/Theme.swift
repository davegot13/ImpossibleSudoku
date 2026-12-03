import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255,
                  green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255,
                  alpha: alpha)
    }
    /// 0xRRGGBBAA, the form the palette tables use.
    convenience init(rgba: UInt32) {
        self.init(red: CGFloat((rgba >> 24) & 0xff) / 255,
                  green: CGFloat((rgba >> 16) & 0xff) / 255,
                  blue: CGFloat((rgba >> 8) & 0xff) / 255,
                  alpha: CGFloat(rgba & 0xff) / 255)
    }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

/// Every color role in the app. One meaning per role, whatever the palette.
/// The order is the column order of the tables in Palettes.swift.
enum Tone: Int, CaseIterable {
    // Ground (the "cabinet") and what sits on it
    case ground, groundDeep, surface, hairline, onGround, onGround2, onGround3, scrim
    case accent, gold, goldInk, action, onAction, markTile, boardBed, boardShadow
    // Paper (board, keys, sheets) and what sits on it
    case paper, paper2, gridLine, ink, ink2, pencil, note, peer
    case selectFill, selectRing, candidate, focusFill, onFocus, badge, onBadge, slash
    case error, errorFill, hint, hintFill, chipLoss, chipHint, onChip, chipCombo
    case accentText, keyFace, keyFaceNotes, keyLip
}

/// One color palette: every tone for light and dark mode, plus Increase Contrast replacements for a few of them.
struct PaletteDef: Identifiable {
    let id: String
    let name: String
    /// One line for the picker.
    let blurb: String
    let light: [UInt32]
    let dark: [UInt32]
    let lightHC: [Tone: UInt32]
    let darkHC: [Tone: UInt32]
    /// Whether the ground is dark enough for white status bar text in each mode.
    let lightGroundIsDark: Bool
    let darkGroundIsDark: Bool

    func rgba(_ t: Tone, dark: Bool, highContrast: Bool = false) -> UInt32 {
        if highContrast, let v = (dark ? darkHC : lightHC)[t] { return v }
        return (dark ? self.dark : light)[t.rawValue]
    }

    /// A color pinned to one mode. For swatches, and for screens that steer the color scheme themselves.
    func fixed(_ t: Tone, dark: Bool) -> Color { Color(uiColor: UIColor(rgba: rgba(t, dark: dark))) }

    func groundIsDark(dark: Bool) -> Bool { dark ? darkGroundIsDark : lightGroundIsDark }

    /// A color that follows light and dark mode and Increase Contrast.
    func adaptive(_ t: Tone) -> Color {
        let l = rgba(t, dark: false), d = rgba(t, dark: true)
        let lh = rgba(t, dark: false, highContrast: true), dh = rgba(t, dark: true, highContrast: true)
        return Color(uiColor: UIColor { tc in
            let hc = tc.accessibilityContrast == .high
            if tc.userInterfaceStyle == .dark { return UIColor(rgba: hc ? dh : d) }
            return UIColor(rgba: hc ? lh : l)
        })
    }
}

/// The colors of the palette the player picked. Views read them as `Palette.ink`, `Palette.ground` and so on.
/// Changing the palette swaps the whole set; RootView rebuilds the screen so every view reads the new one.
enum Palette {
    static let defaultID = "blueberry"

    static func lookup(_ id: String?) -> PaletteDef {
        PaletteDef.all.first { $0.id == id } ?? PaletteDef.all.first { $0.id == defaultID } ?? PaletteDef.all[0]
    }

    /// The palette in use.
    private(set) static var current: PaletteDef = lookup(UserDefaults.standard.string(forKey: SettingsKey.palette))
    private static var colors: [Color] = Tone.allCases.map { current.adaptive($0) }

    /// Makes `id` the palette in use. Call it before the views that should show it are evaluated.
    static func use(_ id: String) {
        let next = lookup(id)
        guard next.id != current.id else { return }
        current = next
        colors = Tone.allCases.map { next.adaptive($0) }
    }

    static func color(_ t: Tone) -> Color { colors[t.rawValue] }

    // Ground
    static var ground: Color { color(.ground) }
    static var groundDeep: Color { color(.groundDeep) }
    static var surface: Color { color(.surface) }
    static var hairline: Color { color(.hairline) }
    static var onGround: Color { color(.onGround) }
    static var onGround2: Color { color(.onGround2) }
    static var onGround3: Color { color(.onGround3) }
    /// The veil behind sheets; the view sets how strong it is.
    static var scrim: Color { color(.scrim) }
    /// The brand color where it sits on the ground: wordmark, hearts, combo ring.
    static var accent: Color { color(.accent) }
    static var gold: Color { color(.gold) }
    static var goldInk: Color { color(.goldInk) }
    /// Fill of primary buttons and the active tool, and the text that goes on it.
    static var action: Color { color(.action) }
    static var onAction: Color { color(.onAction) }
    static var markTile: Color { color(.markTile) }
    /// Shows in the gutters between the nine boxes. Clear in most palettes, so the ground shows through.
    static var boardBed: Color { color(.boardBed) }
    static var boardShadow: Color { color(.boardShadow) }

    // Paper
    static var paper: Color { color(.paper) }
    static var paper2: Color { color(.paper2) }
    static var gridLine: Color { color(.gridLine) }
    static var ink: Color { color(.ink) }
    static var ink2: Color { color(.ink2) }
    static var pencil: Color { color(.pencil) }
    static var note: Color { color(.note) }
    static var peer: Color { color(.peer) }
    static var selectFill: Color { color(.selectFill) }
    static var selectRing: Color { color(.selectRing) }
    static var candidate: Color { color(.candidate) }
    static var focusFill: Color { color(.focusFill) }
    static var onFocus: Color { color(.onFocus) }
    static var badge: Color { color(.badge) }
    static var onBadge: Color { color(.onBadge) }
    static var slash: Color { color(.slash) }
    static var error: Color { color(.error) }
    static var errorFill: Color { color(.errorFill) }
    static var hint: Color { color(.hint) }
    static var hintFill: Color { color(.hintFill) }
    static var chipLoss: Color { color(.chipLoss) }
    static var chipHint: Color { color(.chipHint) }
    static var onChip: Color { color(.onChip) }
    /// The combo multiplier on a points chip.
    static var chipCombo: Color { color(.chipCombo) }
    /// The accent, dark or light enough for small text on paper.
    static var accentText: Color { color(.accentText) }

    // Keys
    static var keyFace: Color { color(.keyFace) }
    static var keyFaceNotes: Color { color(.keyFaceNotes) }
    static var keyLip: Color { color(.keyLip) }

    static var groundGradient: LinearGradient {
        LinearGradient(colors: [ground, groundDeep], startPoint: .top, endPoint: .bottom)
    }
}

/// Type scale. Chrome uses text styles so Dynamic Type works; board, pad and score sizes come from geometry.
enum Typo {
    static func r(_ s: Font.TextStyle, _ w: Font.Weight) -> Font { .system(s, design: .rounded, weight: w) }
    static let wordmark = Font.system(size: 40, weight: .black, design: .rounded)
    static let wordmarkBig = Font.system(size: 54, weight: .black, design: .rounded)
    static let scoreHero = Font.system(size: 52, weight: .black, design: .rounded).monospacedDigit()
    static let title = r(.title, .bold)
    static let title2 = r(.title2, .bold)
    static let headline = r(.headline, .semibold)
    static let body = r(.body, .regular)
    static let callout = r(.subheadline, .medium)
    static let footnote = r(.footnote, .medium)
    static let eyebrow = r(.caption2, .bold)
    static let timer = r(.headline, .semibold).monospacedDigit()
}

extension Font {
    /// Fixed-size rounded font, for geometry-driven sizes (board, pad, score).
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension View {
    /// Small uppercase section label.
    func eyebrowStyle(_ color: Color = Palette.onGround3) -> some View {
        self.font(Typo.eyebrow).textCase(.uppercase).tracking(0.9).foregroundStyle(color)
    }
}

enum Motion {
    static let press = Animation.easeOut(duration: 0.12)
    static let select = Animation.snappy(duration: 0.16)
    static let pop = Animation.spring(response: 0.30, dampingFraction: 0.55)
    static let settle = Animation.smooth(duration: 0.35)
    static let sheet = Animation.spring(response: 0.45, dampingFraction: 0.86)
    static let count = Animation.easeOut(duration: 0.45)
    static let fade = Animation.easeInOut(duration: 0.15)
    static func pick(_ a: Animation, _ reduce: Bool) -> Animation { reduce ? fade : a }
}

enum Metrics {
    static let cardRadius: CGFloat = 20
    static let sheetRadius: CGFloat = 28
    static let keyRadius: CGFloat = 12
    static let toolRadius: CGFloat = 14
}

/// Settings stored in UserDefaults and read with @AppStorage.
enum SettingsKey {
    static let appearance = "appearance"      // 0 system, 1 light, 2 dark
    static let haptics = "haptics"
    static let controlsLeading = "controlsLeading"
    static let seenHowTo = "seenHowTo"
    static let tipNotesDrag = "tipNotesDrag"
    static let palette = "palette"            // a PaletteDef id
    static let autoFill = Rules.autoFillKey
    static let startNotes = Rules.startNotesKey
    /// The one-time note about Auto fill for players who learned the game before it existed.
    static let autoFillIntroSeen = "autoFillIntroSeen"
}

enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notify = UINotificationFeedbackGenerator()

    static var enabled: Bool { UserDefaults.standard.object(forKey: SettingsKey.haptics) as? Bool ?? true }

    /// A digit that also completes a row or a digit set would fire three impacts at once.
    /// Each one waits a beat and the last, strongest one wins.
    private static var pending: DispatchWorkItem?
    private static func strongest(_ play: @escaping () -> Void) {
        pending?.cancel()
        let w = DispatchWorkItem(block: play)
        pending = w
        DispatchQueue.main.async(execute: w)
    }

    private static func later(_ delay: Double, _ play: @escaping () -> Void) {
        if delay <= 0 { play() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: play) }
    }

    static func handle(_ e: GameEvent) {
        guard enabled else { return }
        switch e {
        case .select: selection.selectionChanged()
        case .note: soft.impactOccurred(intensity: 0.45)
        case let .placed(_, _, _, combo, revealed):
            strongest {
                if revealed { light.impactOccurred(intensity: 0.5) }
                else if combo >= 5 { rigid.impactOccurred(intensity: 1.0) }
                else if combo >= 2 { medium.impactOccurred(intensity: 0.5 + 0.1 * CGFloat(combo)) }
                else { light.impactOccurred(intensity: 0.6) }
            }
        case .unitComplete: strongest { soft.impactOccurred(intensity: 0.8) }
        case .digitComplete: strongest { rigid.impactOccurred(intensity: 0.7) }
        case .mistake, .wrongFill: notify.notificationOccurred(.error)
        case .hint: soft.impactOccurred(intensity: 0.5)
        case let .autoFilled(_, _, index, count, combo, delay):
            // Softer than the player's own digit, so the hand can tell the board did it. The first six cells of a
            // cascade tick as they land; a long one then runs silent and ends on one firm landing.
            if UIAccessibility.isReduceMotionEnabled {
                if index == 1 { soft.impactOccurred(intensity: 0.6) }
            } else if index <= 6 {
                later(delay) { soft.impactOccurred(intensity: 0.35 + 0.07 * CGFloat(combo)) }
            }
            if count >= 7 && index == count { later(delay) { rigid.impactOccurred(intensity: 0.8) } }
        case .armed:
            // The edit's own tick, then a second one: a double tick means a cell is about to fill.
            later(0.06) { light.impactOccurred(intensity: 0.7) }
        case .stopped: selection.selectionChanged()
        case .boardComplete: notify.notificationOccurred(.success)
        case .solved:
            for k in 1...3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12 * Double(k)) { light.impactOccurred(intensity: 0.5) }
            }
        case let .comboLost(from): if from >= 3 { soft.impactOccurred(intensity: 0.4) }
        case .newBest: notify.notificationOccurred(.success)
        case .runOver: heavy.impactOccurred(intensity: 1.0)
        case .pause: light.impactOccurred(intensity: 0.4)
        case .cascade: break
        }
    }

    static func prepare() { light.prepare(); selection.prepare() }
}

/// VoiceOver announcements for game events.
enum Announcer {
    static func say(_ text: String, high: Bool = false) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private static func name(_ cell: Int) -> String { "Row \(Sudoku.row[cell] + 1), column \(Sudoku.col[cell] + 1)" }
    private static func hearts(_ h: Int) -> String { h == 0 ? "No hearts left." : h == 1 ? "1 heart left." : "\(h) hearts left." }

    /// The line for a digit the player placed waits a beat, so a cascade behind it can speak for both.
    private static var pending: DispatchWorkItem?

    static func handle(_ e: GameEvent) {
        switch e {
        case let .placed(_, d, pts, combo, revealed):
            pending?.cancel()
            let w = DispatchWorkItem {
                say(revealed ? "Revealed \(d)." : "Correct. Plus \(pts)." + (combo > 1 ? " Combo times \(combo)." : ""))
            }
            pending = w
            DispatchQueue.main.async(execute: w)
        case let .cascade(cells, points, combo, typed, first):
            // One line for a whole cascade, never one per cell.
            pending?.cancel()
            let tail = combo > 1 ? " Combo times \(combo)." : ""
            if points == 0 && typed == nil {
                say(cells == 1 ? "\(name(first.cell)) filled with \(first.digit)." : "\(cells) cells filled.")
            } else if let t = typed {
                say("Correct. Plus \(t). \(cells == 1 ? "1 more cell" : "\(cells) more cells") filled. Plus \((t + points).formatted()) in all." + tail)
            } else if cells == 1 {
                say("\(name(first.cell)) filled with \(first.digit). Plus \(points.formatted())." + tail)
            } else {
                say("\(cells) cells filled. Plus \(points.formatted())." + tail)
            }
        case let .mistake(_, h):
            say("Wrong digit. " + hearts(h), high: true)
        case let .wrongFill(cell, d, h):
            say("\(name(cell)) filled with \(d) from your notes. Wrong digit. " + hearts(h), high: true)
        case let .armed(cells, d):
            if cells.count == 1, let c = cells.first {
                say("\(name(c)) will fill with \(d). Double tap the cell or use Undo to stop it.")
            } else {
                say("\(cells.count) cells will fill. Use Undo to stop them.")
            }
        case .stopped: say("Stopped.")
        case let .digitComplete(d): say("All \(d)s placed.")
        default: break
        }
    }
}

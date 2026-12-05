import SwiftUI
import UIKit

@main
struct ImpossibleSudokuApp: App {
    @StateObject var store = GameStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onAppear {
                    if !store.bankLoaded, let url = Bundle.main.url(forResource: "bank", withExtension: "json") {
                        store.loadBank(from: url)
                    }
                    store.onEvent = { e in
                        Haptics.handle(e)
                        Announcer.handle(e)
                    }
                    // Waits are longer with VoiceOver or Switch Control, and nothing is staggered with Reduce Motion.
                    store.assistive = { UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning }
                    store.motionReduced = { UIAccessibility.isReduceMotionEnabled }
                    Haptics.prepare()
                    #if !APPCLIP
                    GameCenter.shared.start(with: store)
                    #endif
                }
        }
    }
}

/// The device's own light or dark setting. The app often forces its windows dark to keep white
/// status bar text over a dark ground, and then the SwiftUI environment no longer says what the device wants.
final class SystemAppearance: ObservableObject {
    @Published private(set) var dark = UITraitCollection.current.userInterfaceStyle == .dark

    func update(_ style: UIUserInterfaceStyle) {
        guard style != .unspecified else { return }
        let d = style == .dark
        if d != dark { dark = d }
    }
}

/// Reads the device's style from the screen, which sits above every override the app puts on its windows.
/// The scene tells it when to look again.
private struct SystemStyleProbe: UIViewRepresentable {
    let onChange: (UIUserInterfaceStyle) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.onChange = onChange
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: ProbeView, context: Context) {
        v.onChange = onChange
    }

    final class ProbeView: UIView {
        var onChange: ((UIUserInterfaceStyle) -> Void)?
        private weak var watched: UIWindowScene?
        private var timer: Timer?
        private var last: UIUserInterfaceStyle = .unspecified

        deinit { timer?.invalidate() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            timer?.invalidate(); timer = nil
            guard let scene = window?.windowScene else { return }
            // Seen on iOS 27: under a window the app has forced dark, the scene stays silent when the device
            // setting flips (sunset, Control Center). So the screen is also asked again every so often.
            let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.report() }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
            if scene !== watched {
                if let old = watched { NotificationCenter.default.removeObserver(self, name: UIScene.didActivateNotification, object: old) }
                watched = scene
                _ = scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: UIWindowScene, _: UITraitCollection) in
                    self?.report()
                }
                // A second look whenever the app comes to the front, in case a change was missed.
                NotificationCenter.default.addObserver(self, selector: #selector(sceneActivated), name: UIScene.didActivateNotification, object: scene)
            }
            report(always: true)
        }

        @objc private func sceneActivated() { report(always: true) }

        func report(always: Bool = false) {
            guard let scene = watched ?? window?.windowScene else { return }
            let style = scene.screen.traitCollection.userInterfaceStyle
            guard always || style != last else { return }
            last = style
            // Never in the middle of a view update.
            DispatchQueue.main.async { [weak self] in self?.onChange?(style) }
        }
    }
}

/// Which tones the palette is drawn in, and which scheme the window itself gets.
/// The two differ when the ground is dark in light mode: the content stays light, the window goes dark
/// so the status bar text is white.
struct Look: Equatable {
    /// Scheme for the palette.
    let content: ColorScheme
    /// Scheme for the window: status bar, alerts, menus.
    let chrome: ColorScheme
    /// Whether the palette's dark tones are showing.
    let dark: Bool

    init(appearance: Int, systemDark: Bool, palette: PaletteDef) {
        // Always explicit, never "follow the device": a window that was forced to one scheme
        // does not reliably let go of it when the preference is cleared.
        dark = appearance == 2 || (appearance != 1 && systemDark)
        content = dark ? .dark : .light
        chrome = palette.groundIsDark(dark: dark) ? .dark : .light
    }
}

extension View {
    /// Draws this view in the look's content scheme while its window uses the chrome scheme.
    func look(_ l: Look) -> some View {
        environment(\.colorScheme, l.content)
            .preferredColorScheme(l.chrome)
    }
}

struct RootView: View {
    @EnvironmentObject var store: GameStore
    @StateObject var system = SystemAppearance()
    @Environment(\.scenePhase) var scenePhase
    @AppStorage(SettingsKey.appearance) var appearance = 0
    @AppStorage(SettingsKey.palette) var paletteID = Palette.defaultID
    @Environment(\.horizontalSizeClass) var hSize
    @Environment(\.verticalSizeClass) var vSize
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    /// The launch screen is always the original blue. With another palette the first frame holds that blue
    /// and fades, instead of cutting from one color to the other.
    @State var launchVeil = Palette.current.id != Palette.defaultID

    var body: some View {
        // The palette is swapped before anything below reads a color from it. The App Clip keeps the original look.
        let _ = Palette.use(Edition.isClip ? Palette.defaultID : paletteID)
        let look = Look(appearance: appearance, systemDark: system.dark, palette: Palette.current)
        let _ = PageDots.match(Palette.current, dark: look.dark)
        ZStack {
            Palette.groundGradient.ignoresSafeArea()
            Group {
                switch store.screen {
                case .home:
                    HomeView().transition(.opacity)
                case .game:
                    GameView().transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .accessibilityHidden(store.overlay != nil)

            if let overlay = store.overlay {
                OverlayView(overlay: overlay)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(Motion.settle, value: store.screen)
        .animation(.easeOut(duration: 0.2), value: store.overlay != nil)
        // A new palette rebuilds the screen, so every view reads the new colors.
        .id(paletteID)
        .overlay {
            if launchVeil {
                // In the device's own mode, as the system drew the launch screen.
                Color("LaunchBackground").ignoresSafeArea().allowsHitTesting(false)
                    .environment(\.colorScheme, system.dark ? .dark : .light)
                    .transition(.opacity)
            }
        }
        .onAppear {
            guard launchVeil else { return }
            if reduceMotion { launchVeil = false } else { withAnimation(.easeOut(duration: 0.25)) { launchVeil = false } }
        }
        .look(look)
        .background {
            SystemStyleProbe { system.update($0) }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .sheet(isPresented: $store.showSettings) {
            SettingsView(showControlsSide: hSize == .regular && vSize == .regular, systemDark: system.dark)
                .environmentObject(store)
                .roomySheet()
        }
        .fullScreenCover(isPresented: $store.showHowTo) {
            HowToPlayView().environmentObject(store).look(look)
        }
        // The first time a cell fills itself from a wrong note, say what happened. The clock stands still meanwhile.
        .alert("That cell filled itself",
               isPresented: Binding(get: { store.autoFillNotice != nil },
                                    set: { if !$0 && store.autoFillNotice != nil { store.closeAutoFillNotice(turnOff: false) } }),
               presenting: store.autoFillNotice) { _ in
            Button("Got it") { store.closeAutoFillNotice(turnOff: false) }
            Button("Turn Auto fill off") { store.closeAutoFillNotice(turnOff: true) }
        } message: { n in
            Text("It had one note left, a \(n.digit), and you had ruled out every other digit. The \(n.digit) was wrong, so it cost a heart, the same as a wrong digit you place. A cell that is about to fill tints from the bottom first. Tap it or press Undo to stop it.")
        }
        .fullAppOverlay(isPresented: $store.showFullApp)
        .onChange(of: scenePhase) { _, phase in
            store.appActive = phase == .active
            // Anything that covers the game (app switcher, Control Center, a call) pauses it and hides the board,
            // so the clock never stands still with the puzzle in view.
            if phase != .active { store.appWentToBackground() }
        }
        .onChange(of: store.keepAwake, initial: true) { _, awake in
            UIApplication.shared.isIdleTimerDisabled = awake
        }
    }
}

/// The page dots under How to play are drawn by UIKit, which knows nothing of the palette.
enum PageDots {
    private static var stamp = ""

    static func match(_ palette: PaletteDef, dark: Bool) {
        let key = "\(palette.id)-\(dark)"
        guard key != stamp else { return }
        stamp = key
        let on = UIColor(rgba: palette.rgba(.onGround, dark: dark))
        UIPageControl.appearance().currentPageIndicatorTintColor = on
        UIPageControl.appearance().pageIndicatorTintColor = on.withAlphaComponent(0.3)
    }
}

private extension View {
    /// On iPad the standard form sheet cuts Settings off below the palettes. The page size shows all of it.
    @ViewBuilder func roomySheet() -> some View {
        if #available(iOS 18.0, *) { presentationSizing(.page) } else { self }
    }
}

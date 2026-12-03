import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: GameStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage(SettingsKey.appearance) var appearance = 0
    @AppStorage(SettingsKey.palette) var paletteID = Palette.defaultID
    @AppStorage(SettingsKey.haptics) var haptics = true
    @AppStorage(SettingsKey.startNotes) var startNotes = Rules.startNotesDefault
    @AppStorage(SettingsKey.controlsLeading) var controlsLeading = false
    @State var confirmReset = false
    /// iPad and the iPhone Duo inner display have a landscape layout with a side panel.
    var showControlsSide = false
    /// The device's own light or dark setting, for the System choice.
    var systemDark = false

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        // The sheet wears the palette's ground, in the mode the game is in. Its colors are pinned to that mode,
        // and the system controls get the scheme that suits the ground (a dark ground wants dark-style controls
        // even while the board is in light mode).
        let palette = Palette.lookup(Edition.isClip ? Palette.defaultID : paletteID)
        let dark = appearance == 2 || (appearance == 0 && systemDark)
        let groundDark = palette.groundIsDark(dark: dark)
        let ground = palette.fixed(.ground, dark: dark), surface = palette.fixed(.surface, dark: dark)
        let on = palette.fixed(.onGround, dark: dark), on2 = palette.fixed(.onGround2, dark: dark)

        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $store.autoFill) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto fill")
                            Text("A cell fills itself when one note is left and you have ruled out every other possible digit. It scores like a digit you place. A wrong last note costs a heart.")
                                .font(Typo.footnote).foregroundStyle(on2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .listRowBackground(surface)
                    if store.autoFill {
                        Toggle(isOn: $startNotes) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Start with notes")
                                Text("Each puzzle opens with every possible digit noted.")
                                    .font(Typo.footnote).foregroundStyle(on2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .listRowBackground(surface)
                    }
                    Toggle("Haptics", isOn: $haptics)
                        .listRowBackground(surface)
                    if showControlsSide {
                        // A segmented picker in a form drops its own title, so the row carries it.
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Controls in landscape")
                            Picker("Controls in landscape", selection: $controlsLeading) {
                                Text("Right").tag(false)
                                Text("Left").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        .listRowBackground(surface)
                    }
                } header: {
                    Text("Play").foregroundStyle(on2)
                }

                Section {
                    if !Edition.isClip {
                        PalettePicker(selected: palette.id, dark: dark, ring: on, name: on, name2: on2) { id in
                            guard id != paletteID else { return }
                            // The palette is swapped first, so everything redrawn by the change reads the new colors.
                            Palette.use(id)
                            if reduceMotion { paletteID = id } else { withAnimation(.easeOut(duration: 0.2)) { paletteID = id } }
                            if haptics { UISelectionFeedbackGenerator().selectionChanged() }
                        }
                        .listRowBackground(surface)
                        .listRowInsets(EdgeInsets(top: 14, leading: 12, bottom: 12, trailing: 12))
                    }
                    Picker("Light or dark", selection: $appearance) {
                        Text("System").tag(0)
                        Text("Light").tag(1)
                        Text("Dark").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(surface)
                } header: {
                    Text("Look").foregroundStyle(on2)
                } footer: {
                    if !Edition.isClip { Text(palette.blurb).foregroundStyle(on2) }
                }

                Section {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { store.showHowTo = true }
                    } label: {
                        Label("How to play", systemImage: "questionmark.circle").foregroundStyle(on)
                    }
                    .listRowBackground(surface)
                    // Plain, not red: system red is hard to read on these grounds. The confirmation keeps the warning.
                    Button { confirmReset = true } label: {
                        Label("Reset statistics", systemImage: "arrow.counterclockwise").foregroundStyle(on)
                    }
                    .listRowBackground(surface)
                } footer: {
                    Text("Version \(version)").foregroundStyle(on2)
                }
            }
            .scrollContentBackground(.hidden)
            .background(LinearGradient(colors: [ground, palette.fixed(.groundDeep, dark: dark)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            .foregroundStyle(on)
            .fontDesign(.rounded)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(ground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(groundDark ? .dark : .light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .alert("Reset statistics?", isPresented: $confirmReset) {
                Button("Reset", role: .destructive) { store.resetStatistics() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Best runs, fastest times, solved counts and longest chains for every tier are cleared. Your current run is kept.")
            }
        }
        .tint(palette.fixed(groundDark ? .accent : .accentText, dark: dark))
        .environment(\.colorScheme, groundDark ? .dark : .light)
        .preferredColorScheme(groundDark ? .dark : .light)
    }
}

/// The palettes as small boards, each drawn in its own colors for the mode in use.
struct PalettePicker: View {
    let selected: String
    let dark: Bool
    let ring: Color
    let name: Color
    let name2: Color
    let pick: (String) -> Void

    var body: some View {
        // Six in one row where the sheet is wide enough (iPad, the iPhone Duo inner display), otherwise three per row.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { ForEach(PaletteDef.all) { cell($0) } }
            VStack(spacing: 14) {
                ForEach(0..<(PaletteDef.all.count + 2) / 3, id: \.self) { r in
                    HStack(spacing: 4) {
                        ForEach(PaletteDef.all.dropFirst(r * 3).prefix(3)) { cell($0).frame(maxWidth: .infinity) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Palette")
    }

    private func cell(_ p: PaletteDef) -> some View {
        let on = p.id == selected
        return Button { pick(p.id) } label: {
            VStack(spacing: 6) {
                PaletteSwatch(palette: p, dark: dark)
                    .frame(width: 64, height: 64)
                    .padding(6)
                    .overlay {
                        // A ring means "selected" everywhere else in the app too.
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(ring, lineWidth: on ? 3 : 0)
                    }
                Text(p.name)
                    .font(on ? Typo.footnote.weight(.semibold) : Typo.footnote)
                    .foregroundStyle(on ? name : name2)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.name)
        .accessibilityValue(p.blurb)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Uses this palette.")
        .accessibilityAction { pick(p.id) }
    }
}

/// A tiny board: a given digit, a digit the player placed, a lit cell and a selected cell, on the palette's ground.
struct PaletteSwatch: View {
    let palette: PaletteDef
    let dark: Bool

    private func c(_ t: Tone) -> Color { palette.fixed(t, dark: dark) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [c(.ground), c(.groundDeep)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(c(.onGround).opacity(0.18), lineWidth: 1)
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(c(.paper))
                Path { p in
                    p.move(to: CGPoint(x: 22, y: 0)); p.addLine(to: CGPoint(x: 22, y: 44))
                    p.move(to: CGPoint(x: 0, y: 22)); p.addLine(to: CGPoint(x: 44, y: 22))
                }
                .stroke(c(.gridLine), lineWidth: 1)
                Text("7").font(.rounded(14, .bold)).foregroundStyle(c(.ink)).position(x: 11, y: 11)
                Text("3").font(.rounded(14, .medium)).foregroundStyle(c(.pencil)).position(x: 33, y: 11)
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(c(.focusFill))
                    .frame(width: 18, height: 18).position(x: 11, y: 33)
                Text("5").font(.rounded(14, .medium)).foregroundStyle(c(.onFocus)).position(x: 11, y: 33)
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(c(.selectFill))
                    .frame(width: 18, height: 18).position(x: 33, y: 33)
                RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(c(.selectRing), lineWidth: 1.5)
                    .frame(width: 18, height: 18).position(x: 33, y: 33)
                // Palettes that rule their boxes in ink show it here as the card's edge.
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(c(.boardBed), lineWidth: 1.5)
            }
            .frame(width: 44, height: 44)
        }
        .accessibilityHidden(true)
    }
}

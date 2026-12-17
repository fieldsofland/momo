import SwiftUI
import MomoCore

struct SettingsView: View {
    @ObservedObject var state: MomoState
    private var finish: MacBookFinish { state.finish }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: state.openMenu) {
                    HugeIcon(.back, size: 11)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                .accessibilityLabel("Back to Curves")
                .help("Back to Curves")

                Text("Settings")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(finish.primaryInk)
                Spacer()
                Button(action: state.enterStandby) {
                    HugeIcon(.collapse, size: 10.5, lineWidth: 2)
                }
                .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                .accessibilityLabel("Collapse")
                .help("Collapse")
            }
            .padding(.horizontal, 13)
            .padding(.top, 9)
            .padding(.bottom, 7)

            VStack(alignment: .leading, spacing: 0) {
                row("Delivery") { deliveryControl }
                hint(state.preferences.deliveryMode == .copyOnly
                     ? "Copies drawings and curves to the clipboard."
                     : "Pastes drawings and curves into the active app.")

                Spacer()
                row("Format") {
                    selectionMenu(ClipboardCopyFormat.allCases, selected: state.preferences.copyFormat,
                                  title: \.displayTitle) { state.preferences.copyFormat = $0 }
                }
                Spacer()
                row("Finish") {
                    FinishSwatches(state: state, compact: false)
                }
                Spacer()
                row("Trigger") {
                    selectionMenu(HotkeyChoice.allCases, selected: state.hotkeyChoice,
                                  title: \.displayTitle, select: state.selectHotkey)
                }
                hint("Hold to draw / Tap for curves")
                Spacer()
                row("Codebase") {
                    Button(state.isImportingCodebase ? "Scanning..." : "Import Repo") {
                        state.importFromCodebasePanel()
                    }
                    .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                    .disabled(state.isImportingCodebase)
                    .help("Scan a repository for easing curves and spring presets")
                }
                if !state.codebaseImportStatus.isEmpty {
                    hint(state.codebaseImportStatus)
                } else {
                    hint("Scans CSS, JS/TS, SwiftUI, and token files.")
                }
                Spacer()
                row("Permissions") {
                    if state.isAccessibilityGranted {
                        HStack(spacing: 5) {
                            FactMachineCheckShape()
                                .stroke(finish.checkInk, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                                .frame(width: 12, height: 12)
                            Text("Accessibility Ready")
                                .foregroundStyle(finish.primaryInk.opacity(0.8))
                        }
                    } else {
                        Text("Accessibility")
                            .foregroundStyle(finish.secondaryInk)
                        Button("Grant", action: HotkeyAndGestureGuard.openAccessibilitySettings)
                            .buttonStyle(MotionKeycapStyle(finish: finish, compact: true))
                    }
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(finish.primaryInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .background(EtchedGlassSurface(finish: finish, cornerRadius: 12))
            .padding([.horizontal, .bottom], 7)
        }
        .onChange(of: state.preferences) { _, preferences in
            try? preferences.save()
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 11.5, weight: .semibold))
            Spacer(minLength: 0)
            content()
        }
        .frame(minHeight: 28)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(finish.secondaryInk)
            .lineLimit(1)
            .padding(.top, 5)
    }

    private var deliveryControl: some View {
        HStack(spacing: 0) {
            ForEach(OutputDeliveryMode.allCases, id: \.self) { mode in
                let selected = mode == state.preferences.deliveryMode
                Button {
                    withAnimation(MotionCurves.hoverSpring) { state.preferences.deliveryMode = mode }
                } label: {
                    Text(mode == .copyOnly ? "Copy Only" : mode.displayTitle)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? finish.primaryInk : finish.secondaryInk)
                        .frame(width: 82, height: 24)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(LinearGradient(colors: [finish.keycapFaceTop, finish.keycapFaceBottom],
                                                         startPoint: .top, endPoint: .bottom))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(finish.keycapInnerTop, lineWidth: 0.5))
                                    .shadow(color: finish.keycapDropShadow, radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(TactilePressStyle())
                .accessibilityLabel(mode.displayTitle)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(finish.recessedCapsuleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func selectionMenu<Option: Hashable>(_ options: [Option], selected: Option,
                                                  title: KeyPath<Option, String>, select: @escaping (Option) -> Void) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button { select(option) } label: {
                    if option == selected {
                        Label(option[keyPath: title], systemImage: "checkmark")
                    } else {
                        Text(option[keyPath: title])
                    }
                }
            }
        } label: {
            Text(selected[keyPath: title])
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .menuIndicator(.visible)
        .padding(.horizontal, 10)
        .frame(width: 136, height: 26)
        .background(finish.recessedCapsuleFill, in: Capsule())
        .environment(\.colorScheme, finish.isLightFinish ? .light : .dark)
    }
}

struct FinishSwatches: View {
    @ObservedObject var state: MomoState
    let compact: Bool

    var body: some View {
        let size: CGFloat = compact ? 15 : 22
        let dot: CGFloat = compact ? 10.5 : 16
        HStack(spacing: 6) {
            ForEach([MacBookFinish.spaceBlack, .spaceGray, .midnight, .starlight, .silver]) { finish in
                let selected = state.finish == finish
                Button {
                    withAnimation(MotionCurves.hoverSpring) { state.selectFinish(finish) }
                } label: {
                    Circle()
                        .fill(finish.swatchColor)
                        .overlay(Circle().strokeBorder(Color.white.opacity(finish.isLightFinish ? 0.55 : 0.22), lineWidth: 0.6))
                        .frame(width: dot, height: dot)
                        .frame(width: size, height: size)
                        .overlay(Circle().strokeBorder(state.finish.primaryInk.opacity(selected ? 0.75 : 0), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(TactilePressStyle())
                .accessibilityLabel(finish.displayTitle)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(finish.displayTitle)
            }
        }
    }
}

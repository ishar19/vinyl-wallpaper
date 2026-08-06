import AppKit
import SwiftUI

/// Everything the panel shows and the callbacks it fires. The delegate owns the
/// behaviour; this just carries state across the SwiftUI boundary.
final class PanelState: ObservableObject {
    @Published var title = "Nothing playing"
    @Published var subtitle = ""
    @Published var cover: NSImage?
    @Published var playing = false
    @Published var spin = true
    @Published var needle = true
    @Published var lyrics = true
    @Published var theme: Theme = .walnut
    @Published var medium: Medium = .vinyl
    @Published var placement: ScenePlacement = .full
    @Published var lyricPlacement: LyricPlacement = .auto
    @Published var lyricSize: LyricSize = .medium
    @Published var fontLabel = "Theme default"
    @Published var launchAtLogin = false
    @Published var active = true

    var onSpin: (Bool) -> Void = { _ in }
    var onNeedle: (Bool) -> Void = { _ in }
    var onLyrics: (Bool) -> Void = { _ in }
    var onTheme: (Theme) -> Void = { _ in }
    var onMedium: (Medium) -> Void = { _ in }
    var onPlacement: (ScenePlacement) -> Void = { _ in }
    var onChooseWallpaper: () -> Void = {}
    var onLyricPlacement: (LyricPlacement) -> Void = { _ in }
    var onLyricSize: (LyricSize) -> Void = { _ in }
    var onChooseFont: () -> Void = {}
    var onResetFont: () -> Void = {}
    var onLaunchAtLogin: (Bool) -> Void = { _ in }
    var onRedraw: () -> Void = {}
    var onToggleActive: () -> Void = {}
    var onQuit: () -> Void = {}
}

/// A small window with the same controls as the menu bar — the way in when the menu
/// bar is full and macOS has hidden the status item.
final class ControlPanel: NSObject, NSWindowDelegate {
    let state = PanelState()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 430),
                styleMask: [.titled, .closable],
                backing: .buffered, defer: false)
            window.title = "Vinyl Wallpaper"
            window.isMovableByWindowBackground = true
            let host = NSHostingView(rootView: PanelView(state: state))
            window.setContentSize(host.fittingSize)
            window.contentView = host
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        // Give ourselves a Dock icon while the panel is up, so it can be switched to.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Back to a menu-bar-only app.
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }
}

private struct PanelView: View {
    @ObservedObject var state: PanelState

    var body: some View {
        VStack(spacing: 16) {
            artwork

            VStack(spacing: 3) {
                Text(state.title)
                    .font(.system(size: 14, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if !state.subtitle.isEmpty {
                    Text(state.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity)

            Divider()

            // A dropdown rather than a segmented control: five themes no longer fit
            // across 320pt without truncating the longer names.
            HStack {
                Text("Turntable")
                Spacer()
                Picker("", selection: Binding(get: { state.placement },
                                              set: { state.placement = $0
                                                     state.onPlacement($0) })) {
                    ForEach(ScenePlacement.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            .font(.system(size: 12))
            .controlSize(.small)

            HStack {
                Text("Playing on")
                Spacer()
                Picker("", selection: Binding(get: { state.medium },
                                              set: { state.medium = $0; state.onMedium($0) })) {
                    ForEach(Medium.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            .font(.system(size: 12))
            .controlSize(.small)

            HStack {
                Text("Background")
                Spacer()
                Picker("", selection: Binding(get: { state.theme },
                                              set: { state.theme = $0; state.onTheme($0) })) {
                    ForEach(Theme.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            .font(.system(size: 12))
            .controlSize(.small)

            HStack {
                Text("Lyrics at")
                Spacer()
                Picker("", selection: Binding(get: { state.lyricPlacement },
                                              set: { state.lyricPlacement = $0
                                                     state.onLyricPlacement($0) })) {
                    ForEach(LyricPlacement.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()

                Picker("", selection: Binding(get: { state.lyricSize },
                                              set: { state.lyricSize = $0
                                                     state.onLyricSize($0) })) {
                    ForEach(LyricSize.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()
            }
            .font(.system(size: 12))
            .controlSize(.small)

            HStack(spacing: 6) {
                Text("Font")
                Spacer()
                Button(state.fontLabel) { state.onChooseFont() }
                    .buttonStyle(.link)
                    .lineLimit(1)
                if state.fontLabel != "Theme default" {
                    Button {
                        state.onResetFont()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .help("Back to the theme's font")
                }
            }
            .font(.system(size: 12))
            .controlSize(.small)

            VStack(alignment: .leading, spacing: 10) {
                // Bindings that notify on write, rather than onChange — that spelling
                // differs between macOS 13 and 14.
                Toggle("Spin the record", isOn: binding(\.spin, state.onSpin))
                Toggle("Follow the needle", isOn: binding(\.needle, state.onNeedle))
                Toggle("Show lyrics", isOn: binding(\.lyrics, state.onLyrics))
                Toggle("Open at Login", isOn: binding(\.launchAtLogin, state.onLaunchAtLogin))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 8) {
                Button("Choose my wallpaper…") { state.onChooseWallpaper() }
                    .frame(maxWidth: .infinity)
                Button("Redraw now") { state.onRedraw() }
                    .frame(maxWidth: .infinity)
                Button(state.active ? "Restore previous wallpaper" : "Put the record back on") {
                    state.onToggleActive()
                }
                .frame(maxWidth: .infinity)
                Button("Quit Vinyl Wallpaper") { state.onQuit() }
                    .frame(maxWidth: .infinity)
            }

            Text("Also lives in the menu bar — if you can't see the disc icon there, "
                 + "your menu bar is full.")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(EdgeInsets(top: 18, leading: 20, bottom: 16, trailing: 20))
        .frame(width: 320)
    }

    private func binding(_ key: ReferenceWritableKeyPath<PanelState, Bool>,
                         _ notify: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: { state[keyPath: key] },
                set: { state[keyPath: key] = $0; notify($0) })
    }

    private var artwork: some View {
        ZStack {
            if let cover = state.cover {
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
                Image(systemName: "opticaldisc")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 150, height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: state.playing ? "play.fill" : "pause.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .padding(5)
                .background(.black.opacity(0.55), in: Circle())
                .padding(6)
        }
    }
}

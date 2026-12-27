import SwiftUI
import Cocoa

struct Shelf: View {
    @ObservedObject var controller: TuckController
    var body: some View {
        let active = controller.activeNames
        HStack(spacing: 6) {
            if !active.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 4), count: min(8, active.count)), spacing: 6) {
                    ForEach(active, id: \.self) { name in
                        Button { controller.openItem(name) } label: {
                            Image(nsImage: controller.shortcut(name)).renderingMode(.template).resizable().scaledToFit()
                                .frame(width: 28, height: 28)
                                .frame(width: 36, height: 36).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
                    }
                }.frame(width: CGFloat(min(8,active.count) * 42))
            }
            if controller.tuckFocus {
                Button { controller.showFocusIcon() } label: {
                    Image(systemName: "moon.fill").font(.system(size: 18)).frame(width: 30, height: 36)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Restore normal Focus icon visibility")
                    .accessibilityLabel("Show Focus icon")
            }
            Divider().frame(height: 22)
            Button { controller.expand() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 21, height: 28).contentShape(Rectangle()) }
                .help("Show all icons").accessibilityLabel("Show all icons")
            Button { controller.closePanelAndChoose() } label: { Image(systemName: "slider.horizontal.3").frame(width: 21, height: 28).contentShape(Rectangle()) }
                .help("Choose icons").accessibilityLabel("Choose icons")
        }.buttonStyle(.borderless).fixedSize().padding(12).onExitCommand { controller.closePanel() }
    }
}

/// Observe the material here so dragging the slider never rebuilds the
/// application list or reloads app icons.
private struct GlassControl: View {
    @ObservedObject var glass: GlassBand
    @Environment(\.accessibilityReduceTransparency) private var reduced

    var body: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Liquid Glass").fontWeight(.medium)
                Text("Both modes").font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text("Clear").font(.callout).foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(glass.frost.percent) }, set: glass.setFrost),
                   in: 0...100, onEditingChanged: glass.editing) {
                Text("Liquid Glass frost for both modes")
            }.labelsHidden().frame(width: 155)
                .accessibilityValue(Text("\(glass.frost.percent)% frosted"))
            Text("Frosted").font(.callout).foregroundStyle(.secondary)
            Text("\(glass.frost.percent)%").monospacedDigit().frame(width: 41, alignment: .trailing)
        }
        .help("Adjust the glass behind the Floating Bar and around the icons in Show / Hide.")
        .onDisappear { glass.editing(false) }
        if reduced {
            Text("Reduce Transparency is on. Your choice is saved for when glass is available.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ChooserView: View {
    @ObservedObject var c: TuckController
    private var selected: [String] { c.names.filter(matches) }
    private var available: [String] { c.rows.filter { !c.names.contains($0) && matches($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tuck").font(.title2.bold())
                    Text("Choose which icons to tuck").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if c.connected {
                    HStack(spacing: 6) {
                        Circle().fill(c.message.hasPrefix("Check") ? Color.orange : Color.green).frame(width: 7, height: 7)
                        Text(c.message).font(.callout).lineLimit(2).help(c.message)
                    }.padding(.horizontal, 11).padding(.vertical, 6).background(.quaternary, in: Capsule())
                }
            }
            if !c.connected { connectionCard }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("On click").fontWeight(.medium)
                    Spacer()
                    Picker("On click", selection: $c.floating) {
                        Text(ClickAction.bar.rawValue).tag(true)
                        Text(ClickAction.toggle.rawValue).tag(false)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 272)
                }
                Text(c.floating ? "Option-click to show or hide all tucked icons." : "Click once to show tucked icons, then again to hide them.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if c.connected || !c.names.isEmpty {
                GlassControl(glass: c.glass)
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find an app", text: $c.query).textFieldStyle(.plain)
                    if !c.query.isEmpty {
                        Button { c.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }.padding(9).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                List {
                    if !selected.isEmpty {
                        Section("Saved  ·  \(selected.count)") {
                            ForEach(selected, id: \.self) { name in row(name, true) }
                                .onMove { if c.query.isEmpty { c.reorder(from: $0, to: $1) } }
                                .moveDisabled(!c.query.isEmpty)
                        }
                    }
                    if c.connected && !available.isEmpty {
                        Section("Other apps") {
                            ForEach(available, id: \.self) { name in row(name, false) }
                        }
                    }
                }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        if selected.isEmpty && (!c.connected || available.isEmpty) {
                            Text("No matching apps").foregroundStyle(.secondary)
                        }
                    }
                if c.connected {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 9) {
                            Image(systemName: "capsule").frame(width: 18)
                            Text("Keep icons together beside Tuck").fontWeight(.medium)
                            Spacer()
                            if c.layoutEnabled {
                                Toggle("Group icons", isOn: Binding(get: { c.layoutEnabled }, set: { c.setLayoutEnabled($0) }))
                                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            } else {
                                Button("Choose File…") { c.setLayoutEnabled(true) }.controlSize(.small)
                            }
                        }.help("Allow only com.apple.MenuBar.plist. Turn off to forget layout access. Existing icon positions stay as arranged.")
                        if let hint = c.layoutHint {
                            Text(hint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 9) {
                            Image(systemName: "moon.fill").frame(width: 18)
                            Text("Tuck the Focus icon").fontWeight(.medium)
                            Spacer()
                            Toggle("Tuck the Focus icon", isOn: Binding(get: { c.tuckFocus }, set: { c.selectFocus($0) }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }.help("Only the menu bar icon changes. Show All restores your original setting. Your Focus mode stays the same.")
                        if let warning = c.focusWarning {
                            Text(warning).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Image(systemName: "lock").frame(width: 18)
                            Text("macOS manages Live Activities, microphone, camera and protection indicators.")
                                .fixedSize(horizontal: false, vertical: true)
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    HStack {
                        if c.floating { Button(c.barVisible ? "Close Bar" : "Open Bar") { c.primaryClick() } }
                        Spacer()
                        Button(c.isCollapsed ? "Show All" : "Hide Again") { c.primaryClick(option: c.floating) }
                            .buttonStyle(.borderedProminent)
                    }.disabled(!c.canToggle)
                }
            } else { Spacer() }
        }.padding(20).frame(width: 480, height: c.connected || !c.names.isEmpty ? 646 : 290)
    }

    private var connectionCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(c.connection.title).font(.headline)
                Text(c.connection.detail)
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let action = c.connection.action {
                Button(action) { c.connect() }.buttonStyle(.borderedProminent)
            } else { ProgressView().controlSize(.small) }
        }.padding(13).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func matches(_ name: String) -> Bool { c.query.isEmpty || name.localizedCaseInsensitiveContains(c.query) }
    private func row(_ name: String, _ tucked: Bool) -> some View {
        HStack(spacing: 10) {
            if tucked && c.query.isEmpty {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("Drag to reorder")
            }
            Image(nsImage: c.icon(name)).resizable().frame(width: 23, height: 23)
            Text(name)
            Spacer()
            if c.connected {
                if !c.rows.contains(name) { Text("Not active").font(.caption).foregroundStyle(.secondary) }
                Toggle(name, isOn: Binding(get: { tucked }, set: { c.select(name, $0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }.padding(.vertical, 4)
    }
}

private final class ChooserWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class ChooserWindowController: NSWindowController {
    init(controller: TuckController) {
        let window = ChooserWindow(contentViewController: NSHostingController(rootView: ChooserView(c: controller)))
        window.title = "Tuck"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }
    required init?(coder: NSCoder) { fatalError() }
}

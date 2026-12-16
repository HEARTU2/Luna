import AppKit
import LunaCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Bindable var model: LunaModel
    @State private var dropTargeted = false
    @State private var headerProgress: CGFloat = 0
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Color.clear.frame(height: isSearchIdle ? 195 : 112)
                    if isSearchIdle {
                        if model.apps.isEmpty {
                            Group {
                                if !model.scanned {
                                    ProgressView().controlSize(.small).accessibilityLabel("Reading installed apps")
                                } else {
                                    Text(model.incompleteInventory ? "Some application folders couldn’t be read." : "Your library is ready. Search for an app to get started.")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity).padding(.top, 18)
                        } else {
                            InstalledSection(model: model)
                        }
                    } else {
                        SearchResults(model: model)
                    }
                }
                .padding(.horizontal, 28).padding(.bottom, isSearchIdle && !model.apps.isEmpty ? 144 : 24)
                .background(ScrollObserver(progress: $headerProgress))
            }
            let progress = !isSearchIdle ? 1 : reduceMotion ? (headerProgress >= 0.8 ? 1 : 0) : headerProgress
            VStack(spacing: 0) {
                identity(scale: 1 - 0.52 * progress, descriptionOpacity: 1 - progress)
                    .padding(.top, 28 - 20 * progress)
                searchField.padding(.horizontal, 28).padding(.vertical, 8)
            }
            .background(.regularMaterial)
        }
        .tint(lunaAccent(for: colorScheme))
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.openIPA(urls)
        } isTargeted: { dropTargeted = $0 }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.refreshInventory()
                } label: {
                    Label("Refresh Installed Apps", systemImage: "arrow.clockwise")
                }
                .help("Refresh Installed Apps")
                Button {
                    model.sheet = .operations
                } label: {
                    Label("Operation Manager", systemImage: "arrow.down.circle")
                }
                .help("Operation Manager")
                Button {
                    model.chooseIPAFile()
                } label: {
                    Label("Install an IPA", systemImage: "square.and.arrow.down")
                }
                .help("Install an IPA")
                .disabled(model.installationUnavailable || model.installation.busy)
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings")
            }
        }
        .toolbarTitleDisplayMode(.inline)
        .onChange(of: controlActiveState) {
            if controlActiveState == .key { model.refreshInventory() }
        }
        .onChange(of: model.searchFocusRequest) { searchFocused = true }
        .sheet(item: $model.sheet) { sheet in
            sheetContent(sheet).background(AllowsQuit()).tint(lunaAccent(for: colorScheme))
        }
        .alert("Luna", isPresented: Binding(
            get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }
        )) {
            Button("OK") { model.actionError = nil }
        } message: {
            Text(model.actionError ?? "")
        }
        // A short pause lets a closing sheet or alert finish before the next one appears.
        .task(id: model.canPresentReleaseNotice) {
            guard model.canPresentReleaseNotice, await pause() else { return }
            model.presentReleaseNotice()
        }
        .task(id: model.canPresentRepairNotice) {
            guard model.canPresentRepairNotice, await pause() else { return }
            model.presentRepairNotice()
        }
        .task(id: model.canPresentUpdate) {
            guard model.canPresentUpdate, await pause() else { return }
            model.presentPendingUpdate()
        }
    }

    private func pause() async -> Bool {
        (try? await Task.sleep(for: .milliseconds(700))) != nil
    }

    @ViewBuilder private func sheetContent(_ sheet: LunaModel.Sheet) -> some View {
        switch sheet {
        case .welcome:
            WelcomeView(model: model).interactiveDismissDisabled()
        case .installation:
            InstallationView(flow: model.installation, preparation: model.preparation,
                             open: model.open, openStore: model.showInStore,
                             showOperations: { model.sheet = .operations },
                             installedCopy: { id in model.apps.first { $0.bundleID == id } })
                .interactiveDismissDisabled(model.installation.busy)
        case .history:
            HistoryView(model: model)
        case .operations:
            OperationManagerView(model: model)
        case .batch:
            BatchReviewView(model: model)
        case .export:
            ExportInventoryView(model: model)
        case .lunaUpdate(let release):
            LunaUpdateView(model: model, release: release)
        case .listing(let app):
            ListingDetailView(model: model, app: app)
        case .app(let app):
            InstalledDetailView(model: model, app: app)
        }
    }

    private func identity(scale: CGFloat, descriptionOpacity: CGFloat) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 12 * scale) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high)
                    .frame(width: 92 * scale, height: 92 * scale)
                    .accessibilityHidden(true)
                Text("LUNA")
                    .font(.system(size: 57 * scale, weight: .black, design: .default))
                    .tracking(-2 * scale)
                    .accessibilityAddTraits(.isHeader)
            }
            Text("Discover iPhone and iPad apps for your Mac.")
                .font(.callout).foregroundStyle(.secondary)
                .opacity(descriptionOpacity)
                .frame(height: 18 * descriptionOpacity, alignment: .top)
                .clipped()
                .accessibilityHidden(descriptionOpacity < 0.1)
        }
        .frame(maxWidth: .infinity)
    }

    private var isSearchIdle: Bool {
        if case .idle = model.search { return true }
        return false
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("App name or App Store link", text: $model.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityLabel("App name or App Store link")
                .onSubmit(model.submitSearch)
                .onExitCommand { model.query = "" }
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            StorefrontPicker(selection: $model.storefront, showLabel: false)
                .frame(width: 140)
            Button("Search", action: model.submitSearch)
                .buttonStyle(.borderedProminent)
                .disabled(model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(
                searchFocused ? lunaAccent(for: colorScheme) : Color(nsColor: .separatorColor),
                lineWidth: searchFocused ? 2 : 1
            )
        }
    }
}

/// AppKit refuses Quit while any sheet is up. This lets the request reach `applicationShouldTerminate`,
/// where Luna asks before interrupting its own work and removes temporary copies.
private struct AllowsQuit: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

/// The rounded list used by search results and installed apps.
struct CardList<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().padding(.horizontal, 14) }
                content(item).padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
    }
}

private struct ScrollObserver: NSViewRepresentable {
    @Binding var progress: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(progress: $progress) }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { context.coordinator.attach(view.enclosingScrollView) }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.progress = $progress
        DispatchQueue.main.async { context.coordinator.attach(view.enclosingScrollView) }
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.detach() }

    @MainActor final class Coordinator {
        var progress: Binding<CGFloat>
        private weak var clip: NSClipView?
        private var observer: NSObjectProtocol?
        init(progress: Binding<CGFloat>) { self.progress = progress }
        func attach(_ scroll: NSScrollView?) {
            guard let clip = scroll?.contentView, self.clip !== clip else { return }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            self.clip = clip
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self, weak clip] _ in
                guard let self, let clip else { return }
                MainActor.assumeIsolated { self.progress.wrappedValue = min(1, max(0, clip.bounds.origin.y / 120)) }
            }
        }
        func detach() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            clip = nil
        }
    }
}

func lunaAccent(for scheme: ColorScheme) -> Color {
    switch scheme {
    case .dark: Color(red: 0.69, green: 0.64, blue: 0.98)
    default: Color(red: 0.40, green: 0.36, blue: 0.82)
    }
}

struct StorefrontPicker: View {
    @Binding var selection: Storefront
    var showLabel = true
    private static let regions = Storefront.supported.sorted {
        $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }

    private var picker: some View {
        Picker("App Store country", selection: $selection) {
            ForEach(Self.regions, id: \.self) { Text($0.name).tag($0) }
            if !Self.regions.contains(selection) { Text(selection.name).tag(selection) }
        }
    }

    var body: some View {
        Group {
            if showLabel { picker } else { picker.labelsHidden() }
        }
        .accessibilityLabel("App Store storefront")
        .help("Choose the App Store country for searches by name and update checks")
    }
}

struct FocusableDetailsButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.plain)
            .focusable(interactions: .activate)
            .focused($focused)
            .onKeyPress(.return) { activate() }
            .onKeyPress(.space) { activate() }
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(lunaAccent(for: scheme), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }

    private func activate() -> KeyPress.Result {
        action()
        return .handled
    }
}

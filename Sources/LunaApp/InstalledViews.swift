import AppKit
import LunaCore
import SwiftUI

struct InstalledSection: View {
    @Bindable var model: LunaModel
    @State private var pendingTrash: InstalledApp?

    var body: some View {
        if !model.apps.isEmpty {
            let visible = model.visibleApps
            let newer = visible.filter { model.update(for: $0) != nil }
            let others = visible.filter { model.update(for: $0) == nil }
            VStack(alignment: .leading, spacing: 10) {
                // The controls move below the title when the window is too narrow for one row.
                ViewThatFits(in: .horizontal) {
                    HStack {
                        header("Installed Apps · \(model.apps.count)").fixedSize()
                        Spacer()
                        listControls
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        header("Installed Apps · \(model.apps.count)")
                        HStack { listControls }
                    }
                }
                if model.sort == .storage && model.measuringStorage {
                    ProgressView("Measuring bundle storage…").controlSize(.small)
                }
                if model.incompleteInventory { note("Some application folders couldn’t be read.") }
                if let error = model.versionError {
                    note(error)
                } else if let report = model.currentReport, !model.checkingVersions {
                    let checked = report.checkedAt.formatted(date: .abbreviated, time: .shortened)
                    note("\(report.summary(applicable: model.updatableCount)) Checked \(checked).")
                }
                // A filter that is in use stays visible, even if the list has since become short.
                if model.apps.count > 8 || !model.installedFilter.isEmpty {
                    TextField("Filter installed apps", text: $model.installedFilter)
                        .textFieldStyle(.roundedBorder)
                }
                if !newer.isEmpty {
                    CardList(items: newer, content: row)
                    if !others.isEmpty { header("Installed").padding(.top, 8) }
                }
                if !others.isEmpty { CardList(items: others, content: row) }
                if visible.isEmpty { note("No installed apps match the filter.") }
            }
            .trashConfirmation($pendingTrash, model: model)
        }
    }

    @ViewBuilder private var listControls: some View {
        if model.checkingVersions {
            ProgressView().controlSize(.small).accessibilityLabel("Checking catalog versions")
        }
        if model.apps.count > 1 {
            Picker("Sort by", selection: $model.sort) {
                ForEach(LunaModel.Sort.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
        }
        Button("Check for App Updates") { model.checkVersions() }
            .fixedSize()
            .disabled(model.isFixture || model.checkingVersions || model.batchRunning)
        if !model.batchCandidates.isEmpty {
            Button("Update All…") { model.sheet = .batch }
                .fixedSize()
                .disabled(!model.canStartBatch && !model.isFixture)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    private func row(_ app: InstalledApp) -> some View {
        let update = model.update(for: app)
        return HStack(spacing: 12) {
            FocusableDetailsButton {
                model.sheet = .app(app)
            } label: {
                HStack(spacing: 12) {
                    AppIcon(app: app, size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(app.name).fontWeight(.medium).lineLimit(1)
                            if app.isProtected {
                                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                                    .help("Protected. Luna won’t replace or remove it.")
                                    .accessibilityLabel("Protected")
                            }
                        }
                        if let version = app.version {
                            Text(update.map { "Installed \(version) · Listed \($0.listedVersion)" } ?? "Version \(version)")
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let update {
                            Text(update.guidance.summary)
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 12)
                }.contentShape(Rectangle())
            }
            .accessibilityLabel("Details for \(app.name)")
            if model.sort == .storage {
                let size = model.bundleSizes[app.id].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
                Text(size ?? "—").font(.callout).foregroundStyle(.secondary)
                    .accessibilityLabel(size.map { "Bundle storage \($0)" } ?? "Bundle storage unavailable")
            }
            if update != nil {
                Button("Update") { model.startUpdate(app) }.disabled(model.installation.busy || model.installationUnavailable)
            } else {
                Button("Open") { model.open(app) }.accessibilityLabel("Open \(app.name)")
            }
            Menu {
                Button("Open") { model.open(app) }
                Button("Get Info") { model.sheet = .app(app) }
                Button("Reveal in Finder") { model.reveal(app) }
                if app.canUpdateFromPackage {
                    Button("Update from IPA…") { model.updateFromIPA(app) }.disabled(model.installation.busy || model.installationUnavailable)
                }
                if app.canMoveToTrash {
                    Divider()
                    Button("Move to Trash…", role: .destructive) { pendingTrash = app }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("More actions for \(app.name)")
        }
        .contextMenu {
            Button("Open") { model.open(app) }
            Button("Get Info") { model.sheet = .app(app) }
            Button("Reveal in Finder") { model.reveal(app) }
            if update != nil {
                Button("Update") { model.startUpdate(app) }
                    .disabled(model.installation.busy || model.installationUnavailable)
            }
            if app.canUpdateFromPackage {
                Button("Update from IPA…") { model.updateFromIPA(app) }
                    .disabled(model.installation.busy || model.installationUnavailable)
            }
            if let url = update?.storeURL {
                Button("View in App Store") { model.showInStore(url) }
            }
            Button("Copy Identifier") { copy(app.bundleID) }
            if app.canMoveToTrash {
                Divider()
                Button("Move to Trash…", role: .destructive) { pendingTrash = app }
            }
        }
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .help(label)
            .accessibilityLabel(label)
    }
}

@MainActor private func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

struct AppIcon: View {
    let app: InstalledApp
    let size: CGFloat

    var body: some View {
        if app.bundleID.hasPrefix("app.luna.local.fixture.open.") {
            FixtureArtwork(name: app.name, size: size)
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundleURL.path))
                .resizable().frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

private extension View {
    func trashConfirmation(_ app: Binding<InstalledApp?>, model: LunaModel,
                           then: @escaping @MainActor () -> Void = {}) -> some View {
        confirmationDialog(
            "Move \(app.wrappedValue?.name ?? "this app") to Trash?",
            isPresented: Binding(get: { app.wrappedValue != nil }, set: { if !$0 { app.wrappedValue = nil } }),
            presenting: app.wrappedValue
        ) { target in
            Button("Move to Trash", role: .destructive) {
                model.trash(target)
                then()
            }
        } message: { target in
            Text("From \(target.bundleURL.deletingLastPathComponent().path(percentEncoded: false)). Luna moves only the app, and makes no promise about its saved data.")
        }
    }
}

struct InstalledDetailView: View {
    let model: LunaModel
    let app: InstalledApp
    @State private var size: String?
    @State private var editingNote = false
    @State private var noteDraft = ""
    @State private var noteError = false
    @State private var pendingTrash: InstalledApp?
    @State private var confirmUnprotect = false
    @State private var showSignInHelp = false
    @Environment(\.dismiss) private var dismiss

    /// The latest reading of this app, so a change made here takes effect in this sheet.
    private var current: InstalledApp {
        model.apps.first { $0.bundleURL == app.bundleURL } ?? app
    }

    var body: some View {
        let app = current
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                AppIcon(app: app, size: 64)
                Text(app.name).font(.title2.weight(.semibold)).lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                        row("Version", app.version ?? "Unknown")
                        row("App bundle", size ?? "Measuring…")
                        row("App data", "Unavailable")
                        row("Compatibility", model.launchObserved(app) ? "Process launch observed in this session" : "Installed · runtime untested")
                        row("Protection", app.isProtected ? "Protected" : "Changes allowed with confirmation")
                    }
                    Text("Mobile apps may have limited sign-in, notifications, iCloud or hardware support.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let update = model.update(for: app) {
                        Text("Version \(update.listedVersion) is listed. \(update.guidance.summary)").font(.callout)
                    }
                    Text("Compatibility Notes").font(.headline).accessibilityAddTraits(.isHeader)
                    if editingNote {
                        TextEditor(text: $noteDraft)
                            .frame(minHeight: 62)
                            .accessibilityLabel("Local compatibility note")
                        HStack {
                            Button("Cancel") { editingNote = false }
                            Button("Save Note") {
                                noteError = !model.saveCompatibilityNote(noteDraft, for: app)
                                editingNote = noteError
                            }
                            .disabled(noteDraft.count > 2_000)
                        }
                        if noteError { Text("Luna couldn’t save the note.").foregroundStyle(.secondary) }
                    } else {
                        let note = model.compatibilityNote(for: app)
                        if !note.isEmpty { Text(note).textSelection(.enabled) }
                        Button(note.isEmpty ? "Add Note…" : "Edit Note…") {
                            noteDraft = note
                            noteError = false
                            editingNote = true
                        }
                    }
                    Toggle("Protect from replacement and removal", isOn: Binding(
                        get: { model.protectedApps.contains(app.bundleID) },
                        set: { protect in
                            if protect { model.setProtection(true, for: app) }
                            else { confirmUnprotect = true }
                        }
                    ))
                    .disabled(model.installation.busy || model.installationUnavailable)
                    DisclosureGroup("Technical Details") {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                            row("Build", app.build ?? "Unknown")
                            row("Identifier", app.bundleID)
                            row("Added", app.added.formatted(date: .abbreviated, time: .shortened))
                            row("Location", app.bundleURL.path(percentEncoded: false))
                        }
                        .padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Reveal in Finder") { model.reveal(app) }
                Menu("More Actions") {
                    Button("Copy Identifier") { copy(app.bundleID) }
                    Button("Troubleshoot Sign-In…") { showSignInHelp = true }
                    if let update = model.update(for: app), let url = update.storeURL {
                        Button("Update…") { model.startUpdate(app) }.disabled(model.installation.busy || model.installationUnavailable)
                        Button("View in App Store") { model.showInStore(url) }
                    }
                    if app.canUpdateFromPackage {
                        Button("Update from IPA…") { model.updateFromIPA(app) }.disabled(model.installation.busy || model.installationUnavailable)
                    }
                }
            }
            HStack {
                if app.canMoveToTrash {
                    Button("Move to Trash…", role: .destructive) { pendingTrash = app }
                        .disabled(model.movingToTrash)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open") {
                    model.open(app)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 510, height: 406)
        .trashConfirmation($pendingTrash, model: model) { dismiss() }
        .confirmationDialog("Allow Luna to change \(app.name)?", isPresented: $confirmUnprotect) {
            Button("Remove Protection", role: .destructive) { model.setProtection(false, for: app) }
        } message: {
            Text("Luna will then offer to update it or move it to Trash, asking you each time.")
        }
        .sheet(isPresented: $showSignInHelp) {
            SignInHelpView()
        }
        .task(id: StorageIdentity(app: app)) {
            size = nil
            let bytes = await model.size(of: app)
            guard !Task.isCancelled else { return }
            size = bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Unavailable"
        }
    }

    private struct StorageIdentity: Hashable {
        let path: URL
        let version: String?
        let build: String?

        init(app: InstalledApp) {
            path = app.bundleURL
            version = app.version
            build = app.build
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SignInHelpView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Troubleshoot Sign-In").font(.title2.weight(.semibold))
            Text("If an app opens an empty browser, shows no authentication window, or appears unresponsive after Sign In, these manual steps may help. The cause and outcome vary by app and macOS version.")
            Button("Test Sign-In Using Safari…") { testing = true }
            Text("Luna can monitor the effective HTTP and HTTPS handlers while you choose Safari and restore your browser in System Settings.")
            Text("Refresh authentication").font(.headline)
            Text("Save your work and consider restarting your Mac, then try again. Restarting can interrupt other sign-ins. Luna does not restart the system authentication broker; macOS does not provide a documented public restart contract for it.")
            Text("Luna does not inspect sign-in addresses or credentials. These steps do not guarantee authentication.")
                .foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(width: 500)
        .sheet(isPresented: $testing) { BrowserTestView() }
    }
}

struct HistoryView: View {
    let model: LunaModel
    @State private var confirmClear = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Installation History").font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if model.history.isEmpty {
                Text("Installations, updates and removals made through Luna appear here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.history) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text([entry.name, entry.version].compactMap { $0 }.joined(separator: " "))
                            Text("\(entry.event.title) · \(entry.source.title)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                        if entry.event != .movedToTrash {
                            Button(model.apps.contains { $0.bundleID == entry.bundleID } ? "Update" : "Install Again") {
                                Task { await model.reinstall(entry) }
                            }
                            .disabled(model.installation.busy || model.installationUnavailable)
                        }
                    }
                }
            }
            HStack {
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .disabled(model.history.isEmpty)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 480, height: 400)
        .confirmationDialog("Clear installation history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("Installed apps are not affected. This can’t be undone.")
        }
    }
}

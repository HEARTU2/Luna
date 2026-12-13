import AppKit
import LunaCore
import SwiftUI

struct WelcomeView: View {
    private enum Step: CaseIterable {
        case welcome, system, preparation, done

        var title: String {
            switch self {
            case .welcome: "Welcome to Luna"
            case .system: "Check this Mac"
            case .preparation: "Set up installation"
            case .done: "Explore Luna"
            }
        }

        var detail: String {
            switch self {
            case .welcome: "Find and manage iPhone and iPad apps from a single window."
            case .system: "Luna checks what this Mac needs. Anything marked to do is explained in the next step."
            case .preparation: "Luna sets up its two tools by itself. Then sign in with your Apple Account and create this Mac’s enrollment, which takes an administrator password once. Each step says what to do."
            case .done: "Search by name or paste an App Store link. Find installed apps and their compatibility information below search."
            }
        }

        var symbol: String {
            switch self {
            case .welcome: "sparkle"
            case .preparation: "wrench.and.screwdriver"
            case .system: "laptopcomputer"
            case .done: "checkmark.circle"
            }
        }

        var nextLabel: String {
            switch self {
            case .welcome: "Get Started"
            case .done: "Open Luna"
            case .preparation, .system: "Continue"
            }
        }
    }

    @Bindable var model: LunaModel
    @State private var step = UIFixture.welcomeStep
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let current = Step.allCases[step]
        VStack(spacing: 16) {
            if current == .welcome, let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 96, height: 96)
                    .accessibilityHidden(true)
            } else if current != .preparation {
                Image(systemName: current.symbol)
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(.tint)
                    .frame(height: 96)
                    .accessibilityHidden(true)
            }
            Text(current.title).font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(current.detail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .fixedSize(horizontal: false, vertical: true)
            if current == .preparation {
                // Tall enough to show every row, enrollment last, in the window's default size.
                PrepScroll(preparation: model.preparation)
                    .frame(maxHeight: 320)
            }
            if current == .system {
                if let readiness = model.preparation.readiness {
                    SetupChecklist(readiness: readiness)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            HStack {
                if step > 0 && !model.preparation.busy { Button("Back") { step -= 1 } }
                if current == .preparation && !model.preparation.isReady {
                    Button("Set Up Later") { step += 1 }
                        .disabled(model.preparation.busy)
                }
                Button(current.nextLabel) {
                    if current == .done { model.finishWelcome() } else { step += 1 }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled((current == .preparation && (!model.preparation.isReady || model.preparation.busy)) ||
                          (current == .system && !PreparationModel.compatibleMac))
            }
            .padding(.top, 4)
        }
        .padding(30)
        .frame(width: 520)
        .task { model.preparation.checkReadiness() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.preparation.checkReadiness()
        }
        .tint(lunaAccent(for: colorScheme))
    }
}

private struct PrepScroll: View {
    let preparation: PreparationModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                PreparationView(preparation: preparation, compact: true)
                    .padding(.horizontal, 4)
            }
            // The guide and failure cards sit below the rows; show them as soon as they appear.
            .onChange(of: helpKey, initial: true) { _, key in
                guard key != nil else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation(.smooth) { proxy.scrollTo(PreparationView.enrollmentHelpID, anchor: .top) }
                }
            }
        }
    }

    private var helpKey: String? {
        if let failure = preparation.enrollmentFailure { return "failure-\(failure.date.timeIntervalSince1970)" }
        return preparation.needsMobileAppFirst ? "guide" : nil
    }
}

enum SettingsTab: String {
    case general, account, installation, updates, software, privacy, advanced, about
    // Accept the 0.3 value long enough to migrate the tab selection.
    case preparation
}

struct SettingsView: View {
    let model: LunaModel
    @AppStorage(Preference.settingsTab) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            preparationPane(.account)
                .tabItem { Label("Apple Account", systemImage: "person.crop.circle") }
                .tag(SettingsTab.account)
            preparationPane(.installation)
                .tabItem { Label("Installation", systemImage: "square.and.arrow.down") }
                .tag(SettingsTab.installation)
            UpdateSettings(model: model)
                .tabItem { Label("App Updates", systemImage: "arrow.clockwise") }
                .tag(SettingsTab.updates)
            SoftwareUpdateSettings(model: model)
                .tabItem { Label("Software Update", systemImage: "arrow.down.app") }
                .tag(SettingsTab.software)
            PrivacySettings(model: model)
                .tabItem { Label("Privacy & Security", systemImage: "hand.raised") }
                .tag(SettingsTab.privacy)
            AdvancedSettings(model: model)
                .tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
                .tag(SettingsTab.advanced)
            AboutSettings(model: model)
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 740, height: 480)
        .onAppear { if tab == .preparation { tab = .installation } }
    }

    private func preparationPane(_ sections: PreparationView.Sections) -> some View {
        ScrollView {
            PreparationView(preparation: model.preparation, compact: true, sections: sections)
                .padding(20)
        }
        .disabled(model.installation.busy || model.batchRunning)
    }
}

private struct AdvancedSettings: View {
    let model: LunaModel
    @State private var confirmClear = false

    var body: some View {
        Form {
            Button("Check Setup") { Task { await model.preparation.refresh() } }
                .disabled(model.preparation.busy || model.isFixture || model.installation.busy)
            Button("Clear Preparation Models…", role: .destructive) { confirmClear = true }
                .disabled(model.preparation.busy || model.preparation.modelCount == 0 || model.installation.busy)
            Text("Clearing models may require preparation the next time you install an app. Preparation needs the saved enrollment, which this build can’t recreate.")
                .foregroundStyle(.secondary)
            if let error = model.preparation.error { Text(error).textSelection(.enabled) }
        }
        .formStyle(.grouped)
        .task { await model.preparation.refresh() }
        .confirmationDialog("Clear Luna’s preparation models?", isPresented: $confirmClear) {
            Button("Clear Models", role: .destructive) { Task { await model.preparation.resetModels() } }
        }
    }
}

private struct AboutSettings: View {
    let model: LunaModel

    var body: some View {
        Form {
            LabeledContent("Version", value: appVersion.name)
            LabeledContent("Build", value: appVersion.build)
            CheckForLunaUpdatesButton(model: model)
            if let slug = model.releases.repository?.slug, let url = URL(string: "https://github.com/\(slug)") {
                Link("Luna on GitHub", destination: url)
            }
            Text("Luna is free software under the GNU General Public License, version 3 or later, with no warranty.")
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
    }
}

private struct GeneralSettings: View {
    @Bindable var model: LunaModel


    var body: some View {
        Form {
            Picker("Appearance", selection: $model.appearance) {
                ForEach(LunaModel.Appearance.allCases) { Text($0.rawValue).tag($0) }
            }
            StorefrontPicker(selection: $model.storefront)
            Text("Used for searches by name and for version checks. An App Store link uses the country in the link.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct UpdateSettings: View {
    @Bindable var model: LunaModel

    var body: some View {
        Form {
            Picker("Check for newer versions", selection: $model.frequency) {
                ForEach(CheckFrequency.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Check when Luna opens", isOn: $model.checksWhenOpened)
            LabeledContent("Last checked") {
                if let date = model.currentReport?.checkedAt {
                    Text(date, format: .dateTime.day().month().hour().minute())
                } else {
                    Text("Never")
                }
            }
            Button("Check Now") { model.checkVersions() }
                .disabled(model.isFixture || model.checkingVersions || model.apps.isEmpty || model.batchRunning)
            Text("App checks run when Luna opens and on the schedule above, and send app identifiers to Apple’s catalog.")
                .font(.callout).foregroundStyle(.secondary)
            Section("Notifications") {
                ForEach(LunaNotifications.Kind.allCases.filter { $0 != .releases || model.releases.isConfigured }) { kind in
                    Toggle(kind.title, isOn: Binding(
                        get: { model.notifications.enabled.contains(kind) },
                        set: { model.notifications.set(kind, enabled: $0) }
                    ))
                    .disabled(model.notifications.requesting || model.isFixture)
                }
                Toggle("Show available app updates in the Dock", isOn: $model.showsDockBadge)
                if let message = model.notifications.message { Text(message).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    let model: LunaModel
    @State private var confirmClear = false

    var body: some View {
        Form {
            Text("Luna has no analytics or crash reporting. It contacts Apple for search, listing details, artwork and version checks, and GitHub to check for Luna updates. Its two preparation tools are included; Luna downloads one from GitHub only if the included copy can’t be set up. Downloads go through ipatool to Apple.")
                .font(.callout)
            Text("On this Mac, Luna keeps preferences, the installed-app registry, a history and the private enrollment snapshot and models. History holds app names, identifiers and versions. An update token, if you save one, is kept in your Keychain.")
                .font(.callout).foregroundStyle(.secondary)
            LabeledContent("History entries", value: "\(model.history.count)")
            Button("Clear History…", role: .destructive) { confirmClear = true }
                .disabled(model.history.isEmpty)
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear installation history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("Installed apps are not affected. This can’t be undone.")
        }
    }
}

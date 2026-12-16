import AppKit
import LunaCore
import SwiftUI

/// Builds the release monitor for this copy of Luna.
@MainActor
enum LunaReleases {
    static func monitor(isFixture: Bool) -> ReleaseMonitor {
        let info = Bundle.main.infoDictionary
        let text = info?["CFBundleShortVersionString"] as? String
        let version = text.flatMap(SemanticVersion.init)
        if isFixture {
            // The preview never reaches GitHub or the Keychain. With the update flag it answers
            // from local sample data.
            let sample = Bundle.main.object(forInfoDictionaryKey: "LunaFixtureUpdate") as? Bool == true
            return ReleaseMonitor(repository: sample ? ReleaseRepository("sample-studio/luna") : nil,
                                  version: version, versionText: text, store: FixtureTokenStore(),
                                  transport: UIFixture.releaseTransport)
        }
        let repository = (info?["LunaReleaseRepository"] as? String).flatMap(ReleaseRepository.init)
        let store = KeychainReleaseTokenStore(
            service: "\(Bundle.main.bundleIdentifier ?? "app.luna.local").release-token",
            account: repository?.slug ?? "unconfigured")
        return ReleaseMonitor(repository: repository, version: version, versionText: text, store: store)
    }
}

/// "v0.6.0" reads as "0.6.0" beside the app name.
func versionName(_ tag: String) -> String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }

struct CheckForLunaUpdatesButton: View {
    let model: LunaModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Check for Luna Updates…") {
            openWindow(id: "luna")
            model.releases.check(.menu)
        }
        .disabled(!model.releases.isConfigured || model.releases.isChecking)
    }
}

/// The alert shown when a newer release exists.
struct LunaUpdateView: View {
    let model: LunaModel
    let release: LunaRelease
    @Environment(\.dismiss) private var dismiss
    /// The update in progress: a label, the overall fraction (download is most of it) and bytes.
    private struct Installing: Equatable {
        var label: String
        var fraction: Double?
        var detail: String?
    }
    @State private var installing: Installing?
    @State private var stepStarted = Date.now
    @State private var failure: String?
    @State private var task: Task<Void, Never>?

    private func install() {
        guard let repository = model.releases.repository, let identifier = Bundle.main.bundleIdentifier else {
            failure = LunaUpdateError.notInstallable.localizedDescription
            return
        }
        failure = nil
        installing = Installing(label: "Downloading Luna \(versionName(release.tag))…", fraction: 0)
        stepStarted = .now
        let app = Bundle.main.bundleURL
        let backups = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Luna/Previous Versions", isDirectory: true)
        let tag = release.tag
        task = Task {
            do {
                let installed = try await LunaUpdater.install(tag: tag, repository: repository, replacing: app,
                                                              backups: backups, bundleIdentifier: identifier) { phase in
                    Task { @MainActor in
                        let next: Installing = switch phase {
                        case .downloading(let progress):
                            Installing(label: "Downloading Luna \(versionName(tag))…",
                                       fraction: progress.fraction.map { 0.85 * $0 },
                                       detail: progress.received > 0 ? progress.description : nil)
                        case .verifying: Installing(label: "Checking the signature and the app…", fraction: 0.88)
                        case .installing: Installing(label: "Installing…", fraction: 0.95)
                        }
                        if next.label != installing?.label { stepStarted = .now }
                        installing = next
                    }
                }
                installing = Installing(label: "Relaunching…", fraction: 1)
                try LunaUpdater.relaunch(installed)
                NSApp.terminate(nil)
                // Still here: something refused to quit. The new copy is in place and opens after this one ends.
                installing = nil
                failure = "Luna \(versionName(tag)) is installed. Quit Luna when its current work is done, and the new version opens."
            } catch is CancellationError {
                installing = nil
            } catch {
                installing = nil
                failure = error.localizedDescription
            }
        }
    }

    var body: some View {
        let changes = ReleaseNotes.blocks(release.notes)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("A new version of Luna is available")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(summary).foregroundStyle(.secondary)
                }
            }
            if !changes.isEmpty {
                Text("What’s new").font(.headline).accessibilityAddTraits(.isHeader)
                ScrollView {
                    ReleaseNotesView(blocks: changes)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(200, CGFloat(changes.count) * 26 + 28))
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)) }
            }
            if let installing {
                OperationProgress(label: installing.label, fraction: installing.fraction,
                                  detail: installing.detail, since: stepStarted)
            } else if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Install and Relaunch downloads the update, checks its signature against Luna’s release key, keeps your current copy and reopens Luna.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("View on GitHub") { NSWorkspace.shared.open(release.url) }
                    .buttonStyle(.link)
                Spacer()
                Button("Remind Me Later") { task?.cancel(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Install and Relaunch") { install() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(installing != nil || model.managementBusy)
            }
            Button("Don’t Tell Me About This Version Again") {
                model.releases.skip(release)
                dismiss()
            }
            .buttonStyle(.link)
            .disabled(installing != nil)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(24)
        .frame(width: 500)
    }

    private var summary: String {
        var parts = ["Luna \(versionName(release.tag))"]
        if release.isPrerelease { parts.append("(prerelease)") }
        var text = parts.joined(separator: " ") + " is ready. You have \(appVersion.name)."
        if let published = release.publishedAt {
            text += " Published \(published.formatted(date: .abbreviated, time: .omitted))."
        }
        return text
    }
}

struct ReleaseNotesView: View {
    let blocks: [ReleaseNotesBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text):
                    Text(ReleaseNotes.inline(text)).fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•").accessibilityHidden(true)
                        Text(ReleaseNotes.inline(text))
                    }
                case .paragraph(let text):
                    Text(ReleaseNotes.inline(text))
                }
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
}

var appVersion: (name: String, build: String) {
    let info = Bundle.main.infoDictionary
    return (info?["CFBundleShortVersionString"] as? String ?? "Unknown",
            info?["CFBundleVersion"] as? String ?? "Unknown")
}

struct SoftwareUpdateSettings: View {
    let model: LunaModel
    @State private var pasted = ""
    @State private var saving = false

    var body: some View {
        @Bindable var releases = model.releases
        Form {
            Section {
                LabeledContent("Installed version", value: "\(appVersion.name) (\(appVersion.build))")
                if releases.isConfigured {
                    Toggle("Check for Luna updates automatically", isOn: $releases.checksAutomatically)
                    Text("Luna checks when it opens and once a day while open. It never downloads or installs an update by itself.")
                        .font(.callout).foregroundStyle(.secondary)
                    Toggle("Include prereleases", isOn: $releases.includesPrereleases)
                    LabeledContent("Last checked") {
                        if let date = releases.checkedAt {
                            Text(date, format: .dateTime.day().month().hour().minute())
                        } else {
                            Text("Not since Luna opened")
                        }
                    }
                    Button("Check Now") { releases.check(.settings) }.disabled(releases.isChecking)
                    result(releases)
                    if let skipped = releases.skippedTag {
                        LabeledContent("Skipping version \(versionName(skipped))") {
                            Button("Alert Me Again") { releases.alertAgain() }
                        }
                    }
                } else {
                    Text("This copy of Luna has no release repository to check.")
                        .foregroundStyle(.secondary)
                }
            }
            if releases.isConfigured { access(releases) }
        }
        .formStyle(.grouped)
        .task { if releases.isConfigured { await releases.refreshTokenState() } }
    }

    @ViewBuilder private func result(_ releases: ReleaseMonitor) -> some View {
        switch releases.status {
        case .idle: EmptyView()
        case .checking: ProgressView("Checking GitHub…").controlSize(.small)
        case .current: Label("Luna is up to date.", systemImage: "checkmark.circle")
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
        case .available(let release):
            LabeledContent("Luna \(versionName(release.tag)) is available") {
                Link("Download Update…", destination: release.url)
            }
            let changes = ReleaseNotes.blocks(release.notes)
            if !changes.isEmpty {
                DisclosureGroup("What’s new") { ReleaseNotesView(blocks: changes).padding(.top, 4) }
            }
        }
    }

    @ViewBuilder private func access(_ releases: ReleaseMonitor) -> some View {
        Section("Private Repository Access") {
            Text(tokenSummary(releases)).fixedSize(horizontal: false, vertical: true)
            Text("1. Choose Create Token on GitHub.\n2. Under Repository access, select Only select repositories, then \(releases.repository?.slug ?? "the Luna repository").\n3. Generate the token, copy it, paste it below and save.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let url = releases.repository?.tokenCreationURL {
                Link("Create Token on GitHub…", destination: url)
            }
            SecureField("Token", text: $pasted, prompt: Text("github_pat_…"))
                .onSubmit(save)
            HStack {
                Button("Save Token", action: save)
                    .disabled(saving || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                switch releases.tokenState {
                case .saved, .unreadable:
                    Button("Remove Token", role: .destructive) { Task { await releases.removeToken() } }
                        .disabled(saving)
                case .none, .unknown:
                    EmptyView()
                }
            }
            if let message = releases.tokenMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            Text("The token is kept in your Keychain and sent only to api.github.com. macOS may ask you to allow access again after an update. Without a token Luna checks the way anyone could, which works only for a public repository.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tokenSummary(_ releases: ReleaseMonitor) -> String {
        if releases.tokenProblem == .rejected { return "GitHub rejected the saved token. It may have expired." }
        if releases.tokenProblem == .noAccess { return "The saved token can’t read the repository’s releases." }
        return switch releases.tokenState {
        case .unknown: "Checking for a saved token…"
        case .none: "No token is saved."
        case .saved(.fineGrained): "A fine-grained token is saved."
        case .saved(.classic): "A classic token is saved. It can change every repository your account reaches; a fine-grained, read-only token is safer."
        case .unreadable(let reason): reason
        }
    }

    private func save() {
        let value = pasted
        guard !saving, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        saving = true
        Task {
            if await model.releases.saveToken(value) { pasted = "" }
            saving = false
        }
    }
}

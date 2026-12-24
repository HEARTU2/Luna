import LunaCore
import SwiftUI

struct InstallationView: View {
    let flow: InstallationFlow
    let preparation: PreparationModel
    let open: @MainActor (InstalledApp) -> Void
    let openStore: @MainActor (URL) -> Void
    let showOperations: @MainActor () -> Void
    /// The installed copy with this identifier, from the inventory Luna already read.
    let installedCopy: @MainActor (String) -> InstalledApp?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(flow.title)
                .font(.title2.weight(.semibold))
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            content
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Operations", action: showOperations)
                Spacer()
                footer
            }
        }
        .padding(24)
        .frame(width: 470)
        .onChange(of: flow.stageTitle) { _, stage in
            announceOperationStage(stage)
        }
    }

    @ViewBuilder private var footer: some View {
        switch flow.state {
        case .opening:
            EmptyView()
        case .needsSetup:
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Continue") { flow.resume() }
                .buttonStyle(.borderedProminent)
                .disabled(!preparation.isReady)
        case .confirmAdd:
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Read Terms") { NSWorkspace.shared.open(AddAppApproval.termsPage) }
            Button("Add App") { flow.addApp() }
                .buttonStyle(.borderedProminent)
                .disabled(flow.busy)
        case .message(let failure):
            if flow.busy {
                Button("Stop", role: .cancel) { flow.cancel() }
            } else {
                if let installed = existingCopy {
                    Button("Update Instead") { flow.startUpdate(installed) }
                }
                if let url = failure.storeURL {
                    Button("Open App Store") { openStore(url) }
                }
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if failure.canRetry {
                    Button("Try Again") { failure.retry?() }
                        .buttonStyle(.borderedProminent)
                }
            }
        case .installed:
            Button("Done") { dismiss() }
        default:
            if flow.busy {
                Button(flow.cancellationRequested ? "Stopping…" : "Cancel", role: .cancel) { flow.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(!flow.canCancel)
            } else {
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch flow.state {
        case .idle:
            EmptyView()
        case .preparing(let text):
            progress(text)
            if preparation.accountCheckIsSlow {
                Text(PreparationModel.keychainHint).foregroundStyle(.secondary)
            }
        case .needsSetup:
            PreparationView(preparation: preparation, compact: true)
        case .confirmAdd:
            Text("This free app will be added to your purchases. If Apple has updated its App Store terms, adding an app also accepts them. Luna asks only once.")
        case .downloading(let name):
            progress("Downloading \(name) from Apple…")
        case .reading:
            progress("Checking the archive, identity and code…")
        case .decrypting:
            progress("Decrypting the package with this Mac’s enrollment…")
            Text("Luna keeps the account licenses and the app’s own files. Nothing leaves this Mac.")
                .font(.callout).foregroundStyle(.secondary)
        case .converting:
            progress("Building and signing a Mac app…")
        case .installing:
            progress("Installing…")
            if flow.replacing != nil {
                Text("Luna asks a running copy to quit and stops if it stays open. The previous bundle is kept. Saved data and sign-in may behave differently afterwards.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        case .opening:
            progress("Opening \(flow.replacing?.name ?? flow.selected?.name ?? "the app")…")
        case .installed(let app):
            Label("\([app.name, app.version].compactMap { $0 }.joined(separator: " ")) is installed.",
                  systemImage: "checkmark.circle.fill")
            .fixedSize(horizontal: false, vertical: true)
            Button("Open \(app.name)") {
                open(app)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            if let problem = flow.launchProblem {
                LaunchProblemView(problem: problem)
            }
        case .appStore:
            if flow.appStoreFinished {
                Label("Installed. Open it from Applications.", systemImage: "checkmark.circle.fill")
                Button("Open \(flow.appStoreApp?.name ?? "app")") { flow.openAppStoreResult() }
                    .buttonStyle(.borderedProminent)
            } else {
                Label("Finish in the App Store.", systemImage: "arrow.up.forward.app")
                Text("This is a native Mac app, so macOS installs it there. Return to Luna and check again afterwards.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    if let app = flow.appStoreApp {
                        Button("Open App Store Again") { openStore(app.storeURL) }
                    }
                    Button("Check Again") { flow.checkAppStore() }
                }
            }
        case .message(let failure):
            Text(failure.message)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let diagnostic = failure.diagnostic {
                DisclosureGroup("Technical Details") {
                    LabeledContent("Stage", value: diagnostic)
                }
            }
        }
    }

    private func progress(_ text: String) -> some View {
        OperationProgress(label: text, fraction: flow.progressFraction, detail: flow.transferDetail,
                          since: flow.stageStarted)
    }

    private var existingCopy: InstalledApp? {
        flow.selected.flatMap { installedCopy($0.bundleID) }
    }
}

/// Shown when an app Luna just opened closed again, with the crash report's own reason.
struct LaunchProblemView: View {
    let problem: LaunchProblem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(problem.title, systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(.orange)
            Text(problem.explanation)
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Details") {
                Text(problem.details)
                    .font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Show Crash Report") { NSWorkspace.shared.activateFileViewerSelecting([problem.report]) }
                Button("Copy Details") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(problem.title + "\n\n" + problem.details, forType: .string)
                }
            }
        }
        .padding(12)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

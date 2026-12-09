import LunaCore
import SwiftUI

/// The shared preparation surface. It appears in first-run setup, in Settings and in an install sheet
/// when something is missing. Nothing here is a route choice: each row has one obvious action.
struct PreparationView: View {
    @Bindable var preparation: PreparationModel
    var compact = false
    var sections: Sections = .all
    @State private var confirmSignOut = false
    @State private var showSignIn = false

    enum Sections { case all, account, installation }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !compact {
                Text("Preparation")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            if preparation.isFixture {
                Text("This preview uses sample data. Downloads are off and sign-in is simulated.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if sections != .account {
                toolRow(.ipatool)
                toolRow(.unfairplay)
                Divider()
            }
            if sections != .installation { accountRow }
            if sections == .all { Divider() }
            if sections != .account { enrollmentRow }
            if let working = preparation.working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(working).font(.callout)
                    if preparation.downloadedBytes > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: preparation.downloadedBytes, countStyle: .file))
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                    Button("Cancel") { preparation.cancel() }
                }
            }
            if let error = preparation.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .task { await preparation.refresh() }
        .sheet(isPresented: $showSignIn) { AccountSignInView(preparation: preparation) }
        .confirmationDialog("Disconnect this Apple Account?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { Task { await preparation.signOut() } }
        } message: {
            Text("This removes the ipatool session used by Luna and other clients of ipatool.")
        }
    }

    private var actionsDisabled: Bool {
        preparation.busy || preparation.isFixture || !PreparationModel.compatibleMac
    }

    private func toolRow(_ tool: PreparationModel.Tool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol(tool))
                .foregroundStyle(tint(tool))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.title).fontWeight(.medium)
                Text(toolDetail(tool))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if preparation.tools[tool]?.isReady != true {
                Button("Download") {
                    Task { await preparation.download(tool) }
                }
                .disabled(actionsDisabled)
            }
            Button("Choose…") {
                Task { await preparation.choose(tool) }
            }
            .disabled(actionsDisabled)
        }
    }

    private var accountRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: accountSymbol)
                .foregroundStyle(accountTint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple Account").fontWeight(.medium)
                Text(accountDetail)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            switch preparation.account {
            case .signedIn:
                Button("Sign Out…") { confirmSignOut = true }
                    .disabled(actionsDisabled)
            case .signedOut, .failed:
                Button("Sign In…") { showSignIn = true }
                    .disabled(!preparation.canSignIn)
                Button("Check Account") { Task { await preparation.refresh() } }
                    .disabled(actionsDisabled)
            default:
                Button("Check Account") { Task { await preparation.refresh() } }
                    .disabled(actionsDisabled)
            }
        }
    }

    private var enrollmentRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: enrollmentSymbol)
                .foregroundStyle(enrollmentTint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Enrollment").fontWeight(.medium)
                Text(enrollmentDetail)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if preparation.cannotInstallHere {
                Button("Create Enrollment…") { Task { await preparation.createEnrollment() } }
                    .disabled(!preparation.canCreateEnrollment)
                    .help("Asks for an administrator password once to read this Mac’s App Store enrollment. It stays private on this Mac.")
            }
        }
    }

    private func toolDetail(_ tool: PreparationModel.Tool) -> String {
        switch preparation.tools[tool] {
        case .ready(let version): "Ready · \(version)"
        case .checking: "Checking…"
        case .missing: "Not ready. Luna couldn’t set up its included copy. Download the verified release or choose one."
        case .failed(let message): message
        case nil: "Checking…"
        }
    }

    private var accountDetail: String {
        switch preparation.account {
        case .signedIn: "Connected. Luna sees only that a session exists."
        case .signedOut: "Not signed in. Sign in to download and update apps."
        case .checking: "Checking…"
        case .failed(let message): message
        case .unknown: "Not checked."
        }
    }

    private var enrollmentDetail: String {
        switch preparation.enrollment {
        case .ready(let models):
            switch models {
            case 0: "Ready. It stays private on this Mac."
            case 1: "Ready. One private model stays on this Mac."
            default: "Ready. \(models) private models stay on this Mac."
            }
        case .missing: preparation.creatingEnrollment
            ? "Creating the enrollment. Enter an administrator password when macOS asks."
            : "None saved. Installing apps needs one, made once with an administrator password."
        case .unusable: "The saved enrollment is unreadable or has unsafe permissions. Create a new one to install apps; Luna keeps the old file beside it."
        case .failed(let message): message
        case .unknown: "Checking…"
        }
    }

    private func symbol(_ tool: PreparationModel.Tool) -> String {
        switch preparation.tools[tool] {
        case .ready: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        default: "circle.dotted"
        }
    }

    private func tint(_ tool: PreparationModel.Tool) -> Color {
        switch preparation.tools[tool] {
        case .ready: .green
        case .failed: .orange
        default: .secondary
        }
    }

    private var accountSymbol: String {
        switch preparation.account {
        case .signedIn: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        default: "person.crop.circle"
        }
    }

    private var accountTint: Color {
        switch preparation.account {
        case .signedIn: .green
        case .failed: .orange
        default: .secondary
        }
    }

    private var enrollmentSymbol: String {
        switch preparation.enrollment {
        case .ready: "checkmark.circle.fill"
        case .failed, .unusable: "exclamationmark.circle.fill"
        default: "key.horizontal"
        }
    }

    private var enrollmentTint: Color {
        switch preparation.enrollment {
        case .ready: .green
        case .failed, .unusable: .orange
        default: .secondary
        }
    }
}

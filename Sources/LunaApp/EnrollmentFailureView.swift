import LunaCore
import SwiftUI

/// Explains a failed enrollment: what happened, what to try in order, the helper's own words and a
/// log the person can send.
struct EnrollmentFailureView: View {
    let log: EnrollmentLog
    @Bindable var preparation: PreparationModel
    @State private var showDetails = false

    private var failure: EnrollmentExportError { log.error }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(failure.title).font(.headline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text(failure.errorDescription ?? "")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !failure.steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Try this").font(.subheadline.weight(.semibold))
                    ForEach(Array(failure.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 16, alignment: .trailing)
                            Text(step).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if let details = failure.details {
                DisclosureGroup("Details", isExpanded: $showDetails) {
                    Text(details)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                        .padding(.top, 4)
                }
                .font(.callout)
            }
            HStack(spacing: 8) {
                if failure.suggestsAppStore {
                    Button("Get \(SetupReadiness.suggestedApp.name)") { preparation.openSuggestedApp() }
                    Button("Open App Store") { preparation.openAppStore() }
                }
                Button("Try Again") { Task { await preparation.createEnrollment() } }
                    .disabled(!preparation.canCreateEnrollment)
                Spacer()
                Button("Export Log…") { preparation.exportEnrollmentLog() }
                    .help("Saves a text file with the Mac, macOS, Luna and UnfairPlay versions and this error. It holds no password, Apple Account or enrollment data.")
            }
        }
        .font(.callout)
        .padding(12)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.orange.opacity(0.25)))
        .accessibilityElement(children: .contain)
    }
}

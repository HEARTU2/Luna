import AppKit
import LunaCore
import SwiftUI
import UniformTypeIdentifiers

struct BatchCandidate: Identifiable, Equatable {
    let app: InstalledApp
    let update: AvailableUpdate
    var id: URL { app.id }
}

struct BatchResult: Identifiable, Equatable {
    enum Outcome: String { case completed = "Completed", failed = "Failed", skipped = "Skipped" }
    let id: URL
    let name: String
    let outcome: Outcome
    let detail: String
}

struct BatchReviewView: View {
    let model: LunaModel
    @State private var selected: Set<URL> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let candidates = model.batchCandidates
        VStack(alignment: .leading, spacing: 14) {
            Text("Review Updates").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("Luna updates the selected apps one at a time. Open apps are skipped. Each downloaded version must match this review, and previous bundles are retained for inspection.")
                .fixedSize(horizontal: false, vertical: true)
            if candidates.isEmpty {
                Text("There are no eligible updates. Refresh the catalog and review Installed Apps.")
                    .foregroundStyle(.secondary)
            }
            List(candidates) { entry in
                Toggle(isOn: Binding(
                    get: { selected.contains(entry.id) },
                    set: { if $0 { selected.insert(entry.id) } else { selected.remove(entry.id) } }
                )) {
                    VStack(alignment: .leading) {
                        Text(entry.app.name)
                        Text("\(entry.update.installedVersion) → \(entry.update.listedVersion)")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Text("Batch review requires an unprotected, unique installed copy, a comparable catalog version and an existing App Store license. Sign-in and saved data may behave differently after an update.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Update Selected (\(selected.count))") {
                    model.runBatch(candidates.filter { selected.contains($0.id) })
                }
                .disabled(selected.isEmpty || !model.canStartBatch)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 510, height: 382)
        .onAppear { selected = Set(candidates.map(\.id)) }
        .onChange(of: candidates) { _, new in selected.formIntersection(new.map(\.id)) }
    }
}

struct OperationManagerView: View {
    let model: LunaModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let flow = model.installation
        VStack(alignment: .leading, spacing: 14) {
            Text("Operation Manager").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if model.batchRunning || flow.hasOperation {
                VStack(alignment: .leading, spacing: 8) {
                    if model.batchRunning {
                        Text("Batch Update").font(.headline)
                        OperationProgress(label: "\(model.batchResults.count) of \(model.batchTotal) apps reviewed",
                                          fraction: model.batchTotal > 0
                                              ? Double(model.batchResults.count) / Double(model.batchTotal) : nil,
                                          compact: true)
                    }
                    if flow.hasOperation {
                        Text(flow.title).fontWeight(.medium)
                        if flow.busy {
                            OperationProgress(label: flow.stageTitle, fraction: flow.progressFraction,
                                              detail: flow.transferDetail, since: flow.stageStarted, compact: true)
                        } else {
                            Text(flow.stageTitle).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        if model.batchRunning {
                            Button(model.batchStopRequested ? "Stopping…" : "Stop Batch") { model.stopBatch() }
                                .disabled(model.batchStopRequested)
                        } else {
                            if flow.hasOperation { Button("Operation Details") { model.sheet = .installation } }
                            if flow.canCancel { Button("Cancel Operation") { flow.cancel() } }
                        }
                    }
                }
            }
            if !model.batchResults.isEmpty {
                Text(model.batchSummary).font(.headline).accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !model.batchResults.isEmpty {
                        Group {
                            recoveryHeading("Batch Results")
                            ForEach(model.batchResults) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(item.name) · \(item.outcome.rawValue)").fontWeight(.medium)
                                    Text(item.detail).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if model.recoveryConcerns.contains(where: { issue in
                        issue.receiptID.map { id in !model.receipts.contains { $0.id == id } } ?? true
                    }) {
                        Group {
                            recoveryHeading("Recovery Evidence")
                            ForEach(model.recoveryConcerns.filter { issue in
                                issue.receiptID.map { id in !model.receipts.contains { $0.id == id } } ?? true
                            }) { issue in
                                Text(issue.message).textSelection(.enabled)
                                if let url = issue.revealURL {
                                    Button("Reveal Evidence in Finder") { model.revealRecoveryItem(url) }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    Group {
                        recoveryHeading("Recent Operations")
                        if model.receipts.isEmpty { Text("App Store downloads and IPA imports will appear here.") }
                        ForEach(model.receipts.filter { !flow.busy || $0.id != flow.currentReceipt?.id }, id: \.id) { receipt in
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 8) {
                                    LabeledContent("Operation", value: receipt.type.capitalized)
                                    if !receipt.bundleID.isEmpty { LabeledContent("App identifier", value: receipt.bundleID) }
                                    LabeledContent("Last recorded stage", value: receipt.stage.capitalized)
                                    LabeledContent("Recovery status", value: receipt.recovery.capitalized)
                                    if let date = receipt.finishedAt ?? receipt.startedAt {
                                        LabeledContent("Date", value: date.formatted(date: .abbreviated, time: .shortened))
                                    }
                                    if let explanation = receipt.explanation { Text(explanation).textSelection(.enabled) }
                                    if receipt.needsInspection, let destination = receipt.destination {
                                        LabeledContent("Destination") { Text(destination).textSelection(.enabled) }
                                    }
                                    if let backup = receipt.backup {
                                        let url = URL(fileURLWithPath: backup)
                                        LabeledContent("Previous copy") { Text(backup).textSelection(.enabled) }
                                        Text(backupDescription(receipt, exists: FileManager.default.fileExists(atPath: url.path)))
                                            .font(.callout).foregroundStyle(.secondary)
                                        Button("Reveal Previous Copy in Finder") { model.revealRecoveryItem(url) }
                                            .buttonStyle(.borderless)
                                            .disabled(!FileManager.default.fileExists(atPath: url.path))
                                    }
                                    if receipt.needsInspection {
                                        Label("Review the installed copy and any retained backup in Finder before trying again.",
                                              systemImage: "exclamationmark.triangle")
                                    }
                                    if receipt.needsInspection || receipt.interruptedBeforePlacement || receipt.outcome == "failed" {
                                        if model.reviewedRecovery.contains(receipt.id) {
                                            Label("Reviewed", systemImage: "checkmark.circle")
                                        } else {
                                            Button("Mark Reviewed") { model.acknowledgeRecovery(receipt) }
                                                .buttonStyle(.borderless)
                                                .disabled(model.managementBusy)
                                            Text("Marking reviewed preserves the evidence and any recovery restrictions.")
                                                .font(.callout).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(receipt.name).fontWeight(.medium)
                                    let status = receipt.needsInspection
                                        ? (model.reviewedRecovery.contains(receipt.id) ? "Reviewed · recovery unresolved" : "Needs review")
                                        : receipt.interruptedBeforePlacement ? "Interrupted before installation"
                                        : receipt.outcome.capitalized
                                    Text([receipt.source?.title, status].compactMap { $0 }.joined(separator: " · "))
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
            HStack {
                Button("Installation History") { model.sheet = .history }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 510, height: 404)
        .onChange(of: flow.stageTitle) { _, stage in
            announceOperationStage(stage)
        }
        .task { model.refreshReceipts() }
    }
    private func recoveryHeading(_ title: String) -> some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }

}

private func backupDescription(_ receipt: OperationReceipt, exists: Bool) -> String {
    guard exists else { return "The recorded previous copy was not found. Inspect the destination and other recovery evidence." }
    if receipt.needsInspection { return "This operation is unresolved. Retain the previous copy for recovery." }
    if receipt.type == "replacement", receipt.stage == "confirmed", receipt.outcome == "replacement confirmed" {
        return "The replacement was confirmed, but that does not prove this previous copy is redundant. Keep it until an independent recovery copy is verified."
    }
    return "The role of this previous copy is unclear. Keep it and inspect the operation before making changes."
}

struct ExportInventoryView: View {
    let model: LunaModel
    @State private var format = InventoryExport.csv
    @State private var includesNotes = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Picker("Format", selection: $format) {
                ForEach(InventoryExport.allCases) { Text($0.rawValue.uppercased()).tag($0) }
            }
            Toggle("Include local compatibility notes", isOn: $includesNotes)
            Text("The export includes app names, identifiers, versions, layouts and protection status.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Choose Location…") {
                    model.exportInstalledApps(as: format, includeNotes: includesNotes)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}

@MainActor func announceOperationStage(_ stage: String) {
    guard stage != "Ready", NSWorkspace.shared.isVoiceOverEnabled, let window = NSApp.keyWindow else { return }
    NSAccessibility.post(element: window, notification: .announcementRequested,
                         userInfo: [.announcement: stage, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
}

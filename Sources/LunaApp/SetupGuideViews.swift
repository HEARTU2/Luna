import AppKit
import LunaCore
import SwiftUI

/// Everything setup needs that Luna can check without a password, each with what to do if it's missing.
struct SetupChecklist: View {
    let readiness: SetupReadiness

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(readiness.appleSilicon ? .ok : .blocked, "Apple silicon Mac",
                readiness.appleSilicon ? "M-series chip found." : "iPhone and iPad apps run only on Macs with Apple silicon.")
            row(readiness.supportedSystem ? .ok : .blocked, "macOS 14 or later",
                readiness.supportedSystem ? "\(EnrollmentLog.systemVersion.components(separatedBy: " ").first ?? "") is installed."
                    : "Update macOS in System Settings › General › Software Update.")
            row(readiness.administrator ? .ok : .notice, "Administrator account",
                readiness.administrator ? "Your password works for the one-time enrollment step."
                    : "You’re not an administrator. Have an administrator’s name and password ready for one step.")
            row(readiness.enoughSpace ? .ok : .notice, "Free space",
                readiness.freeBytes.map {
                    let free = ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                    return readiness.enoughSpace ? "\(free) available." : "\(free) available. Free up at least 2 GB so apps can be prepared."
                } ?? "Couldn’t read the startup disk’s free space.")
            row(readiness.hasMobileApp ? .ok : .todo, "An iPhone or iPad app from the App Store",
                readiness.hasMobileApp ? "Found \(ListFormatter.localizedString(byJoining: Array(readiness.appStoreMobileApps.prefix(2))))."
                    : "Not yet. The next step shows how to get a small free one. macOS needs it to enroll this Mac.")
        }
        .frame(maxWidth: 420, alignment: .leading)
    }

    enum Status { case ok, todo, notice, blocked }

    private func row(_ status: Status, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol(status))
                .foregroundStyle(tint(status))
                .accessibilityLabel(label(status))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func symbol(_ status: Status) -> String {
        switch status {
        case .ok: "checkmark.circle.fill"
        case .todo: "circle.dotted"
        case .notice: "exclamationmark.circle.fill"
        case .blocked: "xmark.circle.fill"
        }
    }

    private func tint(_ status: Status) -> Color {
        switch status {
        case .ok: .green
        case .todo: .secondary
        case .notice: .orange
        case .blocked: .red
        }
    }

    private func label(_ status: Status) -> String {
        switch status {
        case .ok: "Ready"
        case .todo: "To do"
        case .notice: "Needs attention"
        case .blocked: "Not supported"
        }
    }
}

/// Walks through getting an App Store iPhone app before the enrollment, which macOS needs. Luna
/// checks again whenever it becomes active, so the card turns into a ready state on its own.
struct EnrollmentGuideView: View {
    @Bindable var preparation: PreparationModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Before creating the enrollment").font(.headline)
            } icon: {
                Image(systemName: "iphone.and.arrow.forward").foregroundStyle(.tint)
            }
            Text("macOS enrolls this Mac with the App Store the first time an iPhone or iPad app from the Mac App Store is installed and opened. Luna didn’t find one yet. A regular Mac app doesn’t count.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            step(1, "Open the App Store and sign in with the same Apple Account you use in Luna. Your name appears at the bottom of its sidebar.") {
                Button("Open App Store") { preparation.openAppStore() }
            }
            step(2, "Get a small free iPhone app. \(SetupReadiness.suggestedApp.name) is \(SetupReadiness.suggestedApp.size); any free app listed under “iPhone & iPad Apps” works too.") {
                Button("Get \(SetupReadiness.suggestedApp.name)") { preparation.openSuggestedApp() }
            }
            step(3, "Open the app once from Applications and let it reach its first screen, then quit it.") { EmptyView() }
            step(4, "Come back to Luna. It checks again by itself; then click Create Enrollment… above.") {
                Button("Check Again") { preparation.checkReadiness() }
            }
        }
        .font(.callout)
        .padding(12)
        .background(.tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.tint.opacity(0.25)))
        .accessibilityElement(children: .contain)
    }

    private func step<Action: View>(_ number: Int, _ text: String, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
                .frame(minWidth: 16, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                action().controlSize(.small)
            }
        }
    }
}

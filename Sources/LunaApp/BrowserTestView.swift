import AppKit
import LunaCore
import SwiftUI

struct BrowserTestView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var test: BrowserTest?
    @State private var started: Date?
    @State private var confirmed = false
    @State private var confirmClose = false
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Test Sign-In Using Safari").font(.title2.weight(.semibold))
            if let test {
                Text("Original HTTP: \(name(test.original.http))\nOriginal HTTPS: \(name(test.original.https))")
                    .textSelection(.enabled)
                Text(status(test))
                    .fixedSize(horizontal: false, vertical: true)
                if let current = test.last {
                    Text("Current HTTP: \(name(current.http)) · HTTPS: \(name(current.https))")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if test.phase != .restored {
                    Button("Open System Settings…") { openSettings() }
                    if test.phase == .ready || test.phase == .changed || test.phase == .waiting || test.phase == .timedOut || test.phase == .unavailable {
                        Button("Finish or Cancel Test") {
                            self.test?.observe(handlers())
                            self.test?.finish()
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button(test.phase == .restored ? "Done" : "Close Without Verifying…") {
                        if test.phase == .restored { dismiss() } else { confirmClose = true }
                    }
                }
            } else if unavailable {
                Text("Luna couldn’t identify Safari and both current handlers. No browser setting was changed. Use the manual instructions instead.")
                HStack { Spacer(); Button("Done") { dismiss() } }
            } else {
                Text("This optional test can help with an empty browser or missing sign-in window. You will choose Safari in System Settings, try signing in, then restore your original browser there. Luna observes only which apps handle HTTP and HTTPS; it never reads sign-in addresses or credentials.")
                Text("Record the original handlers shown on the next screen. If Luna quits, you must restore them yourself. macOS may ask for confirmation. Different HTTP and HTTPS handlers may require separate settings tools.")
                HStack {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("I Understand, Start Test") { begin() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 530)
        .interactiveDismissDisabled(test != nil && test?.phase != .restored)
        .confirmationDialog("Close without verifying restoration?", isPresented: $confirmClose) {
            Button("Close Without Verifying", role: .destructive) { dismiss() }
        } message: {
            Text("Luna will stop monitoring. Restore your original browser yourself if appropriate.")
        }
        .task(id: confirmed) {
            guard confirmed else { return }
            while !Task.isCancelled, let state = test, state.phase != .restored {
                let elapsed = Date().timeIntervalSince(started ?? .now)
                test?.observe(handlers(), timedOut: elapsed >= 20)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func begin() {
        guard let original = handlers(),
              let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else {
            unavailable = true
            return
        }
        test = BrowserTest(original: original, safari: safari)
        started = .now
        confirmed = true
    }

    private func handlers() -> BrowserHandlers? {
        guard let http = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "http://example.invalid/")!),
              let https = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.invalid/")!),
              http.isFileURL, https.isFileURL else { return nil }
        return BrowserHandlers(http: http, https: https)
    }

    private func name(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent + " (" + url.path + ")" }

    private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func status(_ test: BrowserTest) -> String {
        switch test.phase {
        case .waiting: "Choose Safari in System Settings. Luna is waiting for both handlers to change."
        case .ready: "Both handlers select Safari. Try signing in to your app, then return here and choose Finish or Cancel."
        case .timedOut: "Both handlers did not select Safari within 20 seconds. You may keep waiting or cancel."
        case .finishing: "Restore the original handlers in System Settings. Luna will check whether both match."
        case .changed: "A handler changed during the test. Luna will not change it. Keep your latest choice or restore the original yourself."
        case .restored: "At the last check, both effective handlers matched the captured originals. This does not establish whether sign-in succeeded."
        case .unavailable: "A handler could not be read. Check your browser settings manually; restoration is unverified."
        }
    }
}

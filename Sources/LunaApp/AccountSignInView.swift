import AppKit
import LunaCore
import SwiftUI

/// Signs in to an Apple Account inside Luna. ipatool does the sign-in on a private terminal Luna
/// owns; this sheet shows each step, explains every failure and walks through getting a code.
/// The email and password live only in this sheet's state and the running attempt.
struct AccountSignInView: View {
    @Bindable var preparation: PreparationModel
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var showCodeHelp = false
    @State private var copied = false
    @State private var showDetails = false
    /// The email warning waits until the person leaves the field or presses Sign In, so it doesn't
    /// flash while they type.
    @State private var checkedEmail = false
    @State private var confirmEmail = false
    /// Set by “I’m Sure, Continue” for the email as typed; editing it asks again.
    @State private var confirmedEmail = false
    private var expanded: Bool { showCodeHelp || showDetails }
    @FocusState private var focus: Field?

    fileprivate enum Field { case email, password, code }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            // The middle scrolls when help is open, so the header and buttons always stay visible,
            // even when the window behind the sheet is short.
            ScrollView {
                Group {
                switch preparation.signInStep {
                case .form: form
                case .working(let progress, let since): working(progress, since: since)
                case .code(let since): codeStep(since: since)
                case .failed(let failure): failed(failure)
                case .done(let name): done(name)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, expanded ? 14 : 0)
            .transition(.opacity)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Short enough that the whole sheet fits over the 560-point Settings window.
            .frame(maxHeight: 270)
            .fixedSize(horizontal: false, vertical: !expanded)
            Spacer(minLength: 0)
            footer
        }
        .padding(24)
        .frame(width: 500)
        .frame(minHeight: 380)
        .animation(.easeInOut(duration: 0.2), value: stepKind)
        .onAppear {
            preparation.prepareSignIn()
            // Documentation captures of the simulated preview start with sample details filled in.
            if preparation.isFixture, Self.captures {
                email = "name@example.com"
                password = "sample"
            }
            // A sheet takes key focus a moment after it appears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focus = .email }
        }
        // Hand links to the default browser the same way `open` does. SwiftUI's own link handling
        // left LibreWolf (a Firefox browser) on a blank page when it wasn't already running.
        .environment(\.openURL, OpenURLAction { url in
            BrowserLink.open(url)
            return .handled
        })
        .onChange(of: email) { _, _ in confirmedEmail = false }
        .confirmationDialog("Is this email or phone number correct?", isPresented: $confirmEmail,
                            titleVisibility: .visible) {
            Button("Go Back", role: .cancel) { focus = .email }
            Button("I’m Sure, Continue") {
                confirmedEmail = true
                startSignIn()
            }
        } message: {
            Text("Luna flagged “\(trimmedEmail)”: \(emailProblem?.message ?? "")\n\nApple will ask for a code even if the account is wrong, so it’s worth checking first.")
        }
        .onDisappear {
            preparation.cancelSignIn()
            password = ""
        }
        .onChange(of: stepKind) { _, kind in
            switch kind {
            case "code":
                code = ""
                // A second code usually means the pop-up didn't work, so show the Settings route. After a
                // mistyped one the person has the pop-up, so the message is enough.
                if preparation.codeRequests > 1, !preparation.codeWasWrong { showCodeHelp = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focus = .code }
            case "done", "working":
                showCodeHelp = false
                showDetails = false
            case "form":
                showCodeHelp = false
                showDetails = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focus = email.isEmpty ? .email : .password }
            case "failed":
                if case .failed(.incorrectCredentials) = preparation.signInStep { focus = .password }
            default: break
            }
        }
    }

    /// The preview was built with `--captures` for documentation screenshots.
    private static let captures = Bundle.main.object(forInfoDictionaryKey: "LunaFixtureCaptures") as? Bool == true

    /// A plain name for the current step, so changes animate without comparing dates.
    private var stepKind: String {
        switch preparation.signInStep {
        case .form: "form"
        case .working: "working"
        case .code: "code"
        case .failed: "failed"
        case .done: "done"
        }
    }

    // MARK: Header and footer

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: headerSymbol)
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(headerTint)
                .symbolRenderingMode(.hierarchical)
                .frame(width: 44)
                .accessibilityHidden(true)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 4) {
                Text(headerTitle)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Text(headerSubtitle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var headerSymbol: String {
        switch preparation.signInStep {
        case .form, .working: "person.crop.circle"
        case .code: "lock.iphone"
        case .failed: "exclamationmark.triangle.fill"
        case .done: "checkmark.circle.fill"
        }
    }

    private var headerTint: Color {
        switch preparation.signInStep {
        case .failed: .orange
        case .done: .green
        default: .accentColor
        }
    }

    private var headerTitle: String {
        switch preparation.signInStep {
        case .form, .working: "Sign In with Your Apple Account"
        case .code: "Enter the Verification Code"
        case .failed(let failure): failure.title
        case .done: preparation.isFixture ? "Preview: Sign-In Simulated" : "You’re Signed In"
        }
    }

    private var headerSubtitle: String {
        switch preparation.signInStep {
        case .form, .working:
            "Luna downloads apps you already have through your Apple Account. Your password goes straight to ipatool on this Mac. Luna never saves or sends it."
        case .code:
            "If your email and password are right, Apple sends a 6-digit code to your iPhone, iPad or Mac within a few seconds."
        case .failed(let failure):
            failure.explanation
        case .done(let name):
            if preparation.isFixture {
                "This is Luna’s sample-data preview. Nothing was sent to Apple and no account is signed in. Use the real Luna app to sign in."
            } else if let name, !name.isEmpty { "Connected as \(name). Luna can now download and update apps." }
            else { "Luna can now download and update apps." }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            switch preparation.signInStep {
            case .form:
                Link("Forgot password?", destination: URL(string: "https://iforgot.apple.com")!)
                    .font(.callout)
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Sign In") { signIn() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmitForm)
            case .working:
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
            case .code:
                Button("Send a New Code") {
                    preparation.restartSignIn(email: email, password: password)
                }
                .help("Starts the sign-in again, which makes Apple send a new code.")
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Verify") { submitCode() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(digits.count != 6)
            case .failed(let failure):
                if failure != .helperUnavailable {
                    Button(copied ? "Copied" : "Copy Details") { copyDetails(failure) }
                }
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                if failure == .codeRejected && preparation.signedInBefore {
                    // On a Mac Apple already trusts, a refused sign-in is most likely the password.
                    Button("Send a New Code") { preparation.restartSignIn(email: email, password: password) }
                    Button("Edit Details") { preparation.editSignIn() }
                        .keyboardShortcut(.defaultAction)
                } else if failure.canRetryAsIs {
                    Button("Edit Details") { preparation.editSignIn() }
                    Button(failure == .codeRejected ? "Send a New Code" : "Try Again") {
                        preparation.restartSignIn(email: email, password: password)
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(failure == .helperUnavailable ? "Close" : "Try Again") {
                        if failure == .helperUnavailable { close() } else { preparation.editSignIn() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            case .done:
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Steps

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Email or phone number").font(.callout.weight(.medium))
                TextField("name@example.com", text: $email)
                    .textContentType(.username)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .onSubmit { focus = .password }
                    .onChange(of: focus) { previous, _ in
                        if previous == .email, !email.isEmpty { checkedEmail = true }
                    }
                if let problem = visibleEmailProblem {
                    Label(problem.message, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Password").font(.callout.weight(.medium))
                SecureField("Required", text: $password)
                    .textContentType(.password)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($focus, equals: .password)
                    .onSubmit { if canSubmitForm { signIn() } }
                CapsLockWarning()
            }
            Label("Use the same Apple Account as the App Store on your iPhone or iPad. If two-factor authentication is on, Apple will ask for a code next.",
                  systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            CodeFirstNotice()
            // Documentation captures leave out the tester hint, so they look like the real sheet.
            if preparation.isFixture, !Self.captures {
                Text("Preview: a password containing “wrong” fails, an email containing “offline” can’t connect, and the code 000000 is refused.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func working(_ progress: SignInProgress, since: Date) -> some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(since))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(workingTitle(progress)).fontWeight(.medium)
                    Spacer()
                    if elapsed >= 5 {
                        Text(Duration.seconds(Int(elapsed)).formatted(.time(pattern: .minuteSecond)))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Text(workingDetail(progress, elapsed: elapsed))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
    }

    private func workingTitle(_ progress: SignInProgress) -> String {
        switch progress {
        case .starting: "Contacting Apple…"
        case .preparing: "Setting up sign-in on this Mac…"
        case .verifying, .needsCode, .wrongCode: "Checking with Apple…"
        }
    }

    private func workingDetail(_ progress: SignInProgress, elapsed: TimeInterval) -> String {
        switch progress {
        case .preparing where elapsed > 120:
            "Still working. This one-time setup can take up to several minutes on a slow connection. You can keep this window open and use other apps."
        case .preparing:
            "The first sign-in on a Mac prepares a secure identity with Apple. It can take a minute or two and only happens once."
        case .starting where elapsed > 30, .verifying where elapsed > 30, .needsCode where elapsed > 30,
             .wrongCode where elapsed > 30:
            "Apple is taking longer than usual. Luna keeps waiting and tells you if something goes wrong."
        case .starting:
            "Sending your email and password to Apple."
        case .verifying, .needsCode, .wrongCode:
            "Confirming your sign-in and saving it in your Keychain. If macOS asks whether ipatool may use the Keychain, choose Always Allow."
        }
    }

    private func codeStep(since: Date) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if preparation.codeWasWrong {
                Label("That code wasn’t right. Enter the newest code.", systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            CodeField(code: $code, focus: $focus, submit: submitCode)
            CodeFirstNotice()
            TimelineView(.periodic(from: since, by: 5)) { context in
                let waited = context.date.timeIntervalSince(since)
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text("Look for **Apple Account Sign-In Requested** on your iPhone, iPad or Mac. Choose **Allow**, and the code appears.")
                    } icon: {
                        Image(systemName: "bell.badge")
                    }
                    if preparation.signedInBefore || waited > 30 {
                        // Apple asks for a code before it checks the password, so a code request
                        // doesn't mean the password was right.
                        VStack(alignment: .leading, spacing: 6) {
                            Label(preparation.signedInBefore
                                  ? "This Mac has signed in before, so Apple often skips the code. The email or password may be wrong."
                                  : "No pop-up on any device? The email or password may be wrong, since Apple asks for a code before it checks them. The pop-up can also fail to arrive: then get a code in Settings.",
                                  systemImage: "questionmark.circle")
                                .foregroundStyle(.orange)
                            Button("Check Email and Password") { preparation.reviseDetails() }
                                .controlSize(.small)
                        }
                    }
                    if waited > 45 || (preparation.codeRequests > 1 && !preparation.codeWasWrong) {
                        Label("Sure the details are right? You can get a code yourself in Settings. It works just as well.",
                              systemImage: "hand.point.right")
                            .foregroundStyle(.secondary)
                    }
                    if preparation.codeRequests >= 3 {
                        Label("Apple may lock sign-in for a while after many attempts. If codes keep failing, wait 15 minutes before trying again.",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: waited > 45) { _, late in if late { withAnimation { showCodeHelp = true } } }
            }
            Expander("Didn’t get a code?", isExpanded: $showCodeHelp) { ManualCodeHelp() }
        }
    }

    private func failed(_ failure: SignInFailure) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !failure.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What to try").font(.callout.weight(.semibold))
                    ForEach(Array(failure.suggestions.enumerated()), id: \.offset) { index, suggestion in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                            Text(suggestion).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.callout)
                    }
                }
            }
            if case .incorrectCredentials = failure { CapsLockWarning() }
            if failure == .codeRejected || failure == .codeFormat {
                Expander("How to get a code from Settings", isExpanded: $showCodeHelp) { ManualCodeHelp() }
            }
            if let link = failure.helpLink {
                Link(destination: link) {
                    Label(linkTitle(failure), systemImage: "arrow.up.forward.app")
                }
                .font(.callout)
            }
            if let detail = failure.technicalDetail, !failure.explanation.contains(detail) {
                Expander("Details from Apple", isExpanded: $showDetails) {
                    Text(detail)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private func done(_ name: String?) -> some View {
        if !preparation.isFixture {
            doneNote
        }
    }

    private var doneNote: some View {
        Label("Your session is saved in your Keychain. You can sign out any time in Settings › Apple Account.",
              systemImage: "key.fill")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var emailProblem: AccountSignIn.AccountNameProblem? { AccountSignIn.accountNameProblem(email) }
    private var visibleEmailProblem: AccountSignIn.AccountNameProblem? {
        guard checkedEmail, let problem = emailProblem, problem != .empty else { return nil }
        return problem
    }
    private var canSubmitForm: Bool { !trimmedEmail.isEmpty && !password.isEmpty && preparation.canSignIn }
    private var digits: String { code.filter(\.isWholeNumber) }

    private func signIn() {
        guard canSubmitForm else { return }
        checkedEmail = true
        // Apple would ask for a code even for input that can't be an Apple Account, so question it
        // here. The person can still continue: the check may be wrong about an unusual address.
        if emailProblem != nil, !confirmedEmail {
            confirmEmail = true
            return
        }
        startSignIn()
    }

    private func startSignIn() {
        copied = false
        showCodeHelp = false
        preparation.signIn(email: trimmedEmail, password: password)
    }

    private func submitCode() {
        guard digits.count == 6 else { return }
        preparation.submitCode(digits)
    }

    private func close() {
        preparation.cancelSignIn()
        dismiss()
    }

    private func linkTitle(_ failure: SignInFailure) -> String {
        switch failure {
        case .incorrectCredentials: "Reset your password at iforgot.apple.com"
        case .accountDisabled: "Unlock your account at iforgot.apple.com"
        case .appleUnavailable: "Check Apple System Status"
        case .codeRejected: "Check that your password works at iCloud.com"
        default: "Open Apple’s page"
        }
    }

    private func copyDetails(_ failure: SignInFailure) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        var lines = ["Luna \(version) sign-in problem", "macOS \(system)", "\(failure.title). \(failure.explanation)"]
        if let detail = failure.technicalDetail { lines.append("Detail: \(detail)") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        copied = true
    }
}

// MARK: - Code entry

/// Six large digit boxes over one invisible field, so typing, pasting and deleting all behave
/// like a normal text field. A full code submits by itself.
private struct CodeField: View {
    @Binding var code: String
    var focus: FocusState<AccountSignInView.Field?>.Binding
    var submit: () -> Void

    var body: some View {
        let digits = Array(code.filter(\.isWholeNumber).prefix(6))
        ZStack {
            // The real field sits under the opaque boxes, with no caret, ring or text of its own.
            TextField("", text: $code)
                .textContentType(.oneTimeCode)
                .textFieldStyle(.plain)
                .foregroundStyle(.clear)
                .tint(.clear)
                .focusEffectDisabled()
                .focused(focus, equals: .code)
                .frame(width: 300, height: 30)
                .accessibilityLabel("Verification code")
                .onChange(of: code) { _, value in
                    let clean = String(value.filter(\.isWholeNumber).prefix(6))
                    if clean != value { code = clean }
                    if clean.count == 6 { submit() }
                }
                .onSubmit(submit)
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { index in
                    let active = index == digits.count && focus.wrappedValue == .code
                    Text(index < digits.count ? String(digits[index]) : "")
                        .font(.system(size: 26, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 44, height: 54)
                        .background(.background, in: .rect(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(active ? Color.accentColor : Color.secondary.opacity(0.35),
                                              lineWidth: active ? 2 : 1)
                        }
                    if index == 2 { Text("–").foregroundStyle(.tertiary) }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = .code }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Caps Lock

private struct CapsLockWarning: View {
    @State private var on = NSEvent.modifierFlags.contains(.capsLock)
    @State private var monitor: Any?

    var body: some View {
        Group {
            if on {
                Label("Caps Lock is on", systemImage: "capslock.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onAppear {
            on = NSEvent.modifierFlags.contains(.capsLock)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                on = event.modifierFlags.contains(.capsLock)
                return event
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

// MARK: - Manual code instructions

/// How to make a code on a trusted device, with a drawn Settings screen for each kind of device.
struct ManualCodeHelp: View {
    enum Device: String, CaseIterable, Identifiable {
        case phone = "iPhone or iPad"
        case mac = "Mac"
        var id: Self { self }
    }

    @State private var device = Device.phone

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Device", selection: $device) {
                ForEach(Device.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(alignment: .top, spacing: 16) {
                SettingsIllustration(device: device)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Color.accentColor, in: .circle)
                            Text(step).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if device == .mac {
                Button("Open Apple Account Settings on This Mac") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
            Text("Enter the code within a minute or two. Codes from Settings work the same as pop-up codes. Older versions say **Password & Security** instead of Sign-In & Security.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link("No other Apple device? Apple’s help for verification codes",
                 destination: URL(string: "https://support.apple.com/102606")!)
                .font(.caption)
        }
    }

    private var steps: [LocalizedStringKey] {
        switch device {
        case .phone:
            ["Open **Settings**.", "Tap **your name** at the top.", "Tap **Sign-In & Security**.",
             "Tap **Two-Factor Authentication**.", "Tap **Get Verification Code**, then type it here."]
        case .mac:
            ["Open the **Apple menu** › **System Settings**.", "Click **your name** at the top of the sidebar.",
             "Click **Sign-In & Security**.", "Next to Two-Factor Authentication, click **Get Verification Code**.",
             "Type the code here."]
        }
    }
}

/// A small drawing of the Settings screen with the path highlighted, ending in the code.
private struct SettingsIllustration: View {
    let device: ManualCodeHelp.Device

    var body: some View {
        Group {
            switch device {
            case .phone: phone
            case .mac: mac
            }
        }
        .environment(\.colorScheme, .light)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle().fill(LinearGradient(colors: [.gray.opacity(0.5), .gray.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 16, height: 16)
                    .overlay(Image(systemName: "person.fill").font(.system(size: 8)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Your Name").font(.system(size: 7.5, weight: .semibold))
                    Text("Apple Account").font(.system(size: 5.5)).foregroundStyle(.secondary)
                }
            }
            .modifier(Highlight(step: 2))
            row("lock.shield.fill", .gray, "Sign-In & Security", step: 3)
            row("checkmark.shield.fill", .blue, "Two-Factor Authentication", step: 4)
            HStack {
                Text("Get Verification Code")
                    .font(.system(size: 6.5, weight: .medium))
                    .foregroundStyle(.blue)
            }
            .modifier(Highlight(step: 5))
            VStack(spacing: 1) {
                Text("Verification Code").font(.system(size: 5.5, weight: .semibold))
                Text("123 456").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background(.white, in: .rect(cornerRadius: 6))
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
        }
        .foregroundStyle(.black)
    }

    private func row(_ symbol: String, _ tint: Color, _ title: String, step: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 6))
                .foregroundStyle(.white)
                .frame(width: 11, height: 11)
                .background(tint, in: .rect(cornerRadius: 2.5))
            Text(title).font(.system(size: 6.5))
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 5)).foregroundStyle(.secondary)
        }
        .modifier(Highlight(step: step))
    }

    private var phone: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Settings").font(.system(size: 10, weight: .bold))
            rows
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(width: 118, height: 196)
        .background(Color(white: 0.95), in: .rect(cornerRadius: 18))
        .overlay(alignment: .top) {
            Capsule().fill(.black).frame(width: 34, height: 8).padding(.top, 5)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(Color(white: 0.15), lineWidth: 4)
        }
    }

    private var mac: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 5, height: 5) }
                Spacer()
                Text("System Settings").font(.system(size: 6, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 6)
            .frame(height: 13)
            .background(Color(white: 0.9))
            rows
                .padding(7)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Color(white: 0.96))
        }
        .frame(width: 150, height: 150)
        .clipShape(.rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.black.opacity(0.2), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }

    private struct Highlight: ViewModifier {
        let step: Int
        func body(content: Content) -> some View {
            HStack(spacing: 3) {
                content
                Text("\(step)")
                    .font(.system(size: 6, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 10, height: 10)
                    .background(Color.accentColor, in: .circle)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(.white, in: .rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1) }
        }
    }
}

// MARK: - Expander

/// A row that opens and closes on a click anywhere on its title.
private struct Expander<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    init(_ title: String, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        _isExpanded = isExpanded
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                    Text(title).fontWeight(.medium)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                content
                    .padding(.leading, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .font(.callout)
    }
}

// MARK: - Apple checks the password last

/// Apple asks for the code before it checks the email and password and never says which was wrong,
/// so Luna says so up front and points to a place that does check the password.
private struct CodeFirstNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Apple asks for a code even when the email or password is wrong, and doesn’t tell Luna which. Luna can’t warn you about a wrong password.",
                  systemImage: "exclamationmark.bubble")
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: URL(string: "https://www.icloud.com")!) {
                Text("Having trouble? Check that your password works at iCloud.com \(Image(systemName: "arrow.up.forward"))")
            }
            .padding(.leading, 24)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Opening links

enum BrowserLink {
    /// Opens a web page in the default browser through Launch Services, like the `open` command.
    @MainActor static func open(_ url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.promptsUserIfNeeded = true
        if let browser = NSWorkspace.shared.urlForApplication(toOpen: url) {
            NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: configuration)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

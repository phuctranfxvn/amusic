import AmusicCore
import SwiftUI

struct AccountView: View {
    @Environment(AppState.self) private var app
    @ViewState private var username = ""
    @ViewState private var password = ""
    @ViewState private var code = ""
    @ViewState private var confirmLogout = false
    @FocusState private var codeFocused: Bool

    private var account: AccountModel { app.account }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Account")).font(.largeTitle.weight(.bold))
                    Text(L("The Apple Music account used for downloads.")).foregroundStyle(.secondary)
                }

                switch account.session {
                case .signedIn(let a, let verified): signedIn(a, verified: verified)
                case .unknown, .checking:
                    Card { HStack { ProgressView().controlSize(.small); Text(L("Checking session…")) } }
                case .signedOut: signInForm
                case .error(let m):
                    Banner(color: .red, symbol: "exclamationmark.octagon.fill", title: L("Could not read the account"), message: m) {
                        Button(L("Retry")) { Task { await account.refresh() } }
                    }
                    signInForm
                }

                Text(L("Requires an Apple ID with an active Apple Music subscription. Only download content you are entitled to, for personal use. amusic never stores your password; the sign-in session is kept in ~/Library/Application Support/amusic/state."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func signedIn(_ a: HelperEvent.AccountInfo, verified: Bool?) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 44)).foregroundStyle(.pink)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(a.name).font(.title3.weight(.semibold))
                        HStack(spacing: 6) {
                            Badge(text: L("Storefront %@", a.region.uppercased()), color: .blue)
                            if verified == true { Badge(text: L("Verified"), color: .green) }
                            if verified == false { Badge(text: L("Session problem"), color: .orange) }
                            if a.locked == true { Badge(text: L("Locked"), color: .red) }
                        }
                    }
                    Spacer()
                }
                if let m = account.checkMessage {
                    Text(m).font(.callout).foregroundStyle(verified == false ? .orange : .secondary)
                }
                HStack {
                    Button(L("Check Session"), systemImage: "checkmark.shield") {
                        Task { await account.refresh(verify: true) }
                    }
                    Spacer()
                    Button(L("Sign Out"), role: .destructive) { confirmLogout = true }
                        .disabled(app.queue.isBusy)
                        .help(app.queue.isBusy ? L("Wait for downloads to finish before signing out") : "")
                }
            }
        }
        .confirmationDialog(L("Sign out %@?", a.name), isPresented: $confirmLogout) {
            Button(L("Sign Out"), role: .destructive) { Task { await account.signOut() } }
        }
    }

    private var signInForm: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Sign in to Apple Music")).font(.title3.weight(.semibold))
                if account.loginStep == .needsCode || account.loginStep == .verifying {
                    Text(L("Enter the 6-digit code Apple just sent to your devices.")).foregroundStyle(.secondary)
                    HStack {
                        TextField("123456", text: $code)
                            .textFieldStyle(.roundedBorder)
                            .font(.title3.monospacedDigit())
                            .frame(width: 140)
                            .focused($codeFocused)
                            .onSubmit(submitCode)
                        Button(L("Verify"), action: submitCode)
                            .buttonStyle(.borderedProminent).tint(.pink)
                            .disabled(code.filter(\.isNumber).count != 6 || account.loginStep == .verifying)
                        if account.loginStep == .verifying { ProgressView().controlSize(.small) }
                        Spacer()
                        Button(L("Cancel")) { account.cancelSignIn() }
                    }
                    .onAppear { codeFocused = true }
                } else {
                    TextField(L("Apple ID (email)"), text: $username)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.username)
                    SecureField(L("Password"), text: $password)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.password)
                        .onSubmit(signIn)
                    HStack {
                        Button(action: signIn) {
                            Text(L("Sign In")).frame(minWidth: 100)
                        }
                        .buttonStyle(.borderedProminent).tint(.pink)
                        .disabled(username.isEmpty || password.isEmpty || account.loginStep != .idle)
                        if account.loginStep == .signingIn {
                            ProgressView().controlSize(.small)
                            Text(L("Signing in…")).foregroundStyle(.secondary)
                        }
                    }
                }
                if let e = account.loginError {
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
                }
            }
        }
    }

    private func signIn() {
        guard !username.isEmpty, !password.isEmpty else { return }
        code = ""
        account.signIn(username: username, password: password)
        password = ""
    }

    private func submitCode() {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { return }
        account.submitCode(digits)
        code = ""
    }
}

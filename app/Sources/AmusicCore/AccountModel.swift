import Foundation

/// Apple Music sign-in state, backed by `amusic-dl account|login|logout`.
@MainActor
@Observable
public final class AccountModel {
    public enum Session: Equatable {
        case unknown, checking, signedOut
        case signedIn(HelperEvent.AccountInfo, verified: Bool?)
        case error(String)
    }

    public enum LoginStep: Equatable {
        case idle, signingIn, needsCode, verifying
    }

    public private(set) var session: Session = .unknown
    public private(set) var loginStep: LoginStep = .idle
    public private(set) var loginError: String?
    public private(set) var checkMessage: String?
    public var helperPath = ""

    private var loginProcess: HelperProcess?

    public init() {}

    public var account: HelperEvent.AccountInfo? {
        if case .signedIn(let a, _) = session { return a }
        return nil
    }

    /// Reads stored accounts; with `verify`, also runs a live key check.
    public func refresh(verify: Bool = false) async {
        if session == .unknown || verify { session = .checking }
        checkMessage = nil
        do {
            var args = ["account"]
            if verify { args.append("--check") }
            let r = try await HelperProcess.collect(arguments: args, helperOverride: helperPath)
            guard case .account(let st)? = r.events.last(where: { if case .account = $0 { true } else { false } }) else {
                session = .error(Self.message(from: r) ?? L("Could not read the account status"))
                return
            }
            guard let acct = st.accounts.first(where: { $0.isDefault == true }) ?? st.accounts.first else {
                session = .signedOut
                return
            }
            var verified: Bool?
            if let c = st.check {
                verified = c.ok
                checkMessage = c.ok
                    ? L("Session valid · %@ · %lld ms", c.region?.uppercased() ?? acct.region.uppercased(), c.latencyMS ?? 0)
                    : L("Check failed: %@", c.message ?? c.code ?? L("error"))
            }
            session = .signedIn(acct, verified: verified)
        } catch {
            session = .error(error.localizedDescription)
        }
    }

    /// Starts sign-in. When Apple asks for a code, `loginStep` becomes `.needsCode`.
    public func signIn(username: String, password: String) {
        guard loginProcess == nil else { return }
        loginError = nil
        loginStep = .signingIn
        let proc: HelperProcess
        do {
            proc = try HelperProcess(arguments: ["login", "--username", username], helperOverride: helperPath)
        } catch {
            loginError = error.localizedDescription
            loginStep = .idle
            return
        }
        loginProcess = proc
        proc.send(line: password)
        Task { @MainActor in
            var logs: [String] = []
            var lastError: String?
            for await out in proc.output {
                switch out {
                case .event(.needs2FA):
                    self.loginStep = .needsCode
                case .event(.warning(_, let m)):
                    self.loginError = m == "two-factor code rejected, try again" ? L("Wrong code, try again.") : m
                    self.loginStep = .needsCode
                case .event(.loggedIn(let a)):
                    if let a { self.session = .signedIn(a, verified: nil) }
                case .event(.error(_, let m)):
                    lastError = m
                case .log(let l):
                    logs.append(l)
                case .exit(let code):
                    if code != HelperExit.ok {
                        self.loginError = Self.friendly(lastError ?? logs.last ?? L("Sign-in failed (code %lld)", Int(code)))
                    }
                default:
                    break
                }
            }
            self.loginProcess = nil
            self.loginStep = .idle
            await self.refresh()
        }
    }

    public func submitCode(_ code: String) {
        loginError = nil
        loginStep = .verifying
        loginProcess?.send(line: code.trimmingCharacters(in: .whitespaces))
    }

    public func cancelSignIn() {
        loginProcess?.terminate()
    }

    public func signOut() async {
        _ = try? await HelperProcess.collect(arguments: ["logout"], helperOverride: helperPath)
        checkMessage = nil
        await refresh()
    }

    private static func message(from r: (events: [HelperEvent], logs: [String], status: Int32)) -> String? {
        for e in r.events.reversed() { if case .error(_, let m) = e { return m } }
        return r.logs.last
    }

    private static func friendly(_ m: String) -> String {
        if m.contains("authentication failed") { return L("Wrong Apple ID or password.") }
        if m.contains("two-factor code not provided") { return L("Sign-in cancelled.") }
        return m
    }
}

/// Resolves links for the Preview Tracks sheet.
public struct PreviewItem: Identifiable, Sendable {
    public var id: String { link }
    public var link: String
    public var result: Result<HelperEvent.Resolved, PreviewError>
}

public struct PreviewError: Error, Sendable {
    public var message: String
}

public enum Previewer {
    public static func resolve(_ links: [String], helperPath: String) async -> [PreviewItem] {
        await withTaskGroup(of: (Int, PreviewItem).self) { group in
            for (i, link) in links.enumerated() {
                group.addTask {
                    do {
                        let r = try await HelperProcess.collect(arguments: ["resolve", link], helperOverride: helperPath)
                        for e in r.events {
                            if case .resolved(let res) = e { return (i, PreviewItem(link: link, result: .success(res))) }
                        }
                        let msg = r.events.compactMap { if case .error(_, let m) = $0 { m } else { nil } }.last
                            ?? r.logs.last ?? L("Could not read the link")
                        return (i, PreviewItem(link: link, result: .failure(PreviewError(message: msg))))
                    } catch {
                        return (i, PreviewItem(link: link, result: .failure(PreviewError(message: error.localizedDescription))))
                    }
                }
            }
            var out: [(Int, PreviewItem)] = []
            for await x in group { out.append(x) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}

import SwiftUI
import AuthenticationServices
import UIKit

private final class WebAuthPresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WebAuthPresentationProvider()

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
            return window
        }
        return scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}

@MainActor
private final class WebAuthSessionCoordinator {
    static let shared = WebAuthSessionCoordinator()

    private var activeSession: ASWebAuthenticationSession?

    func cancel() {
        activeSession?.cancel()
        activeSession = nil
    }

    func start(
        url: URL,
        callbackURLScheme: String,
        completion: @escaping @MainActor (URL?, Error?) -> Void
    ) {
        cancel()
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackURLScheme) { [weak self] callbackURL, error in
            Task { @MainActor in
                self?.activeSession = nil
                completion(callbackURL, error)
            }
        }
        session.presentationContextProvider = WebAuthPresentationProvider.shared
        session.prefersEphemeralWebBrowserSession = false
        activeSession = session
        if !session.start() {
            activeSession = nil
            completion(nil, ASWebAuthenticationSessionError(.presentationContextInvalid))
        }
    }
}

struct AuthSheetView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.dismiss) private var dismiss

    @State private var isRegisterMode = false
    @State private var account = ""
    @State private var password = ""
    @State private var nickname = ""
    @State private var inviteCode = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker(L10n.t("模式", "モード"), selection: $isRegisterMode) {
                    Text(L10n.t("登录", "ログイン")).tag(false)
                    Text(L10n.t("注册", "新規登録")).tag(true)
                }
                .pickerStyle(.segmented)

                Section(L10n.t("本地账号", "ローカルアカウント")) {
                    TextField(L10n.t("用户名 / 账号", "ユーザー名 / アカウント"), text: $account)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(L10n.t("密码", "パスワード"), text: $password)
                    if isRegisterMode {
                        TextField(L10n.t("昵称 (可选)", "ニックネーム (任意)"), text: $nickname)
                        TextField(L10n.t("邀请码 (按服务器要求)", "招待コード (サーバー設定による)"), text: $inviteCode)
                            .textInputAutocapitalization(.never)
                    }

                    Button(isSubmitting
                        ? L10n.t("处理中...", "処理中...")
                        : (isRegisterMode ? L10n.t("注册并登录", "登録してログイン") : L10n.t("立即登录", "ログイン"))
                    ) {
                        submitLocal()
                    }
                    .disabled(isSubmitting || account.isEmpty || password.isEmpty)
                }

                Section(L10n.t("第三方快捷登录", "外部アカウントログイン")) {
                    Button {
                        startOAuth(provider: "linuxdo")
                    } label: {
                        Label(L10n.t("使用 LinuxDo 登录", "LinuxDo でログイン"), systemImage: "globe")
                    }
                    .disabled(isSubmitting)

                    Button {
                        startOAuth(provider: "github")
                    } label: {
                        Label(L10n.t("使用 GitHub 登录", "GitHub でログイン"), systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .disabled(isSubmitting)
                }

                if let errorMessage = errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle(isRegisterMode ? L10n.t("注册账号", "新規登録") : L10n.t("登录账号", "ログイン"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) {
                        WebAuthSessionCoordinator.shared.cancel()
                        dismiss()
                    }
                }
            }
        }
    }

    private func submitLocal() {
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInvite = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentPassword = password
        let registerMode = isRegisterMode
        guard !isSubmitting, !trimmedAccount.isEmpty, !currentPassword.isEmpty else { return }

        isSubmitting = true
        errorMessage = nil
        Task {
            defer { isSubmitting = false }
            do {
                if registerMode {
                    try await auth.register(
                        account: trimmedAccount,
                        password: currentPassword,
                        inviteCode: trimmedInvite.isEmpty ? nil : trimmedInvite,
                        nickname: trimmedNickname.isEmpty ? nil : trimmedNickname
                    )
                } else {
                    try await auth.login(account: trimmedAccount, password: currentPassword)
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startOAuth(provider: String) {
        guard !isSubmitting else { return }
        errorMessage = nil
        Task {
            guard let url = await auth.oauthLoginURL(provider: provider) else {
                errorMessage = L10n.t("无法获取 OAuth 登录地址", "OAuth ログインURLを取得できませんでした")
                return
            }
            WebAuthSessionCoordinator.shared.start(url: url, callbackURLScheme: "dlmusic") { callbackURL, error in
                if let error = error {
                    if (error as NSError).code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        self.errorMessage = error.localizedDescription
                    }
                    return
                }
                guard let callbackURL = callbackURL else { return }
                isSubmitting = true
                Task { @MainActor in
                    defer { isSubmitting = false }
                    let ok = await auth.handleOAuthCallback(url: callbackURL)
                    if ok {
                        dismiss()
                    } else {
                        errorMessage = auth.kickedBannerMessage ?? L10n.t("OAuth 认证失败", "OAuth 認証に失敗しました")
                    }
                }
            }
        }
    }
}

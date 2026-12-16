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

                    Button {
                        startOAuth(provider: "github")
                    } label: {
                        Label(L10n.t("使用 GitHub 登录", "GitHub でログイン"), systemImage: "chevron.left.forwardslash.chevron.right")
                    }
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
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
        }
    }

    private func submitLocal() {
        isSubmitting = true
        errorMessage = nil
        Task {
            defer { isSubmitting = false }
            do {
                if isRegisterMode {
                    try await auth.register(
                        account: account,
                        password: password,
                        inviteCode: inviteCode.isEmpty ? nil : inviteCode,
                        nickname: nickname.isEmpty ? nil : nickname
                    )
                } else {
                    try await auth.login(account: account, password: password)
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startOAuth(provider: String) {
        Task {
            guard let url = await auth.oauthLoginURL(provider: provider) else { return }
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "dlmusic") { callbackURL, error in
                if let error = error {
                    Task { @MainActor in
                        if (error as NSError).code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                            self.errorMessage = error.localizedDescription
                        }
                    }
                    return
                }
                guard let callbackURL = callbackURL else { return }
                Task { @MainActor in
                    let ok = await auth.handleOAuthCallback(url: callbackURL)
                    if ok {
                        dismiss()
                    } else {
                        errorMessage = auth.kickedBannerMessage ?? L10n.t("OAuth 认证失败", "OAuth 認証に失敗しました")
                    }
                }
            }
            session.presentationContextProvider = WebAuthPresentationProvider.shared
            session.prefersEphemeralWebBrowserSession = false
            session.start()
        }
    }
}

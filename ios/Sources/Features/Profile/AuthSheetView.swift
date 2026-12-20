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
            ScrollView {
                VStack(spacing: 20) {
                    // Welcoming brand header
                    VStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [.accentColor, .purple],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 60, height: 60)
                                .shadow(color: Color.accentColor.opacity(0.35), radius: 12, y: 6)
                            Image(systemName: "waveform")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundColor(.white)
                        }
                        Text(isRegisterMode ? L10n.t("创建账号", "アカウント作成") : L10n.t("欢迎回来", "おかえりなさい"))
                            .font(.title2.bold())
                            .foregroundColor(.primary)
                        Text(L10n.t("同步云端歌单、收藏与无损播放配额", "プレイリスト・お気に入り・ロスレス再生枠を同期"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    // Prominent OAuth quick-login buttons
                    VStack(spacing: 10) {
                        oauthButton(
                            title: L10n.t("使用 LinuxDo 登录", "LinuxDo でログイン"),
                            systemImage: "globe",
                            iconTint: .blue,
                            provider: "linuxdo"
                        )
                        oauthButton(
                            title: L10n.t("使用 GitHub 登录", "GitHub でログイン"),
                            systemImage: "chevron.left.forwardslash.chevron.right",
                            iconTint: .primary,
                            provider: "github"
                        )
                    }

                    // Clean divider
                    HStack(spacing: 12) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.12))
                            .frame(height: 0.75)
                        Text(L10n.t("或", "または"))
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                        Rectangle()
                            .fill(Color.primary.opacity(0.12))
                            .frame(height: 0.75)
                    }
                    .padding(.horizontal, 4)

                    // Mode toggle
                    Picker(L10n.t("模式", "モード"), selection: $isRegisterMode) {
                        Text(L10n.t("登录", "ログイン")).tag(false)
                        Text(L10n.t("注册", "新規登録")).tag(true)
                    }
                    .pickerStyle(.segmented)

                    // Local account form card
                    VStack(spacing: 0) {
                        authInputRow(systemImage: "person") {
                            TextField(L10n.t("用户名 / 账号", "ユーザー名 / アカウント"), text: $account)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        Divider().padding(.leading, 46)
                        authInputRow(systemImage: "lock") {
                            SecureField(L10n.t("密码", "パスワード"), text: $password)
                        }
                        if isRegisterMode {
                            Divider().padding(.leading, 46)
                            authInputRow(systemImage: "face.smiling") {
                                TextField(L10n.t("昵称 (可选)", "ニックネーム (任意)"), text: $nickname)
                            }
                            Divider().padding(.leading, 46)
                            authInputRow(systemImage: "ticket") {
                                TextField(L10n.t("邀请码 (按服务器要求)", "招待コード (サーバー設定による)"), text: $inviteCode)
                                    .textInputAutocapitalization(.never)
                            }
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                    )

                    if let errorMessage = errorMessage {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundColor(.red)
                                .padding(.top, 1)
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundColor(.red)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color.red.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.red.opacity(0.28), lineWidth: 0.75)
                        )
                    }

                    // Primary submit CTA
                    let isDisabled = isSubmitting || account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty
                    Button {
                        submitLocal()
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(isSubmitting
                                ? L10n.t("处理中...", "処理中...")
                                : (isRegisterMode ? L10n.t("注册并登录", "登録してログイン") : L10n.t("立即登录", "ログイン"))
                            )
                            .font(.headline)
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(isDisabled ? Color.accentColor.opacity(0.45) : Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(isDisabled)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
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

    private func oauthButton(title: String, systemImage: String, iconTint: Color, provider: String) -> some View {
        Button {
            startOAuth(provider: provider)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(iconTint)
                    .frame(width: 28, height: 28)
                    .background(iconTint.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(Color(.tertiaryLabel))
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
    }

    private func authInputRow<Field: View>(systemImage: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundColor(.secondary)
                .frame(width: 22, alignment: .center)
            field()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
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

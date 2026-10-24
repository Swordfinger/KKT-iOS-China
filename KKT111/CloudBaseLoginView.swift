import SwiftUI

enum CloudBaseLoginMethod: String, Identifiable {
    case username, phone
    var id: String { rawValue }
}

struct CloudBaseLoginView: View {
    let store: AppStore
    let method: CloudBaseLoginMethod
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var phone = ""
    @State private var code = ""
    @State private var challenge: CloudBasePhoneChallenge?
    @State private var nextSMSAt = Date.distantPast
    @State private var captcha: CloudBaseCaptcha?
    @State private var captchaAnswer = ""
    @State private var needsCaptcha = false
    @State private var errorMessage: String?
    @State private var busy = false
    @State private var pendingTask: Task<Void, Never>?

    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var normalizedPhone: String? { try? CloudBasePhoneNumber.normalize(phone) }

    var body: some View {
        NavigationStack {
            Form {
                if method == .username {
                    Section {
                        TextField("Username", text: $username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("login.username")
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .accessibilityIdentifier("login.password")
                    }
                } else {
                    Section {
                        HStack {
                            Text("+86")
                            TextField("Phone Number", text: $phone)
                                .keyboardType(.phonePad)
                                .textContentType(.telephoneNumber)
                                .accessibilityIdentifier("login.phone")
                        }
                        HStack {
                            TextField("SMS Code", text: $code)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .accessibilityIdentifier("login.sms-code")
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                let remaining = max(0, Int(ceil(nextSMSAt.timeIntervalSince(context.date))))
                                Button {
                                    run { await sendSMS() }
                                } label: {
                                    if remaining > 0 { Text("Resend in \(remaining)s").monospacedDigit() }
                                    else { Text("Send Code") }
                                }
                                .disabled(busy || remaining > 0 || normalizedPhone == nil)
                            }
                        }
                    } footer: {
                        Text("Use a mainland China phone number already linked to your account.")
                    }
                    if let challenge {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(challenge.expiresAt > context.date
                                 ? String(localized: "Code sent. Check your messages.")
                                 : String(localized: "Code expired. Request a new code."))
                                .font(.footnote)
                        }
                    }
                }

                if needsCaptcha {
                    Section("Image Verification") {
                        if let captcha, let image = UIImage(data: captcha.imageData) {
                            Image(uiImage: image)
                                .resizable().scaledToFit().frame(height: 64)
                                .accessibilityLabel("Verification image")
                        }
                        TextField("Characters in the image", text: $captchaAnswer)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Refresh Image") { run { await loadCaptcha() } }
                    }
                }

                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundStyle(theme.accent)
                        .accessibilityIdentifier("login.error")
                }
                Section {
                    Button {
                        run { await signIn() }
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Text("Sign In")
                        }
                    }
                    .buttonStyle(PrimaryActionButtonStyle(theme: theme))
                    .disabled(!canSignIn || busy)
                    .accessibilityIdentifier("login.submit")
                }
                .listRowBackground(Color.clear)
            }
            .disabled(busy || store.isLoading)
            .scrollContentBackground(.hidden)
            .background(theme.canvas)
            .navigationTitle(method == .username ? String(localized: "Username Sign-In") : String(localized: "Phone Sign-In"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onChange(of: phone) { _, _ in
            // A code is valid only for the phone that requested it; keep the resend cooldown.
            if challenge?.phoneNumber != normalizedPhone { challenge = nil; code = "" }
        }
        .onDisappear {
            pendingTask?.cancel()
            if !store.isSignedIn && store.isLoading { store.signOut() }
            password = ""
            code = ""
        }
    }

    private var canSignIn: Bool {
        if method == .username {
            return !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
                && (!needsCaptcha || (captcha != nil && !captchaAnswer.isEmpty))
        }
        return challenge != nil && challenge?.phoneNumber == normalizedPhone
            && code.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    private func run(_ operation: @escaping @MainActor () async -> Void) {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        pendingTask = Task { @MainActor in
            await operation()
            busy = false
        }
    }

    private func captchaToken() async throws -> String? {
        guard needsCaptcha else { return nil }
        guard let captcha, !captchaAnswer.isEmpty else {
            throw CloudBaseError.remote(status: 400, code: "captcha_required")
        }
        return try await store.verifyLoginCaptcha(captcha, answer: captchaAnswer)
    }

    private func sendSMS() async {
        guard nextSMSAt <= Date() else { return }
        do {
            let token = try await captchaToken()
            let sent = try await store.requestPhoneCode(phoneNumber: phone, captchaToken: token)
            try Task.checkCancellation()
            challenge = sent
            code = ""
            nextSMSAt = sent.resendAfter
            needsCaptcha = false
            captcha = nil
            captchaAnswer = ""
        } catch { await show(error) }
    }

    private func signIn() async {
        do {
            let token = try await captchaToken()
            let success: Bool
            if method == .username {
                success = await store.signInWithAccount(username: username, password: password, captchaToken: token)
            } else {
                guard let challenge, challenge.phoneNumber == normalizedPhone else {
                    throw CloudBaseError.invalidVerificationCode
                }
                success = await store.signInWithPhone(challenge: challenge, code: code, captchaToken: token)
            }
            try Task.checkCancellation()
            if success { dismiss() }
            else {
                errorMessage = store.networkError
                if store.loginRequiresCaptcha || needsCaptcha { await loadCaptcha() }
            }
        } catch { await show(error) }
    }

    private func show(_ error: Error) async {
        guard !(error is CancellationError), !Task.isCancelled else { return }
        errorMessage = error.localizedDescription
        if (error as? CloudBaseError)?.requiresCaptcha == true || needsCaptcha { await loadCaptcha() }
    }

    private func loadCaptcha() async {
        needsCaptcha = true
        captcha = nil
        captchaAnswer = ""
        do { captcha = try await store.requestLoginCaptcha() }
        catch {
            if !(error is CancellationError), !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}

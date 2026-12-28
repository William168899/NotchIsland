import AppKit
import SwiftUI

struct PracticeSettings: View {
    @ObservedObject var practice: PreviewPractice
    @ObservedObject var loginItem: LoginItem
    let clearSession: () -> Void
    let trySample: () -> Void
    @StateObject private var credentials = CredentialEditor()
    @ViewState private var checked = false
    @ViewState private var confirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "book.closed.fill").font(.system(size: 19))
                    .foregroundStyle(.white).frame(width: 39, height: 39)
                    .background(StudyColor.brand, in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Margin Study").font(.system(size: 20, weight: .semibold, design: .serif))
                    #if NOTCHISLAND_EMBEDDED
                    Text("Built into Notcha").font(.callout).foregroundStyle(StudyColor.muted)
                    #else
                    Text("Runs in the menu bar").font(.callout).foregroundStyle(StudyColor.muted)
                    #endif
                }
                Spacer()
                Button(action: trySample) {
                    Label("Try sample", systemImage: "play.fill")
                }
                .help("Open a sample question and answer that work offline.")
            }
            .padding(.horizontal, 22).padding(.vertical, 17)
            Picker("Settings", selection: $practice.settingsSection) {
                ForEach(PreviewPractice.SettingsSection.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden().pickerStyle(.segmented)
            .padding(.horizontal, 21).padding(.bottom, 12)

            Divider()
            Group {
                switch practice.settingsSection {
                case .general: general
                case .answers: answers
                case .privacy: privacy
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(StudyColor.accent)
        .background(StudyColor.desk)
        .frame(minWidth: 480, idealWidth: 550, minHeight: 430, idealHeight: 570)
        .onAppear {
            loginItem.refresh()
            practice.refreshPermission()
        }
    }

    private var general: some View {
        Form {
            Section("Screen reading") {
                HStack {
                    Label(practice.hasPermission ? "Screen Recording allowed" : "Screen Recording needed",
                          systemImage: practice.hasPermission ? "checkmark.circle.fill" : "viewfinder")
                        .foregroundStyle(practice.hasPermission ? StudyColor.accent : StudyColor.warning)
                    Spacer()
                    if practice.hasPermission {
                        Button("Manage…") { practice.openPermissionSettings() }
                    } else {
                        Button("Allow…") { practice.requestPermission() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                Text(practice.hasPermission
                     ? "Reads only the area you select. Some apps block capture."
                     : "Look for Notcha in Screen & System Audio Recording. Screen capture starts only when you ask.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Shortcut") {
                Toggle("Enable area selection in other apps", isOn: $practice.globalShortcutsEnabled)
                shortcut("Select an area", keys: practice.regionShortcut)
                Toggle("Include Shift in the shortcut", isOn: $practice.useAlternateShortcuts)
                if let issue = practice.hotkeyIssue {
                    Text(issue).foregroundStyle(StudyColor.warning)
                }
            }
            #if NOTCHISLAND_EMBEDDED
            Section("Notcha") {
                Text("Click the book in the island to read the last answer. Manage answer previews and startup in the Notcha menu.")
            }
            #else
            Section("Menu bar") {
                Toggle("Open at login", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { enabled in Task { await loginItem.setEnabled(enabled) } }
                ))
                .disabled(loginItem.isUpdating || loginItem.needsApproval)
                if let message = loginItem.message {
                    Text(message).foregroundStyle(.secondary)
                    Button("Open Login Items…") { loginItem.openSettings() }
                }
                Toggle("Open answer panel automatically", isOn: $practice.opensAnswerPanel)
                Text("Click the answer in the menu bar to see the explanation.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            #endif
        }
    }

    private func shortcut(_ title: String, keys: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                ForEach(Array(keys), id: \.self) { key in
                    Text(String(key)).font(.system(size: 12, weight: .medium, design: .rounded))
                        .frame(width: 23, height: 21)
                        .background(StudyColor.iconWell, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .foregroundStyle(StudyColor.ink)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(keys)
        }
    }

    private var answers: some View {
        Form {
            Section("Answer provider") {
                Picker("Provider", selection: $practice.provider) {
                    ForEach(PracticeProviderKind.allCases) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .onChange(of: practice.provider) { _, _ in checked = false }
                switch practice.provider {
                case .chatGPT:
                    ChatGPTSettings(plan: practice.plan)
                case .apple:
                    LabeledContent("Model", value: "Apple Intelligence on-device")
                    Text("Questions stay on this Mac. Images need a compatible vision model on macOS 27 or later.")
                    if let reason = StudyTutor.aiUnavailableReason {
                        Text(reason).foregroundStyle(.secondary)
                    }
                case .openAI:
                    TextField("Model", text: $practice.model)
                        .onAppear { credentials.checkSavedKey(); practice.keyStatus(credentials.hasKey) }
                    if practice.model != PracticeProviderConfiguration.defaultModel {
                        Button("Use default model") { practice.model = PracticeProviderConfiguration.defaultModel }
                    }
                    SecureField("OpenAI API key", text: $credentials.key)
                    HStack {
                        Button("Save API Key") { credentials.save(); practice.keyStatus(credentials.hasKey); checked = false }
                            .disabled(credentials.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Remove API Key") { credentials.remove(); practice.keyStatus(credentials.hasKey); checked = false }
                            .disabled(!credentials.hasKey)
                        if credentials.hasKey {
                            Text("Stored in Keychain").foregroundStyle(.secondary)
                        }
                    }
                    Text("API usage is billed separately. Choose ChatGPT plan above to use your ChatGPT allowance.")
                    if let status = credentials.status {
                        Text(status).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Check setup") {
                        let kind = practice.provider
                        Task { @MainActor in
                            if kind == .chatGPT { await practice.plan.load(refresh: true) }
                            if kind == .openAI {
                                credentials.checkSavedKey()
                                practice.keyStatus(credentials.hasKey)
                            }
                            if kind == practice.provider { checked = true }
                        }
                    }
                    Text("No question or screenshot is sent.").font(.caption).foregroundStyle(.secondary)
                }
                if checked {
                    if practice.provider == .chatGPT {
                        PlanCheck(plan: practice.plan)
                    } else {
                        Text(practice.answerStatus.explanation).font(.callout)
                    }
                }
                if practice.provider != .apple {
                    Toggle("Faster answers", isOn: $practice.quickAnswers)
                    Text("Uses shorter explanations on supported models. Turn this off for more detail.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Label("Local math", systemImage: "function")
                    .fontWeight(.medium)
                Text("Arithmetic, roots and powers like √144 + 2³ run on this Mac before any provider is contacted. They work offline and use no credits.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var privacy: some View {
        Form {
            Section("Questions and privacy") {
                Toggle("Clear questions and answers on lock or sleep", isOn: $practice.clearOnLock)
                Text("The captured image is released after processing. Only the last answer and the current editor contents stay in memory until replaced, cleared or you quit.")
                Text("ChatGPT plan and OpenAI API send questions and included images to OpenAI. Apple Intelligence and simple calculations run on this Mac.")
                    .foregroundStyle(.secondary)
                Button("Clear questions and answers…") { confirmingClear = true }
                    .confirmationDialog("Clear this session?", isPresented: $confirmingClear) {
                        Button("Clear Questions and Answers", role: .destructive, action: clearSession)
                    } message: {
                        Text("This clears the current editor and latest capture, including their answers, on this Mac. Clipboard contents and provider records are unchanged.")
                    }
            }
            Section("Notcha") {
                Text("If previews are enabled, Notcha receives the short answer on this Mac. Opening the book requests the explanation. The image and original question stay out of the island.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct PlanRecovery: View {
    let error: ChatGPTError
    @ObservedObject var plan: ChatGPTPlan
    let openSettings: () -> Void

    var body: some View {
        HStack {
            if error == .usageLimit {
                Link("Check usage", destination: ChatGPTPlan.usageURL)
                if plan.usagePaused {
                    Button("Resume") { plan.resumeUsage() }
                    .buttonStyle(.borderedProminent)
                }
            }
            Button("Settings…", action: openSettings)
        }
    }
}

// Keep the result current if the user switches accounts or signs out.
private struct PlanCheck: View {
    @ObservedObject var plan: ChatGPTPlan
    var body: some View { Text(plan.setupStatus.explanation).font(.callout) }
}

private struct ChatGPTSettings: View {
    @ObservedObject var plan: ChatGPTPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if plan.choices.count > 1 {
                Picker("Account", selection: Binding(
                    get: { plan.selectedID },
                    set: { clientID in Task { await plan.selectAccount(clientID) } }
                )) {
                    ForEach(plan.choices) { choice in
                        Text(choice.label).tag(choice.id)
                    }
                }
                .disabled(plan.busy)
            } else if let account = plan.choices.first, plan.signedIn {
                LabeledContent("Account", value: account.label)
            }

            if plan.authorized {
                if !plan.models.isEmpty {
                    Picker("Model", selection: Binding(get: { plan.modelID }, set: { plan.selectModel($0) })) {
                        ForEach(plan.models) { model in
                            Text(model.displayName).tag(model.slug)
                        }
                    }
                    .disabled(plan.busy)
                }
                if plan.usagePaused {
                    Label("Plan requests paused", systemImage: "pause.circle.fill")
                        .foregroundStyle(StudyColor.warning)
                    Text("When access returns, choose Resume and ask again. Local math is still available.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Label("Connected to ChatGPT", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(StudyColor.accent)
                }
            } else {
                Text("Sign in and approve plan usage to use your included allowance. No API key needed.")
            }

            if plan.waitingForBrowser {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Finish signing in with your browser.")
                    Spacer()
                    Button("Cancel") { plan.cancelSignIn() }
                }
            } else {
                HStack {
                    if !plan.authorized {
                        Button(plan.signedIn ? "Allow Plan Usage" : "Continue with ChatGPT") {
                            Task { await plan.connect() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(plan.busy)
                    } else if plan.usagePaused {
                        Button("Resume") { plan.resumeUsage() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Refresh Models") { Task { await plan.load(refresh: true) } }
                            .disabled(plan.busy)
                    }
                    if !plan.choices.isEmpty {
                        Menu("Account") {
                            if plan.signedIn {
                                Button("Sign In Again") { Task { await plan.connect() } }
                                Button("Sign Out") { Task { await plan.disconnect() } }
                            }
                            Button("Add Account…") { Task { await plan.connect(newAccount: true) } }
                        }
                        .fixedSize()
                        .disabled(plan.busy)
                    }
                    if plan.busy { ProgressView().controlSize(.small) }
                    Spacer()
                    Link("Manage usage", destination: ChatGPTPlan.usageURL)
                }
            }
            if let message = plan.message, !plan.usagePaused {
                Text(message).foregroundStyle(.secondary)
            }
            Text("ChatGPT receives your question and any included image. You can check your allowance in Usage.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await plan.load() }
        .onDisappear { plan.cancelSignIn() }
        .alert("Your ChatGPT plan is connected", isPresented: $plan.showWelcome) {
            Button("Continue", role: .cancel) {}
            Button("Manage Usage") { NSWorkspace.shared.open(ChatGPTPlan.usageURL) }
        } message: {
            Text("Questions use your ChatGPT plan allowance. You can review limits and credit use in ChatGPT Settings → Usage.")
        }
    }
}

@MainActor
private final class CredentialEditor: ObservableObject {
    @Published var key = ""
    @Published private(set) var status: String?
    @Published private(set) var hasKey = false

    func checkSavedKey() { hasKey = PracticeProvider.hasAPIKey }

    func save() {
        do {
            try PracticeProvider.saveAPIKey(key)
            key = ""
            hasKey = true
            status = nil
        } catch {
            status = error.localizedDescription
        }
    }

    func remove() {
        do {
            try PracticeProvider.removeAPIKey()
            key = ""
            hasKey = false
            status = nil
        } catch {
            status = error.localizedDescription
        }
    }
}

import SwiftUI

// MARK: - Settings Window

struct SettingsView: View {
    let engine: DictationEngine
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var modelManager = ModelManager.shared
    @ObservedObject private var permissions = PermissionManager.shared
    @State private var selectedSection: SettingsSection = .general
    @Environment(\.colorScheme) private var colorScheme

    enum SettingsSection: String, CaseIterable, Identifiable {
        case general = "General"
        case model = "Model"
        case vocabulary = "Vocabulary"
        case permissions = "Permissions"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .general: "gearshape.fill"
            case .model: "brain.head.profile.fill"
            case .vocabulary: "text.book.closed.fill"
            case .permissions: "lock.shield.fill"
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
        }
        .frame(minWidth: 620, idealWidth: 620, minHeight: 460, idealHeight: 460)
        .background(colorScheme == .dark ? Color(.windowBackgroundColor) : Color(.controlBackgroundColor).opacity(0.3))
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Settings")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.5)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 4)

            ForEach(SettingsSection.allCases) { section in
                SidebarRow(
                    title: section.rawValue,
                    icon: section.icon,
                    isSelected: selectedSection == section,
                    colorScheme: colorScheme
                )
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { selectedSection = section } }
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(engine.isModelLoaded ? .green : .orange)
                    .frame(width: 7, height: 7)
                Text(engine.isModelLoaded ? "Ready" : "Loading...")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("v\(Bundle.main.appVersion)")
                    .font(.system(size: 10))
                    .foregroundStyle(.quaternary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(width: 170)
        .background(
            colorScheme == .dark
                ? Color.black.opacity(0.15)
                : Color(.windowBackgroundColor)
        )
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(selectedSection.rawValue)
                    .font(.system(size: 20, weight: .bold))
                    .padding(.bottom, 16)

                switch selectedSection {
                case .general:
                    GeneralSection(settings: settings, modelManager: modelManager, engine: engine, colorScheme: colorScheme)
                case .model:
                    ModelSection(settings: settings, modelManager: modelManager, engine: engine, colorScheme: colorScheme)
                case .vocabulary:
                    VocabularySection(settings: settings, colorScheme: colorScheme)
                case .permissions:
                    PermissionsSection(permissions: permissions, colorScheme: colorScheme)
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Sidebar Row

private struct SidebarRow: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let colorScheme: ColorScheme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(isSelected ? .white : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    isSelected
                        ? AnyShapeStyle(LinearGradient(
                            colors: [.blue, .blue.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        : AnyShapeStyle(Color.clear)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))

            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected
                ? RoundedRectangle(cornerRadius: 8)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                : nil
        )
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }
}

// MARK: - Card

private struct SettingsCard<Content: View>: View {
    let colorScheme: ColorScheme
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.white)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.06), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06), lineWidth: 0.5)
        )
    }
}

private struct CardHeader: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - General Section

private struct GeneralSection: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var modelManager: ModelManager
    @ObservedObject var audioDevices: AudioDeviceManager = .shared
    let engine: DictationEngine
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 14) {
            SettingsCard(colorScheme: colorScheme) {
                CardHeader(
                    "Hotkey",
                    subtitle: settings.hotkeyMode == .pushToTalk
                        ? "Hold key to record, release to transcribe"
                        : "Press to start, press to stop — easier on the wrists"
                )
                HotkeyRecorder(hotkey: $settings.hotkey, engine: engine, colorScheme: colorScheme)

                Picker("Mode", selection: $settings.hotkeyMode) {
                    Text("Push-to-talk").tag(AppSettings.HotkeyMode.pushToTalk)
                    // Short label: segments share the widest label's width and never
                    // compress, so a long one overflows the 620pt window and clips the
                    // sidebar. The "easier on the wrists" copy lives in the subtitle.
                    Text("Toggle").tag(AppSettings.HotkeyMode.toggle)
                }
                .pickerStyle(.segmented)
                .font(.system(size: 13))
                .accessibilityLabel("Hotkey activation mode")

                if settings.hotkeyMode == .toggle {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "hand.raised.fill")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 11))
                        Text("No need to hold the key while you talk — friendlier for long dictations and anyone managing carpal tunnel or RSI.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Hold duration to activate")
                                .font(.system(size: 13))
                            Spacer()
                            Text(String(format: "%.1fs", settings.toggleHoldDuration))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.toggleHoldDuration, in: 0.5...3.0, step: 0.1)
                        Text("How long to hold the hotkey to start or stop. Longer values prevent accidental activation when the key is used in shortcuts.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
            }

            SettingsCard(colorScheme: colorScheme) {
                CardHeader("Microphone", subtitle: "Audio input device for recording")
                Picker("Input device", selection: Binding(
                    get: { settings.selectedAudioDeviceUID ?? "" },
                    set: { settings.selectedAudioDeviceUID = $0.isEmpty ? nil : $0 }
                )) {
                    Text("System Default").tag("")
                    ForEach(audioDevices.inputDevices) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                .font(.system(size: 13))
                .onAppear { audioDevices.refreshDevices() }
            }

            SettingsCard(colorScheme: colorScheme) {
                CardHeader("Preferences")
                Toggle("Auto-correct grammar & formatting", isOn: $settings.grammarCorrectionEnabled)
                    .font(.system(size: 13))
                Toggle("Convert number words to digits", isOn: $settings.numberConversionEnabled)
                    .font(.system(size: 13))
                Toggle("Sound feedback", isOn: $settings.soundFeedbackEnabled)
                    .font(.system(size: 13))

                // Live dictation (experimental): commit-on-pause phrase typing.
                // The toggle stores intent immediately; enabling without the
                // voice-activity model also kicks off its download. The engine
                // keeps the feature inert until that model is on disk.
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Live dictation", isOn: Binding(
                        get: { settings.liveDictationEnabled },
                        set: { enabled in
                            settings.liveDictationEnabled = enabled
                            if enabled
                                && modelManager.vadModelPath() == nil
                                && !modelManager.isDownloading(.vadSilero) {
                                modelManager.startDownload(.vadSilero)
                            }
                        }
                    ))
                    .font(.system(size: 13))
                    Text(liveDictationCaption)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                    .font(.system(size: 13))
                    .onChange(of: settings.launchAtLogin) { _, newValue in
                        LaunchAtLoginHelper.setEnabled(newValue)
                    }
            }
        }
    }

    /// State-aware explainer under the live dictation toggle: what the feature
    /// does when off, and — when on — whether the voice-activity model it needs
    /// is ready, downloading, failed, or missing.
    private var liveDictationCaption: String {
        guard settings.liveDictationEnabled else {
            return "Types each phrase when you pause, instead of everything at the end. Works best with small or base models."
        }
        if modelManager.vadModelPath() != nil {
            return "Types each phrase when you pause. Works best with small or base models."
        }
        if modelManager.isDownloading(.vadSilero) {
            return "Downloading the voice-activity model — live dictation starts working when it finishes."
        }
        if modelManager.downloadError != nil {
            return "A model download failed — retry from the Models section. Live dictation stays off until the voice-activity model is downloaded."
        }
        return "Requires the voice-activity model (Models section). Live dictation is off until it's downloaded."
    }
}

// MARK: - Hotkey Recorder

private struct HotkeyRecorder: View {
    @Binding var hotkey: Hotkey
    let engine: DictationEngine
    let colorScheme: ColorScheme
    @State private var isRecording = false
    @State private var eventMonitors: [Any] = []
    @State private var capture = HotkeyCapture()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Keycap display
            Button(action: { toggleRecording() }) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(
                                isRecording
                                    ? LinearGradient(colors: [.blue, .blue.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                                    : LinearGradient(
                                        colors: colorScheme == .dark
                                            ? [Color.white.opacity(0.12), Color.white.opacity(0.06)]
                                            : [Color.white, Color(.controlBackgroundColor)],
                                        startPoint: .top, endPoint: .bottom
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(
                                        isRecording ? Color.blue.opacity(0.5) : (colorScheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.12)),
                                        lineWidth: 1
                                    )
                            )
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.1), radius: 1, y: 1)
                            .frame(height: 38)

                        if isRecording {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(.white)
                                    .frame(width: 6, height: 6)
                                    .opacity(0.8)
                                Text(capture.held.map { KeyCodeNames.descriptiveLabel(for: $0) + " + ..." } ?? "Press one or two keys...")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white)
                            }
                        } else {
                            Text(KeyCodeNames.descriptiveLabel(for: hotkey))
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(.primary)
                        }
                    }

                    if !isRecording {
                        Text("Click to change")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .buttonStyle(.plain)

            // Quick pick pills
            HStack(spacing: 6) {
                ForEach(KeyCodeNames.presets, id: \.code) { preset in
                    Button {
                        // Pausing releases the old hotkey if it is held; its key-up would
                        // no longer match and dictation would stick.
                        engine.pauseHotkey()
                        hotkey = Hotkey(keyCode: preset.code)
                        stopRecording()
                        engine.resumeHotkey()
                    } label: {
                        Text(preset.pill)
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(hotkey == Hotkey(keyCode: preset.code)
                                        ? Color.blue.opacity(0.15)
                                        : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(hotkey == Hotkey(keyCode: preset.code) ? Color.blue.opacity(0.4) : Color.clear, lineWidth: 1)
                            )
                            .foregroundStyle(hotkey == Hotkey(keyCode: preset.code) ? .blue : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("For a two-key hotkey, hold ⌘, ⌥, ⌃, ⇧ or Fn, then press the second key.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .onDisappear { stopRecording() }
        // The global hotkey is off while recording, so never leave it that way when
        // the window closes or the user moves on.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
    }

    private func toggleRecording() {
        if isRecording { stopRecording() } else { startRecording() }
    }

    private func startRecording() {
        isRecording = true
        capture = HotkeyCapture()
        // The global tap swallows the current hotkey, which would hide it from the
        // recorder (and start dictation).
        engine.pauseHotkey()
        let keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            // Our own typing (a dictation that was finishing) is not a key press.
            if HotkeyMonitor.isOwnEvent(sourcePID: event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0) {
                return event
            }
            // Nor is a key that was already down when recording began.
            if !event.isARepeat { finish(capture.keyDown(Int(event.keyCode))) }
            return nil
        }
        let flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { event in
            let code = Int(event.keyCode)
            if KeyCodeNames.isModifier(code) {
                let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                finish(capture.modifierChanged(code, isDown: HotkeyMonitor.isModifierPressed(keyCode: code, flags: flags)))
            }
            return nil
        }
        if let keyMonitor { eventMonitors.append(keyMonitor) }
        if let flagsMonitor { eventMonitors.append(flagsMonitor) }
    }

    private func finish(_ captured: Hotkey?) {
        guard let captured else { return }
        hotkey = captured
        stopRecording(swallowing: captured.keyCode)
    }

    private func stopRecording(swallowing code: Int? = nil) {
        guard isRecording else { return }
        isRecording = false
        for monitor in eventMonitors { NSEvent.removeMonitor(monitor) }
        eventMonitors.removeAll()
        engine.resumeHotkey(swallowing: code)
    }
}

// MARK: - Model Section

private struct ModelSection: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var modelManager: ModelManager
    let engine: DictationEngine
    let colorScheme: ColorScheme
    @State private var pendingDeletion: ModelManager.ModelInfo?

    var body: some View {
        VStack(spacing: 14) {
            // Recommended quantized models
            CardHeader("Recommended (Quantized)", subtitle: "Smaller, faster, near-identical accuracy")

            ForEach(ModelManager.ModelInfo.recommended) { model in
                modelCard(model)
            }

            // VAD model
            CardHeader("Voice Activity Detection", subtitle: "Trims silence for faster inference (1 MB)")

            let vadDownloaded = modelManager.vadModelPath() != nil  // v6, or legacy v5 until upgraded
            SettingsCard(colorScheme: colorScheme) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: [.cyan.opacity(0.7), .cyan.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 36, height: 36)
                        Image(systemName: "waveform.path")
                            .font(.system(size: 14))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Silero VAD")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Auto-trims silence before transcription")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if vadDownloaded {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.system(size: 18))
                    } else if modelManager.isDownloading(.vadSilero) {
                        downloadingControls(for: .vadSilero)
                    } else {
                        Button("Download") {
                            modelManager.startDownload(.vadSilero)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            // Full precision models (collapsible)
            DisclosureGroup {
                VStack(spacing: 10) {
                    ForEach([ModelManager.ModelInfo.baseEn, .smallEn, .mediumEn]) { model in
                        modelCard(model)
                    }
                }
                .padding(.top, 8)
            } label: {
                Text("Full Precision Models")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if let error = modelManager.downloadError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .confirmationDialog(
            "Delete \(pendingDeletion?.name ?? "model")?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { model in
            Button("Delete", role: .destructive) {
                do {
                    try modelManager.deleteModel(model)
                    modelManager.downloadError = nil
                } catch {
                    modelManager.downloadError = "Couldn’t delete \(model.name): \(error.localizedDescription)"
                }
            }
        } message: { model in
            Text("This frees \(model.size) on disk. You can download it again later.")
        }
    }

    @ViewBuilder
    private func modelCard(_ model: ModelManager.ModelInfo) -> some View {
        let isSelected = isModelSelected(model)
        let isDownloaded = modelManager.isModelDownloaded(model)

        SettingsCard(colorScheme: colorScheme) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(tierGradient(for: model))
                        .frame(width: 36, height: 36)
                    Text(tierEmoji(for: model))
                        .font(.system(size: 16))
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(model.name)
                            .font(.system(size: 13, weight: .semibold))
                        if model.isQuantized {
                            Text("Q5")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.3)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(.orange.opacity(0.15)))
                                .foregroundStyle(.orange)
                        }
                        if isSelected {
                            Text("ACTIVE")
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.5)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(.green.opacity(0.15)))
                                .foregroundStyle(.green)
                        }
                    }
                    HStack(spacing: 12) {
                        Label(model.size, systemImage: "internaldrive")
                        Label(model.speed, systemImage: "bolt.fill")
                        Label(model.accuracy, systemImage: "target")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if isDownloaded {
                    if !isSelected {
                        Button("Activate") {
                            settings.selectedModel = model.settingsId
                            engine.reloadModel()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(.blue)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.system(size: 18))
                    }
                    Button {
                        pendingDeletion = model
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.borderless)
                    .disabled(isSelected)
                    .help(isSelected ? "Activate another model to delete this one" : "Delete from disk")
                    .accessibilityLabel("Delete \(model.name)")
                } else if modelManager.isDownloading(model) {
                    downloadingControls(for: model)
                } else {
                    Button("Download") {
                        modelManager.startDownload(model)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    /// Progress bar + cancel affordance for a model that is actively downloading.
    @ViewBuilder
    private func downloadingControls(for model: ModelManager.ModelInfo) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: modelManager.downloadProgress(for: model) ?? 0)
                .frame(width: 60)
            Button {
                modelManager.cancelDownload(name: model.fileName)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Cancel download")
        }
    }

    private func isModelSelected(_ model: ModelManager.ModelInfo) -> Bool {
        settings.selectedModel == model.settingsId
    }

    private func tierGradient(for model: ModelManager.ModelInfo) -> LinearGradient {
        switch model.fileName {
        case let f where f.contains("base"): return LinearGradient(colors: [.green.opacity(0.7), .green.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case let f where f.contains("small"): return LinearGradient(colors: [.blue.opacity(0.7), .blue.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
        default: return LinearGradient(colors: [.purple.opacity(0.7), .purple.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func tierEmoji(for model: ModelManager.ModelInfo) -> String {
        switch model.fileName {
        case let f where f.contains("base"): return "⚡"
        case let f where f.contains("small"): return "🎯"
        default: return "🧠"
        }
    }
}

// MARK: - Vocabulary Section

private struct VocabularySection: View {
    @ObservedObject var settings: AppSettings
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 14) {
            // Names & Terms
            SettingsCard(colorScheme: colorScheme) {
                CardHeader("Names & Terms", subtitle: "Add names of people, places, and terms you use often")
                CustomTermsEditor(settings: settings, colorScheme: colorScheme)
            }

            // Developer Vocabulary
            SettingsCard(colorScheme: colorScheme) {
                CardHeader("Developer Vocabulary", subtitle: "Bias Whisper toward recognizing these terms")
                TextEditor(text: $settings.vocabularyPrompt)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 180)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(colorScheme == .dark ? Color.black.opacity(0.3) : Color(.textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08), lineWidth: 0.5)
                    )

                HStack {
                    Text("Add project-specific terms for better recognition")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("Reset") {
                        settings.vocabularyPrompt = AppSettings.defaultVocabularyPrompt
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Custom Terms Editor

private struct CustomTermsEditor: View {
    @ObservedObject var settings: AppSettings
    let colorScheme: ColorScheme
    @State private var newTerm = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Input row
            HStack(spacing: 8) {
                TextField("Type a name or term...", text: $newTerm)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit { addTerm() }

                Button("Add") { addTerm() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(.blue)
                    .disabled(newTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || settings.customTerms.count >= DictationEngine.promptTermLimit)
            }

            // Pills
            if !settings.customTerms.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(settings.customTerms, id: \.self) { term in
                        TermPill(term: term, colorScheme: colorScheme) {
                            settings.removeCustomTerm(term)
                        }
                    }
                }

                HStack {
                    let count = settings.customTerms.count
                    let limit = DictationEngine.promptTermLimit
                    // Lists saved under the old 100 cap are kept; only the first `limit` are used.
                    Text(count > limit ? "\(count) terms — only the first \(limit) are used" : "\(count) / \(limit) terms")
                        .font(.system(size: 11))
                        .foregroundColor(count >= limit ? .orange : .secondary.opacity(0.5))
                    Spacer()
                    Button("Clear All") {
                        settings.customTerms = []
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func addTerm() {
        // Return-key submit bypasses the disabled Add button.
        guard settings.customTerms.count < DictationEngine.promptTermLimit else { return }
        settings.addCustomTerm(newTerm)
        newTerm = ""
    }
}

// MARK: - Term Pill

private struct TermPill: View {
    let term: String
    let colorScheme: ColorScheme
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(term)
                .font(.system(size: 11, weight: .medium))
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
        )
        .overlay(
            Capsule()
                .stroke(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08), lineWidth: 0.5)
        )
    }
}

// MARK: - Flow Layout

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = computeRows(proposal: proposal, subviews: subviews)
        var height: CGFloat = 0
        for (i, row) in rows.enumerated() {
            let rowHeight = row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
            height += rowHeight + (i > 0 ? spacing : 0)
        }
        return CGSize(width: proposal.width ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(proposal: proposal, subviews: subviews)
        var y = bounds.minY
        for (i, row) in rows.enumerated() {
            let rowHeight = row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
            if i > 0 { y += spacing }
            var x = bounds.minX
            for subview in row {
                let size = subview.sizeThatFits(.unspecified)
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowHeight
        }
    }

    private func computeRows(proposal: ProposedViewSize, subviews: Subviews) -> [[LayoutSubviews.Element]] {
        let maxWidth = proposal.width ?? .infinity
        var rows: [[LayoutSubviews.Element]] = [[]]
        var currentWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentWidth + size.width > maxWidth && !rows[rows.count - 1].isEmpty {
                rows.append([])
                currentWidth = 0
            }
            rows[rows.count - 1].append(subview)
            currentWidth += size.width + spacing
        }
        return rows
    }
}

// MARK: - Permissions Section

private struct PermissionsSection: View {
    @ObservedObject var permissions: PermissionManager
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 14) {
            PermissionCard(
                icon: "mic.fill",
                title: "Microphone",
                description: "Capture your voice for transcription",
                isGranted: permissions.microphoneGranted,
                colorScheme: colorScheme,
                action: { permissions.requestMicrophone() },
                actionLabel: "Grant Access"
            )

            PermissionCard(
                icon: "hand.raised.fill",
                title: "Accessibility",
                description: "Global hotkey and text injection at cursor",
                isGranted: permissions.accessibilityGranted,
                colorScheme: colorScheme,
                action: { permissions.openAccessibilitySettings() },
                actionLabel: "Open Settings"
            )

            Button {
                permissions.checkPermissions()
            } label: {
                Label("Refresh Permissions", systemImage: "arrow.clockwise")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

private struct PermissionCard: View {
    let icon: String
    let title: String
    let description: String
    let isGranted: Bool
    let colorScheme: ColorScheme
    let action: () -> Void
    let actionLabel: String

    var body: some View {
        SettingsCard(colorScheme: colorScheme) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(isGranted
                            ? LinearGradient(colors: [.green.opacity(0.7), .green.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            : LinearGradient(colors: [.red.opacity(0.7), .red.opacity(0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 36, height: 36)
                    Image(systemName: isGranted ? "checkmark" : icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(description)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !isGranted {
                    Button(actionLabel, action: action)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(.blue)
                }
            }
        }
    }
}

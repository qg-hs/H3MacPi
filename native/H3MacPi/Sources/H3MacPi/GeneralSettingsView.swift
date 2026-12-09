import AppKit
import SwiftUI

let generalSettingsWindowID = "general-settings"

/// General Settings: settings for the whole app rather than one window (Advanced Settings is
/// per window), one tab each - Generation for what every generation does, Saved Quality
/// for how videos are saved, API for its addresses and token and whether
/// other devices may use it, Tutorials for whether tours of new
/// features start by themselves.
struct GeneralSettingsView: View {
    @AppStorage("H3MacPi.generalSettingsTab") private var tab = Tab.generation

    enum Tab: String {
        case generation, video, api, tutorials
    }

    var body: some View {
        TabView(selection: $tab) {
            GenerationSettingsTab()
                .tabItem { Label("Generation", systemImage: "wand.and.stars") }
                .tag(Tab.generation)
            VideoSettingsTab()
                .tabItem { Label("Saved Quality", systemImage: "film") }
                .tag(Tab.video)
            APISettingsTab()
                .tabItem { Label("API", systemImage: "network") }
                .tag(Tab.api)
            TutorialSettingsTab()
                .tabItem { Label("Tutorials", systemImage: "lightbulb") }
                .tag(Tab.tutorials)
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Generation: what every window's generations do, whatever its own Advanced Settings.
private struct GenerationSettingsTab: View {
    @ObservedObject private var preferences = AppPreferences.shared
    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.simplifiedChinese.rawValue
    @State private var showsRestartNotice = false

    var body: some View {
        Form {
            Section("Language") {
                Picker("Language", selection: $language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.label).tag(language.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("The interface defaults to Simplified Chinese, whatever the system language is. A different language takes effect after H3MacPi is restarted.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Speed") {
                Toggle("Speed up the condition computation with an approximation", isOn: $preferences.useAdaLNCurve)
                Text("Computes the per-timestep conditions (AdaLN) from a small approximation file, about 10 seconds faster per video. Works with every compute mode. The first time, it takes about 7 seconds per model to create a file of about 0.6 GB. The approximation error is about the size of the original computation's rounding error, but the same seed gives a slightly different video than earlier versions.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                DenoisePreviewSettingRow(preferences: preferences, downloader: preferences.denoisePreviewDownloader)
            } header: {
                Text("Progress Previews")
            } footer: {
                Text("Both apply to every window. During a generation, they take effect from the next video.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onChange(of: language) { _, newValue in
            AppLanguage.set(AppLanguage(rawValue: newValue) ?? .simplifiedChinese)
            showsRestartNotice = true
        }
        .alert("Restart to Apply the Language", isPresented: $showsRestartNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Quit and reopen H3MacPi to see the interface in the selected language.")
        }
    }
}

/// Saved Quality: the quality every video the app makes is saved at (HEVC).
private struct VideoSettingsTab: View {
    @AppStorage("H3MacPi.videoQuality") private var savedQuality = VideoQuality.high

    var body: some View {
        Form {
            Section("Quality of Saved Videos") {
                Picker("Quality of Saved Videos", selection: $savedQuality) {
                    ForEach(VideoQuality.allCases) { quality in
                        Text(quality == .high ? String(localized: "\(quality.label) (standard)") : quality.label).tag(quality)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("Generated, joined, enlarged and imported videos are saved in HEVC at this quality; it can't be raised later. Standard makes smaller files (about a third of High) but can show fine blocks on bright, smooth skin. Highest nearly removes them, at about three times High's size.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The codec for exports (Export as H.264) and the export quality are chosen when exporting.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

/// Tutorials: whether the tours for features used for the first time
/// and the tours of new features start by themselves (TutorialController).
private struct TutorialSettingsTab: View {
    @AppStorage(TutorialController.showsFirstUseToursKey) private var showsFirstUseTours = true
    @AppStorage(TutorialController.showsNewFeatureToursKey) private var showsNewFeatureTours = true

    var body: some View {
        Form {
            Section {
                Toggle("Show tutorials for features you use for the first time", isOn: $showsFirstUseTours)
                    .toggleStyle(.switch)
                Text("When on, the first time you use a feature such as making a video from an image, continuing a video, the project list, Advanced Settings or the Model Manager, speech bubbles show how to use it.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Toggle("Show tutorials of new features", isOn: $showsNewFeatureTours)
                    .toggleStyle(.switch)
                Text("When on, the first launch of a version with new features shows how to use them in speech bubbles.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } footer: {
                Text("Either way, you can see them any time from Tutorials in the Help menu.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

/// API: addresses and token to copy into scripts, and whether other
/// devices on the network may use it.
private struct APISettingsTab: View {
    @ObservedObject private var api = APIHost.shared
    @State private var showsToken = false
    @State private var confirmingNewToken = false
    /// What was copied last, to say so beside its button for a moment.
    @State private var copied: String?

    var body: some View {
        Form {
            Section {
                Toggle("Use the API", isOn: Binding(get: { api.isEnabled }, set: { api.setEnabled($0) }))
                    .toggleStyle(.switch)
                Text("When on, scripts and other programs on this Mac can control H3MacPi over HTTP (generating, projects, managing models and more). Leave it off when you don't use it. The setting is kept for the next launch.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if api.isEnabled {
                apiSections
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Regenerate the token?", isPresented: $confirmingNewToken) {
            Button("Regenerate", role: .destructive) { api.regenerateToken() }
        } message: {
            Text("The current token stops working at once. Give scripts and other devices the new token.")
        }
    }

    @ViewBuilder
    private var apiSections: some View {
            Section("API") {
                LabeledContent("Status") {
                    if let error = api.startError {
                        Text("Couldn't start (\(error))").foregroundStyle(.red).textSelection(.enabled)
                    } else if api.isListening {
                        Text("Accepting requests")
                    } else {
                        Text("Starting…")
                    }
                }
                LabeledContent("Addresses") {
                    VStack(alignment: .trailing, spacing: 4) {
                        ForEach(api.addresses, id: \.self) { address in
                            HStack {
                                Text(address).monospaced().textSelection(.enabled)
                                copyButton(address, key: address)
                            }
                        }
                    }
                }
                LabeledContent("Access token") {
                    VStack(alignment: .trailing, spacing: 6) {
                        if let value = api.token?.value {
                            if showsToken {
                                Text(value).monospaced().textSelection(.enabled)
                                    .lineLimit(2).frame(maxWidth: 300, alignment: .trailing)
                            } else {
                                Text(String(repeating: "•", count: 12) + value.suffix(4)).monospaced()
                            }
                        } else {
                            Text("None").foregroundStyle(.secondary)
                        }
                        HStack {
                            Button { showsToken.toggle() } label: {
                                if showsToken { Text("Hide") } else { Text("Show") }
                            }
                            if let value = api.token?.value { copyButton(value, key: "token") }
                            Button("Regenerate…") { confirmingNewToken = true }
                                .disabled(api.token == nil)
                        }
                    }
                }
                LabeledContent("Token file") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(h3APITokenPath).font(.caption).textSelection(.enabled)
                        HStack {
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: h3APITokenPath)])
                            }
                            .disabled(api.token == nil)
                            copyButton(curlExample, key: "curl", title: "Copy curl Example")
                        }
                    }
                }
                Group {
                    if api.allowsExternalAccess {
                        Text("Requests need an “Authorization: Bearer <token>” header. While other devices are allowed, the token stays the same when the app quits.")
                    } else {
                        Text("Requests need an “Authorization: Bearer <token>” header. The token changes each time the app starts, so have scripts read it from the file every time.")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Button("API Reference") { NSWorkspace.shared.open(AppLinks.apiGuide) }
                    .buttonStyle(.link)
            }

            Section("Access from Other Devices") {
                Toggle("Let other devices on the same network use the API", isOn: Binding(
                    get: { api.allowsExternalAccess },
                    set: { api.setAllowsExternalAccess($0) }
))
                Text("Other Macs and phones can use the API with the addresses and token above. Turning this off regenerates the token.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if api.allowsExternalAccess {
                    Label("Traffic is not encrypted: devices on the same network could read the token, prompts and videos. Use this only on a network you trust, such as your home’s.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
    }

    /// A curl command for this Mac that reads the token from its file and
    /// passes it on standard input - never on the command line, where other
    /// accounts could see it with ps.
    private var curlExample: String {
        let home = NSHomeDirectory()
        let path = h3APITokenPath.hasPrefix(home + "/")
            ? "$HOME" + h3APITokenPath.dropFirst(home.count) : h3APITokenPath
        return "printf 'Authorization: Bearer %s\\n' \"$(cat \"\(path)\")\" | curl -H @- http://127.0.0.1:\(h3APIPort)/api/status"
    }

    private func copyButton(_ text: String, key: String, title: LocalizedStringKey = "Copy") -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = key
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if copied == key { copied = nil }
            }
        } label: {
            if copied == key { Text("Copied") } else { Text(title) }
        }
    }
}

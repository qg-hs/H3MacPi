import AppKit
import SwiftUI

// About H3MacPi and the Help menu: what the app is built on and under
// which licenses (the model's notice "Powered by MiniMax H3" is the one its
// license encourages, §III.3(a)), and the way to the guides on the project
// site, in the app's language.

enum AppLinks {
    static let model = URL(string: "https://huggingface.co/MiniMaxAI/MiniMax-H3")!
    static let modelLicense = URL(string: "https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE")!
    static let h3c = URL(string: "https://github.com/antirez/h3.c")!
    static let repository = URL(string: "https://github.com/qg-hs/H3MacPi")!
    static let releases = URL(string: "https://github.com/qg-hs/H3MacPi/releases")!
    static let issues = URL(string: "https://github.com/qg-hs/H3MacPi/issues")!
    static let taehv = URL(string: "https://github.com/madebyollin/taehv")!
    static let realESRGAN = URL(string: "https://github.com/xinntao/Real-ESRGAN")!

    /// The site directory and API guide for the app's language.
    static var language: AppLanguage {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        if code.hasPrefix("zh-HK") || code.hasPrefix("zh-Hant") { return .traditionalChinese }
        if code.hasPrefix("zh") { return .simplifiedChinese }
        return .english
    }

    /// A page of the project site in the app's language.
    static func site(_ page: String) -> URL {
        URL(string: "https://qg-hs.github.io/H3MacPi/" + language.sitePrefix + page)!
    }

    static var apiGuide: URL {
        let file = language == .english ? "API.md" : "API.\(language.documentSuffix).md"
        return URL(string: "https://github.com/qg-hs/H3MacPi/blob/main/docs/" + file + "#api")!
    }

    enum AppLanguage {
        case english, simplifiedChinese, traditionalChinese

        var sitePrefix: String {
            switch self {
            case .english: return "en/"
            case .simplifiedChinese: return "zh-Hans/"
            case .traditionalChinese: return "zh-HK/"
            }
        }

        var documentSuffix: String {
            switch self {
            case .english: return "en"
            case .simplifiedChinese: return "zh-Hans"
            case .traditionalChinese: return "zh-HK"
            }
        }
    }

    /// A text file in the app's Resources (the licenses), in TextEdit;
    /// the repository's copy if it isn't there.
    static func openResource(_ name: String, fallback: URL) {
        guard let path = Bundle.main.path(forResource: name, ofType: nil) else {
            NSWorkspace.shared.open(fallback)
            return
        }
        let file = URL(fileURLWithPath: path)
        if let textEdit = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open([file], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(file)
        }
    }
}

/// About H3MacPi: the standard panel with the model's notice and the
/// licenses as its credits.
struct AboutCommand: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About H3MacPi") {
                NSApp.orderFrontStandardAboutPanel(options: [.credits: Self.credits()])
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    static func credits() -> NSAttributedString {
        let text = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacing = 6
        let body: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        func add(_ string: String, bold: Bool = false, link: URL? = nil) {
            var attributes = body
            if bold { attributes[.font] = NSFont.boldSystemFont(ofSize: 12) }
            if let link { attributes[.link] = link }
            text.append(NSAttributedString(string: string, attributes: attributes))
        }
        add("Powered by ", bold: true)
        add("MiniMax H3", bold: true, link: AppLinks.model)
        add("\n" + String(localized: "An independent app, not an official MiniMax product.") + "\n")
        add("H3MacPi by qg-hs\n\n")

        add(String(localized: "Licenses") + "\n", bold: true)
        add(String(localized: "H3MacPi: MIT License. The inference engine is based on Salvatore Sanfilippo's (antirez) "))
        add("h3.c", link: AppLinks.h3c)
        add(String(localized: ".") + "\n")
        add(String(localized: "Video model MiniMax H3: "))
        add("MiniMax H3 Community License", link: AppLinks.modelLicense)
        add(String(localized: ". The model isn't part of the app; it is downloaded separately. It may be used only in some regions (not the EU, the UK, the Republic of Korea or the US) and comes with an acceptable use policy. When you publish videos you made, say clearly that they were generated by AI.") + "\n")
        add(String(localized: "Image generation model MiniMax H3 Image: "))
        add("MiniMax-H3-Image Community License", link: H3ImageModel.h3.licenseURL)
        add(String(localized: ". A different agreement from the video model's. The model is not included in the app and is downloaded separately. It may be used only in certain territories (the EU, the UK, the Republic of Korea and the USA are excluded) and has usage rules. Display \"MiniMax-H3-Image\" when using it in a commercial product or service, and state clearly that an image is AI-generated when you publish it.") + "\n")
        add(String(localized: "Image model P-H3-Image (Pruna AI): "))
        add("MiniMax H3 Community License", link: H3ImageModel.ph3.licenseURL)
        add(String(localized: " (the same agreement as the video model). The model is not included in the app and is downloaded separately. Products and services built with it show \"Powered by MiniMax H3\".") + "\n")
        add(String(localized: "Text and image parts (Qwen3-VL): Apache License 2.0.") + "\n")
        add(String(localized: "Progress preview decoder ("))
        add("taeh3", link: AppLinks.taehv)
        add(String(localized: "): MIT License.") + "\n")
        add(String(localized: "Part of the shader design (ccv): BSD-3-Clause.") + "\n")
        add(String(localized: "AI upscaling for Enlarge 2x ("))
        add("Real-ESRGAN", link: AppLinks.realESRGAN)
        add(String(localized: "): BSD-3-Clause. The app includes its pretrained weights.") + "\n\n")
        add(String(localized: "The license texts and third-party notices are in the Help menu."))
        return text
    }
}

/// The Help menu: the project site's guides, the API, releases and
/// reports, and the licenses.
struct HelpCommands: Commands {
    @FocusedObject private var viewModel: GenerationViewModel?

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Menu("Tutorials") {
                ForEach(Array(Tutorials.menuGroups.enumerated()), id: \.offset) { number, group in
                    if number > 0 { Divider() }
                    ForEach(group) { tutorial in
                        Button(tutorial.title) { viewModel?.tutorial.show(tutorial) }
                    }
                }
            }
            .disabled(viewModel == nil)
            Divider()
            Button("H3MacPi Guide") { NSWorkspace.shared.open(AppLinks.site("guide.html")) }
                .keyboardShortcut("?", modifiers: .command)
            Button("Getting Started") { NSWorkspace.shared.open(AppLinks.site("getting-started.html")) }
            Button("Choosing a Model") { NSWorkspace.shared.open(AppLinks.site("choose-model.html")) }
            Button("Making Still Images") { NSWorkspace.shared.open(AppLinks.site("image.html")) }
            Button("Advanced Settings Guide") { NSWorkspace.shared.open(AppLinks.site("settings.html")) }
            Button("Quantized Models (GGUF) Guide") { NSWorkspace.shared.open(AppLinks.site("gguf.html")) }
            Button("FAQ") { NSWorkspace.shared.open(AppLinks.site("faq.html")) }
            Button("API Reference") { NSWorkspace.shared.open(AppLinks.apiGuide) }
            Divider()
            Button("Release Notes") { NSWorkspace.shared.open(AppLinks.releases) }
            Button("Report a Problem or Ask a Question…") { NSWorkspace.shared.open(AppLinks.issues) }
            Divider()
            Button("Licenses and Terms in Brief") { NSWorkspace.shared.open(AppLinks.site("faq.html#license")) }
            Button("MiniMax H3 license") { NSWorkspace.shared.open(AppLinks.modelLicense) }
            Button("MiniMax H3 Image (Image Model) License") { NSWorkspace.shared.open(H3ImageModel.h3.licenseURL) }
            Button("H3MacPi License") {
                AppLinks.openResource("LICENSE", fallback: AppLinks.repository.appendingPathComponent("blob/main/LICENSE"))
            }
            Button("Third-Party Notices") {
                AppLinks.openResource("THIRD_PARTY_NOTICES.md",
                                      fallback: AppLinks.repository.appendingPathComponent("blob/main/THIRD_PARTY_NOTICES.md"))
            }
        }
    }
}

import AppKit
import CoreText
import Foundation
import LumiKit
import SwiftUI

/// JetBrains Mono kaydı (karar 13; OFL lisansı bundle'da).
/// Kayıt başarısızsa sistem monospace'ine sessizce düşülür.
public enum LumiFonts {
    public static let regularName = "JetBrainsMono-Regular"
    public static let boldName = "JetBrainsMono-Bold"

    public static func registerBundledFonts() {
        guard let fontsDirectory = Bundle.module.url(forResource: "Fonts", withExtension: nil) else {
            return
        }
        let fonts = (try? FileManager.default.contentsOfDirectory(
            at: fontsDirectory, includingPropertiesForKeys: nil
        )) ?? []
        for font in fonts where font.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        }
    }

    public static func mono(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let name = weight == .bold ? boldName : regularName
        return NSFont(name: name, size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// Aileye göre terminal fontu çözer. Boş aile → bundle'daki JetBrains Mono
    /// (`mono(size:weight:)`). Dolu aile NSFontManager üzerinden çözülmeye çalışılır;
    /// çözülemezse JetBrains Mono fallback'ine düşer (asla sistem default'una değil —
    /// monospace garantisi için).
    public static func mono(
        family: String,
        size: CGFloat,
        weight: NSFont.Weight = .regular
    ) -> NSFont {
        let trimmed = family.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return mono(size: size, weight: weight)
        }
        let traits: NSFontTraitMask = weight == .bold ? .boldFontMask : []
        if let resolved = NSFontManager.shared.font(
            withFamily: trimmed,
            traits: traits,
            weight: Self.fontManagerNormalWeight,
            size: size
        ) {
            return resolved
        }
        // Bilinmeyen aile → JetBrains Mono (monospace garantisini korur)
        return mono(size: size, weight: weight)
    }

    /// Terminalin fontu (karar 206): `mono(family:size:)` + ligatür tercihi.
    public static func terminal(family: String, size: CGFloat, ligatures: Bool) -> NSFont {
        let font = mono(family: family, size: size)
        return ligatures ? font : withoutLigatures(font)
    }

    /// Kapatılan OpenType özellikleri: bağlamsal alternatifler (`calt` — kod
    /// ligatürleri bununla gelir) ve ligatür aileleri.
    static let ligatureFeatureTags = ["calt", "liga", "clig", "dlig"]

    /// Fontun ligatürleri kapalı kopyası (karar 206). Ölçüler değişmez
    /// (monospace); yalnız `->`, `!=`, `=>` gibi diziler ayrı gliflerle çizilir.
    /// Kazanç: CoreText her satırda bağlamsal ikame tablolarını (JetBrains
    /// Mono'da yüzün üstünde kural) gezmez — tam ekran çizim 19,6 → 10,5 ms.
    /// SwiftTerm'in bu fonttan türettiği kalın / italik yüzler ayarı korur.
    public static func withoutLigatures(_ font: NSFont) -> NSFont {
        let settings = ligatureFeatureTags.map { tag -> [String: Any] in
            [kCTFontOpenTypeFeatureTag as String: tag, kCTFontOpenTypeFeatureValue as String: 0]
        }
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            font.fontDescriptor as CTFontDescriptor,
            [kCTFontFeatureSettingsAttribute as String: settings] as CFDictionary
        )
        return CTFontCreateWithFontDescriptor(descriptor, font.pointSize, nil) as NSFont
    }

    /// NSFontManager'ın 0–15 ağırlık ölçeğinde "normal" (regular) değeri.
    private static let fontManagerNormalWeight = 5

    // MARK: - Arayüz yüzü (karar 63)

    /// Bundle'daki dört UI ağırlığının PostScript adları. Ağırlık AİLE ADIYLA
    /// değil, doğrudan yüzle çözülür: statik JetBrains Mono dosyalarında Medium
    /// ve SemiBold'un `name` ID 1'i ayrı aile adıdır ("JetBrains Mono Medium");
    /// CoreText'in aile içi ağırlık eşlemesine güvenmek yüzü sessizce Regular'a
    /// ya da Bold'a düşürebilirdi.
    public static func uiPostScriptName(for weight: Font.Weight) -> String {
        switch weight {
        case .bold, .heavy, .black: return boldName
        case .semibold: return semiBoldName
        case .medium: return mediumName
        default: return regularName
        }
    }

    public static let mediumName = "JetBrainsMono-Medium"
    public static let semiBoldName = "JetBrainsMono-SemiBold"

    /// Dört yüzün DE kayıtlı olup olmadığı (`registerBundledFonts` sonrası).
    /// Yanlışsa `Theme` sistem monospace'ine düşer — `Font.custom` kayıtsız bir
    /// adda sessizce ORANTILI sistem fontuna düşerdi, bu da arayüzü bozardı.
    ///
    /// `lazy` değil `static let`: ilk erişim view çizimindedir, kayıt ise
    /// `AppDelegate` açılışında yapılır — sıra garantilidir.
    public static let isBundledUIFontAvailable: Bool = {
        [regularName, mediumName, semiBoldName, boldName]
            .allSatisfy { NSFont(name: $0, size: 12) != nil }
    }()

    /// Settings font ailesi picker'ı için sistemdeki sabit-genişlikli (monospace)
    /// aileler. Bir kere hesaplanır (availableFontFamilies + fixed-pitch süzgeci).
    public static let availableMonospaceFamilies: [String] = {
        NSFontManager.shared.availableFontFamilies.filter { family in
            guard let descriptors = NSFontManager.shared
                .availableMembers(ofFontFamily: family), !descriptors.isEmpty else {
                return false
            }
            guard let font = NSFont(name: family, size: 12)
                ?? (descriptors.first?.first as? String).flatMap({ NSFont(name: $0, size: 12) })
            else {
                return false
            }
            return font.isFixedPitch
        }.sorted()
    }()
}

/// Bundle'lı görseller (header logosu vb.). UI'dan (MainActor) erişilir.
@MainActor
public enum LumiAssets {
    /// Header app logosu (v1 mascot app-icon paritesi). Kayıt başarısızsa nil.
    public static let logo: NSImage? = {
        guard let url = Bundle.module.url(forResource: "logo", withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()

    /// Sağlayıcı marka ikonu (Orca'nın status-bar ikonlarıyla aynı glyph'ler).
    /// SVG — macOS 14 `NSImage`'ı yerel olarak açar, vektör kaldığı için her
    /// boyutta net çizilir. Kayıt başarısızsa nil (çağıran SF Symbol'e düşer).
    public static func providerIcon(_ provider: AgentProvider) -> NSImage? {
        providerIcons[provider] ?? nil
    }

    /// Unity asset ikonu (Explorer dosya türü ikonları). Unity'nin kendi
    /// glyph'leri SF Symbol'de yok; dört tür (Prefab / ScriptableObject /
    /// SceneAsset / Material) bundle PNG'siyle çizilir. Yüklenemezse nil —
    /// çağıran SF Symbol'e düşer, satır ikonsuz kalmaz.
    public static func unityIcon(_ name: UnityIconName) -> NSImage? {
        unityIcons[name] ?? nil
    }

    /// Bundle'daki Unity ikon dosyalarının adları (Resources/Icons/unity-*.png).
    public enum UnityIconName: String, CaseIterable, Sendable {
        case prefab = "Prefab"
        case scriptableObject = "ScriptableObject"
        case sceneAsset = "SceneAsset"
        case material = "Material"
    }

    private static let unityIcons: [UnityIconName: NSImage?] = {
        var icons: [UnityIconName: NSImage?] = [:]
        for name in UnityIconName.allCases {
            let url = Bundle.module.url(
                forResource: "unity-\(name.rawValue)",
                withExtension: "png",
                subdirectory: "Icons"
            )
            icons[name] = url.flatMap(NSImage.init(contentsOf:))
        }
        return icons
    }()

    /// DeepSeek marka ikonu (karar 128 eki) — DeepSeek bir `AgentProvider`
    /// değildir (Claude'un env'li hâli, karar 54), o yüzden ayrı tutulur.
    /// PNG (48 px); yüklenemezse nil, çağıran SF Symbol'e düşer.
    public static let deepSeekIcon: NSImage? = {
        Bundle.module.url(forResource: "provider-deepseek", withExtension: "png", subdirectory: "Icons")
            .flatMap(NSImage.init(contentsOf:))
    }()

    private static let providerIcons: [AgentProvider: NSImage?] = {
        var icons: [AgentProvider: NSImage?] = [:]
        for provider in AgentProvider.allCases {
            let url = Bundle.module.url(
                forResource: "provider-\(provider.rawValue)",
                withExtension: "svg",
                subdirectory: "Icons"
            )
            icons[provider] = url.flatMap(NSImage.init(contentsOf:))
        }
        return icons
    }()
}

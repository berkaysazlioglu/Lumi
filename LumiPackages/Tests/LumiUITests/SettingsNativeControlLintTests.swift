import Foundation
import XCTest
@testable import LumiUI

/// Settings (bütün sekmeler + gösterdiği Accounts / Remote bölmeleri),
/// onboarding ve Remote route'u native sistem kontrolü taşımaz: `Stepper`,
/// `DatePicker`, `Picker`, `Toggle`, `.bordered` / `.borderedProminent`
/// butonlar sistem mavisi vurgusu ve sistem kabuğuyla Lumi'nin koyu mono
/// formunda yabancı duruyordu. Yerlerine `LumiStepper`, `LumiTimePicker`,
/// `LumiDropdown`, `LumiSegmented`, `SettingsToggleField` ve
/// `LumiActionButton` kullanılır.
///
/// Remote'un kuralı daha geniştir (bütün `LumiUI/Remote/**` ve Projects ▸ `Remote`
/// bölümü, `LumiUI/Sidebar/Remote/**`): native
/// `Menu` / `contextMenu` yerine `PopoverMenu` (+ `onRightClick`),
/// `ProgressView` yerine `LumiSpinner`, çıplak `TextField` yerine
/// `LumiTextInput`, `.borderless` buton yerine `IconButton` /
/// `RemoteTextButton`, `Divider` yerine hairline.
final class SettingsNativeControlLintTests: XCTestCase {
    private static let nativeControl = try! NSRegularExpression(
        pattern: [
            #"\b(?:Stepper|DatePicker|Picker|Toggle|Slider|Menu)\s*\("#,
            #"\.buttonStyle\(\s*\.bordered"#,
            #"\.pickerStyle\("#,
            #"\.toggleStyle\("#,
        ].joined(separator: "|")
    )

    /// Remote route'unun kuralı: Settings'inkinin üst kümesi.
    private static let remoteNativeControl = try! NSRegularExpression(
        pattern: [
            #"\b(?:Stepper|DatePicker|Picker|Toggle|Slider|Menu|ProgressView|TextField|SecureField|TextEditor|ColorPicker|Link|Divider)\s*[({]"#,
            #"\.buttonStyle\(\s*\.(?:bordered|borderless|link)"#,
            #"\.(?:pickerStyle|toggleStyle|menuStyle|textFieldStyle|progressViewStyle|controlSize)\("#,
            #"\.(?:contextMenu|alert|confirmationDialog)\b"#,
            #"\bNS(?:Alert|Menu|PopUpButton|ProgressIndicator|Button)\b"#,
        ].joined(separator: "|")
    )

    /// Settings'in çizdiği her yüzey (dizinler özyinelemeli taranır).
    private static let scannedPaths = [
        "Settings",
        "Accounts",
        "Update/AboutUpdateStatus.swift",
        "Remote/RemoteMobilePane.swift",
        "Remote/RemoteServerSection.swift",
        "Remote/RegenerateMobileTokenDialog.swift",
        "Shell/OnboardingView.swift",
    ]

    /// Remote route'u (sayfalar, ayna başlığı, chat) ve Projects panelindeki hub ağacı.
    private static let remotePaths = ["Remote", "Sidebar/Remote"]

    func testSettingsSurfacesUseLumiControlsOnly() throws {
        XCTAssertEqual(try Self.offenders(in: Self.scannedPaths, rule: Self.nativeControl), [],
                       "Native kontrol — LumiUI/Form karşılığını kullan")
    }

    func testRemoteRouteUsesLumiControlsOnly() throws {
        XCTAssertEqual(try Self.offenders(in: Self.remotePaths, rule: Self.remoteNativeControl), [],
                       "Native kontrol — PopoverMenu / LumiSpinner / LumiTextInput / IconButton kullan")
    }

    /// Kuralın kendisi: geri gelmesi istenmeyen native kalıpları yakalar, Lumi
    /// karşılıklarını (adları native olanı içerse de) yakalamaz.
    func testRemoteRuleCatchesNativeControlsButNotLumiOnes() {
        let native = [
            #"Menu {"#,
            #"Toggle("Remember password", isOn: $remember)"#,
            #"ProgressView().controlSize(.mini)"#,
            #"TextField("Or type an answer…", text: $text, axis: .vertical)"#,
            #".buttonStyle(.borderless)"#,
            #".menuStyle(.borderlessButton)"#,
            #".contextMenu {"#,
            #"Divider()"#,
        ]
        let lumi = [
            #"PopoverMenu(items: menuItems, dismiss: { showsMenu = false })"#,
            #"LumiToggleSwitch(isOn: $remember, label: Self.rememberTitle)"#,
            #"LumiSpinner(size: .caption, label: "Syncing")"#,
            #"LumiTextInput(text: $text, placeholder: "Password", isSecure: true)"#,
            #"RemoteTextButton(title: "Stop", kind: .destructive) { interrupt() }"#,
            #"IconButton(systemName: "plus", label: "Open a terminal on the hub") { open() }"#,
            #".onRightClick { showsMenu = true }"#,
            #".buttonStyle(.plain)"#,
        ]
        for line in native {
            XCTAssertTrue(Self.matches(Self.remoteNativeControl, line), "yakalanmalı: \(line)")
        }
        for line in lumi {
            XCTAssertFalse(Self.matches(Self.remoteNativeControl, line), "yakalanmamalı: \(line)")
        }
    }

    // MARK: - Yardımcı

    /// Kuralı ihlal eden satırlar: `dosya:satır`.
    private static func offenders(in paths: [String], rule: NSRegularExpression) throws -> [String] {
        var offenders: [String] = []
        for url in try files(in: paths) {
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in codeLines(text).enumerated() where matches(rule, line) {
                offenders.append("\(url.lastPathComponent):\(index + 1)")
            }
        }
        return offenders
    }

    private static func matches(_ rule: NSRegularExpression, _ line: String) -> Bool {
        rule.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    /// Yorumlar ve `#if DEBUG` preview blokları boş satıra çevrilir.
    private static func codeLines(_ text: String) -> [String] {
        var inDebug = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if DEBUG") { inDebug = true }
            defer { if trimmed.hasPrefix("#endif") { inDebug = false } }
            return inDebug || trimmed.hasPrefix("//") || trimmed.hasPrefix("///") ? "" : String(raw)
        }
    }

    private static func files(in paths: [String]) throws -> [URL] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI")
        var files: [URL] = []
        for path in paths {
            let url = root.appendingPathComponent(path)
            if url.pathExtension == "swift" {
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(path) yok — yol değişti mi?")
                files.append(url)
                continue
            }
            let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            let found = (enumerator?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }
            XCTAssertFalse(found.isEmpty, "\(path) boş — yol değişti mi?")
            files += found
        }
        return files
    }
}

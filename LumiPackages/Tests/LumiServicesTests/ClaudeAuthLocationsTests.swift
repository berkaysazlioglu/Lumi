import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 56 — kimlik bilgisinin aranacağı yerlerin saf hesabı.
final class ClaudeAuthLocationsTests: XCTestCase {
    /// Claude Code 2.1+ şeması: `Claude Code-credentials-<sha256(dir)[0..8]>`.
    /// Yanlış hesaplanırsa hesap değişimi CLI'a hiç ulaşmaz.
    func testScopedKeychainServiceUsesTheFirstEightSha256HexChars() {
        let service = ClaudeAuthLocations.scopedKeychainService(configDir: "/Users/dev/.claude")
        XCTAssertTrue(service.hasPrefix("\(ClaudeAuthLocations.legacyKeychainService)-"))
        let suffix = service.dropFirst(ClaudeAuthLocations.legacyKeychainService.count + 1)
        XCTAssertEqual(suffix.count, 8)
        XCTAssertTrue(suffix.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        XCTAssertNotEqual(
            service,
            ClaudeAuthLocations.scopedKeychainService(configDir: "/Users/other/.claude"),
            "farklı dizin farklı servis üretmeli"
        )
    }

    func testRuntimeFallsBackToHomeClaudeWhenNoConfigDirIsInherited() {
        let paths = ClaudeAuthLocations.runtime(
            homeDirectory: "/Users/dev", environment: [:], fileExists: { _ in false }
        )
        XCTAssertEqual(paths.configDir, "/Users/dev/.claude")
        XCTAssertEqual(paths.credentialsFile, "/Users/dev/.claude/.credentials.json")
        XCTAssertEqual(paths.configFile, "/Users/dev/.claude.json", "ev dizinindeki dosyaya düşülür")
    }

    func testRuntimePrefersTheColocatedConfigFileWhenItExists() {
        let paths = ClaudeAuthLocations.runtime(
            homeDirectory: "/Users/dev", environment: [:],
            fileExists: { $0 == "/Users/dev/.claude/.claude.json" }
        )
        XCTAssertEqual(paths.configFile, "/Users/dev/.claude/.claude.json")
    }

    func testInheritedConfigDirWins() {
        let paths = ClaudeAuthLocations.runtime(
            homeDirectory: "/Users/dev",
            environment: ["CLAUDE_CONFIG_DIR": "/tmp/isolated"],
            fileExists: { _ in false }
        )
        XCTAssertEqual(paths.configDir, "/tmp/isolated")
        XCTAssertEqual(paths.configFile, "/tmp/isolated/.claude.json")
    }

    /// Claude Code 2.1+ geçersiz kullanıcı adında (SSO e-postası) sabit ada düşer.
    func testKeychainUserFollowsClaudeCodesNaming() {
        XCTAssertEqual(ClaudeAuthLocations.keychainUser(environment: ["USER": "dev"]), "dev")
        XCTAssertEqual(ClaudeAuthLocations.keychainUser(environment: ["USER": "me@corp.com"]), "claude-code-user")
        XCTAssertFalse(ClaudeAuthLocations.keychainUser(environment: [:]).isEmpty)
    }

    // MARK: - Karar 190

    /// `CLAUDE_CONFIG_DIR` yokken CLI düz servisi kullanır; özel dizin ASLA
    /// düz servise düşmez (o kullanıcının kendi oturumudur).
    func testSystemDefaultUsesThePlainServiceAndProfilesUseTheirScopedOne() {
        XCTAssertEqual(ClaudeAuthLocations.keychainService(configDir: nil), "Claude Code-credentials")
        let scoped = ClaudeAuthLocations.keychainService(configDir: "/Users/dev/.lumi/claude-accounts/x/home")
        XCTAssertNotEqual(scoped, "Claude Code-credentials")
        XCTAssertTrue(scoped.hasPrefix("Claude Code-credentials-"))
    }

    /// Özet dizinin LİTERAL yazımından alınır: sondaki `/` başka bir kayıt
    /// demektir — login ve launch aynı dizeyi vermek zorunda.
    func testScopedServiceDependsOnTheLiteralSpellingButNotOnUnicodeNormalization() {
        XCTAssertNotEqual(
            ClaudeAuthLocations.scopedKeychainService(configDir: "/a/home"),
            ClaudeAuthLocations.scopedKeychainService(configDir: "/a/home/")
        )
        let decomposed = "/Users/Gu\u{0308}l/.claude"
        let composed = "/Users/G\u{00FC}l/.claude"
        XCTAssertEqual(
            ClaudeAuthLocations.scopedKeychainService(configDir: decomposed),
            ClaudeAuthLocations.scopedKeychainService(configDir: composed),
            "Claude Code özeti NFC yazımdan alır"
        )
    }

    func testCredentialsFileFollowsTheConfigDirectory() {
        let home = URL(fileURLWithPath: "/Users/dev")
        XCTAssertEqual(ClaudeAuthLocations.credentialsFile(configDir: nil, userHome: home).path,
                       "/Users/dev/.claude/.credentials.json")
        XCTAssertEqual(ClaudeAuthLocations.credentialsFile(configDir: "/p/home", userHome: home).path,
                       "/p/home/.credentials.json")
    }

    func testCliVersionGateRequiresScopedKeychainSupport() {
        XCTAssertEqual(ClaudeCLIVersion.parse("2.1.348 (Claude Code)"), ClaudeCLIVersion(major: 2, minor: 1, patch: 348))
        XCTAssertTrue(ClaudeCLIVersion.parse("2.1.0")!.supportsScopedCredentials)
        XCTAssertTrue(ClaudeCLIVersion.parse("3.0.1")!.supportsScopedCredentials)
        XCTAssertFalse(ClaudeCLIVersion.parse("2.0.77 (Claude Code)")!.supportsScopedCredentials)
        XCTAssertNil(ClaudeCLIVersion.parse("claude"))
    }
}

/// Kimlik çözümü ve "geçerli kimlik bilgisi" kapısı (karar 56).
final class ClaudeIdentityTests: XCTestCase {
    func testStatusOutputWinsOverOauthAccount() {
        let identity = ClaudeIdentity.resolve(
            statusJSON: #"{"email":"status@example.com","organizationName":"Status Org"}"#,
            oauthAccountJSON: #"{"emailAddress":"oauth@example.com","organizationUuid":"org-1"}"#,
            credentialsJSON: nil
        )
        XCTAssertEqual(identity.email, "status@example.com")
        XCTAssertEqual(identity.organizationName, "Status Org")
        XCTAssertEqual(identity.organizationUUID, "org-1", "status'ta yoksa oauth'tan tamamlanır")
    }

    func testFallsBackToCredentialsWhenNothingElseHasTheEmail() {
        let identity = ClaudeIdentity.resolve(
            statusJSON: "not json",
            oauthAccountJSON: nil,
            credentialsJSON: #"{"claudeAiOauth":{"email":"creds@example.com"}}"#
        )
        XCTAssertEqual(identity.email, "creds@example.com")
        XCTAssertNil(identity.organizationUUID)
    }

    func testBlankFieldsAreTreatedAsMissing() {
        let identity = ClaudeIdentity.resolve(
            statusJSON: #"{"email":"   ","organizationUuid":""}"#,
            oauthAccountJSON: nil, credentialsJSON: nil
        )
        XCTAssertNil(identity.email)
        XCTAssertNil(identity.organizationUUID)
    }

    /// Boş/bozuk bir blob yüzeye yazılırsa kullanıcı sessizce oturumdan düşer.
    func testOnlyCredentialsWithAnAccessTokenAreValid() {
        XCTAssertTrue(ClaudeIdentity.isValidCredentials(#"{"claudeAiOauth":{"accessToken":"t"}}"#))
        XCTAssertFalse(ClaudeIdentity.isValidCredentials(#"{"claudeAiOauth":{"accessToken":"  "}}"#))
        XCTAssertFalse(ClaudeIdentity.isValidCredentials(#"{"claudeAiOauth":{}}"#))
        XCTAssertFalse(ClaudeIdentity.isValidCredentials("{}"))
        XCTAssertFalse(ClaudeIdentity.isValidCredentials("not json"))
        XCTAssertFalse(ClaudeIdentity.isValidCredentials(nil))
    }
}

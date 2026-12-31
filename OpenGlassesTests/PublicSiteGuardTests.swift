import XCTest
@testable import OpenGlasses

/// Plan FY P0 item 7 — every public address the app reads comes from one base, `PublicSite.baseURL`.
///
/// Two halves. The derived addresses are pinned to the base *and* to the paths the old Pages
/// addresses used, because shipped builds reach this site through a redirect that keeps the path:
/// a derived path that drifted would 404 for new builds while old ones kept working, and nothing
/// else would notice. And the sources are scraped for an old Pages or repository address written
/// out anywhere else, so a new hard-coded link cannot quietly bypass the base.
final class PublicSiteGuardTests: XCTestCase {

    // MARK: - The derived addresses

    func testTheBaseIsAvenkin() {
        XCTAssertEqual(PublicSite.baseURL.absoluteString, "https://avenkin.com")
    }

    func testEveryDerivedAddressIsUnderTheBaseAtItsPublishedPath() {
        let expected: [(String, URL, String)] = [
            ("privacy", PublicSite.privacy, "/privacy.html"),
            ("support", PublicSite.support, "/support.html"),
            ("about", PublicSite.about, "/about.html"),
            ("skillPackCatalog", PublicSite.skillPackCatalog, "/skillpacks/catalog.json"),
            ("vaultPackCatalog", PublicSite.vaultPackCatalog, "/vaultpacks/catalog.json"),
            ("activationDirectory", PublicSite.activationDirectory, "/activation/"),
        ]
        for (name, url, path) in expected {
            XCTAssertEqual(url.scheme, "https", name)
            XCTAssertEqual(url.host, PublicSite.baseURL.host, "\(name) is not under the base")
            XCTAssertTrue(url.absoluteString.hasPrefix(PublicSite.baseURL.absoluteString + "/"),
                          "\(name) is not under the base")
            XCTAssertEqual(url.absoluteString, PublicSite.baseURL.absoluteString + path,
                           "\(name) must keep the path the old Pages address redirects to")
        }
    }

    /// The consumers read the base, not a copy of it.
    func testTheConsumersReadTheBase() {
        // Plan LS: the licence host first, the public site's copy second, and nothing else.
        XCTAssertEqual(ActivationKey.defaultSources, [LicenceHost.activationDirectory, PublicSite.activationDirectory])
        XCTAssertEqual(ActivationKeyResolver().sources.map { $0.appendingPathComponent("abc").absoluteString },
                       ["https://licence.avenkin.com/a/abc", "https://avenkin.com/activation/abc"])
        let defaults = UserDefaults.standard
        let savedSkill = defaults.object(forKey: "skillPackCatalogURL")
        let savedVault = defaults.object(forKey: "vaultPackCatalogURL")
        defer {
            defaults.set(savedSkill, forKey: "skillPackCatalogURL")
            defaults.set(savedVault, forKey: "vaultPackCatalogURL")
        }
        defaults.removeObject(forKey: "skillPackCatalogURL")
        defaults.removeObject(forKey: "vaultPackCatalogURL")
        XCTAssertEqual(Config.skillPackCatalogURL, PublicSite.skillPackCatalog.absoluteString)
        XCTAssertEqual(Config.vaultPackCatalogURL, PublicSite.vaultPackCatalog.absoluteString)

        // The existing override hooks keep working; only their defaults moved.
        Config.setSkillPackCatalogURL("https://packs.example.org/catalog.json")
        XCTAssertEqual(Config.skillPackCatalogURL, "https://packs.example.org/catalog.json")
        Config.setVaultPackCatalogURL("https://vaults.example.org/catalog.json")
        XCTAssertEqual(Config.vaultPackCatalogURL, "https://vaults.example.org/catalog.json")
    }

    /// Settings opens the public support page, which needs no account, and puts nothing from a
    /// report in its address. A source check: it reads the page's code, and everything that makes or
    /// sends a report.
    func testSettingsOpensTheSupportPageWithNoReportAttached() throws {
        let page = try String(contentsOf: Self.repoRoot.appendingPathComponent(
            "OpenGlasses/Sources/App/Views/DiagnosticsSupportView.swift"), encoding: .utf8)
        XCTAssertTrue(page.contains("UIApplication.shared.open(PublicSite.support)"))
        let opened = page.components(separatedBy: "UIApplication.shared.open(").dropFirst()
            .compactMap { $0.split(separator: ")").first.map(String.init) }
        XCTAssertEqual(Set(opened), ["PublicSite.support", "Self.discordURL"])
        XCTAssertNil(PublicSite.support.query)
        for path in ["Services/Diagnostics/ReportFile.swift", "Services/Diagnostics/TechnicalReport.swift",
                     "Services/Diagnostics/ReportScreenModel.swift", "App/Views/ReportScreen.swift",
                     "App/Views/ReportSending.swift", "App/ReportGathering.swift"] {
            let code = try String(contentsOf: Self.repoRoot.appendingPathComponent("OpenGlasses/Sources/" + path),
                                  encoding: .utf8)
            XCTAssertFalse(code.contains("URL(") || code.contains("URLComponents"),
                           "a report is never turned into a link: \(path)")
        }
    }

    // MARK: - The licence host (Plan LS)

    /// The host's address, spelled in pieces so this file is not itself a hit for its own scan.
    private static let licenceHostName = "licence" + "." + "avenkin.com"

    func testTheLicenceHostAndItsActivationPathArePinned() {
        XCTAssertEqual(LicenceHost.baseURL.absoluteString, "https://" + Self.licenceHostName)
        // Permanent once a build reads it: every installed build asks here first.
        XCTAssertEqual(LicenceHost.activationDirectory.absoluteString, "https://" + Self.licenceHostName + "/a/")
        XCTAssertEqual(LicenceHost.activationDirectory.host, LicenceHost.baseURL.host)
    }

    /// The activation lookup and the codes it opens name the same host: the seat service is the
    /// origin of a code's profile address, and that origin is where a key's file is looked up.
    func testTheLicenceHostIsTheOriginTheCodesName() {
        let profileAddress = "https://" + Self.licenceHostName + "/p/p-fixture"
        XCTAssertEqual(DeviceSeatLease.seatOrigin(profileAddress: profileAddress), LicenceHost.baseURL)
    }

    /// No source file writes the licence host's name except `LicenceHost` (comments aside), so a
    /// second copy of the address cannot drift from the pinned one.
    func testNoSourceFileWritesTheLicenceHostOutsideLicenceHost() throws {
        let root = Self.repoRoot.resolvingSymlinksInPath()
        let sourcesRoot = root.appendingPathComponent("OpenGlasses/Sources")
        guard let enumerator = FileManager.default.enumerator(
            at: sourcesRoot, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]) else {
            return XCTFail("could not enumerate OpenGlasses/Sources — the guard lost sight of the sources")
        }
        var scanned = 0
        var seenInLicenceHost = false
        var findings: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            let relative = String(url.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            for (index, line) in text.components(separatedBy: "\n").enumerated()
            where line.contains(Self.licenceHostName) && !Self.isComment(line) {
                if relative == "OpenGlasses/Sources/Utils/LicenceHost.swift" {
                    seenInLicenceHost = true
                } else {
                    findings.append("\(relative):\(index + 1)")
                }
            }
        }
        XCTAssertGreaterThan(scanned, 500, "the scan found too few files to be looking at the sources")
        XCTAssertTrue(seenInLicenceHost, "the scan no longer finds LicenceHost's own address — it is looking at the wrong thing")
        XCTAssertTrue(findings.isEmpty,
                      "The licence host is written outside LicenceHost. Read it from LicenceHost "
                      + "(Utils/LicenceHost.swift) instead: " + findings.joined(separator: ", "))
    }

    // MARK: - No address outside the base

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)   // <repo>/OpenGlassesTests/<thisfile>.swift
            .deletingLastPathComponent()  // <repo>/OpenGlassesTests
            .deletingLastPathComponent()  // <repo>
    }

    /// Spellings of the old public addresses. Assembled in pieces so this file is not itself a hit
    /// for a scan of the test sources, and so a rename's find-and-replace cannot rewrite them.
    private static let forbidden = [
        "github" + ".io",
        "github.com/" + "straff2002/" + "Open" + "Glasses",
        "githubusercontent.com/" + "straff2002/" + "Open" + "Glasses",
    ]

    /// The lines allowed to name the repository, because they read from it rather than from the
    /// published site, so they do not move with its domain: the downloadable translations, and the
    /// on-device voice model attached to one of its releases.
    private static let allowedLines: [(file: String, contains: String)] = [
        ("OpenGlasses/Sources/Services/LocalizationManager.swift",
         "raw.githubusercontent.com/" + "straff2002/" + "Open" + "Glasses/main/"),
        ("OpenGlasses/Sources/Services/TTS/NeuTTSModelBundle.swift",
         "github.com/" + "straff2002/" + "Open" + "Glasses/releases/download/neutts-mini-1/"),
    ]

    /// A comment line (`//`, `///`, or a line inside a block comment) documents; it does not
    /// fetch. Doc comments may name the old addresses to explain where things came from.
    private static func isComment(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("/*")
    }

    func testNoSourceFileWritesAnOldPublicAddress() throws {
        // The compiler and directory enumerator can spell the same macOS temporary worktree
        // as /tmp or /private/tmp. Normalize both before matching the path-specific allowlist.
        let root = Self.repoRoot.resolvingSymlinksInPath()
        let sourcesRoot = root.appendingPathComponent("OpenGlasses/Sources")
        guard let enumerator = FileManager.default.enumerator(
            at: sourcesRoot, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]) else {
            return XCTFail("could not enumerate OpenGlasses/Sources — the guard lost sight of the sources")
        }

        var scanned = 0
        var findings: [String] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            let relative = String(url.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                guard Self.forbidden.contains(where: { line.contains($0) }) else { continue }
                if Self.isComment(line) { continue }
                if Self.allowedLines.contains(where: { relative == $0.file && line.contains($0.contains) }) {
                    continue
                }
                findings.append("\(relative):\(index + 1)")
            }
        }

        XCTAssertGreaterThan(scanned, 500, "the scan found too few files to be looking at the sources")
        XCTAssertTrue(findings.isEmpty,
                      "An old public address is written outside PublicSite. Read it from "
                      + "PublicSite (Utils/PublicSite.swift) instead: " + findings.joined(separator: ", "))
    }

    /// The allowlist is not a loophole: each entry is still used, and there are only these two.
    func testTheAllowlistStillMatchesTheAddressesItLetsThrough() throws {
        for entry in Self.allowedLines {
            let text = try String(contentsOf: Self.repoRoot.appendingPathComponent(entry.file), encoding: .utf8)
            XCTAssertTrue(text.contains(entry.contains),
                          "\(entry.file) no longer reads that address from the repository; drop the allowlist entry")
        }
        XCTAssertEqual(Self.allowedLines.count, 2)
    }
}

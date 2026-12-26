import XCTest
@testable import OpenGlasses

/// Plan OY P2: what the public site and the entitlements say about signing in to a tool server is
/// what the app does. A mismatch shows only on a phone, as a page that never comes back.
final class MCPSignInSiteTests: XCTestCase {
    private func data(_ path: String) throws -> Data {
        try Data(contentsOf: SourceTree.repoRoot.appendingPathComponent(path))
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testTheMetadataDocumentDescribesTheApp() throws {
        let address = try XCTUnwrap(URL(string: MCPAuthClient.metadataDocument))
        let document = try object(data("site" + address.path))
        XCTAssertEqual(document["client_id"] as? String, MCPAuthClient.metadataDocument)
        XCTAssertEqual(document["client_name"] as? String, MCPAuthClient.name)
        XCTAssertEqual(document["redirect_uris"] as? [String], [MCPAuthClient.redirect])
        XCTAssertEqual(Set(document.keys), ["client_id", "client_name", "redirect_uris", "grant_types", "response_types",
                                            "token_endpoint_auth_method"])

        let registered = try object(MCPClientIdentity.registrationBody())
        let shared = Set(document.keys).intersection(registered.keys)
        XCTAssertEqual(shared.count, 5)
        for key in shared {
            XCTAssertEqual(document[key] as? NSObject, registered[key] as? NSObject, key)
        }
    }

    func testTheAppIsAssociatedWithTheHostASignInComesBackTo() throws {
        let host = try XCTUnwrap(URL(string: MCPAuthClient.redirect)?.host)
        let association = try object(data(".well-known/apple-app-site-association"))
        let credentials = try XCTUnwrap(association["webcredentials"] as? [String: Any])
        XCTAssertEqual(credentials["apps"] as? [String], ["B9L8ANZQZX.com.openglasses.app"])
        XCTAssertNotNil(association["applinks"], "the Meta sign-in still needs its own")

        let entry = "webcredentials:" + host
        for path in ["OpenGlasses/OpenGlasses.entitlements", "Config/Entitlements/Personal/OpenGlasses.entitlements.example"] {
            let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data(path), format: nil) as? [String: Any])
            let domains = try XCTUnwrap(plist["com.apple.developer.associated-domains"] as? [String], path)
            XCTAssertTrue(domains.contains(entry), path)
        }
        XCTAssertTrue(String(decoding: try data("project.base.yml"), as: UTF8.self).contains("- " + entry))
        XCTAssertTrue(String(decoding: try data("Scripts/setup-local-dev.sh"), as: UTF8.self).contains("string " + entry),
                      "an existing personal copy gets it too")
    }

    func testTheRedirectHasAPageWithNoScript() throws {
        let address = try XCTUnwrap(URL(string: MCPAuthClient.redirect))
        let page = String(decoding: try data("site" + address.path + "/index.html"), as: UTF8.self)
        XCTAssertTrue(page.contains("the app did not take over"))
        XCTAssertFalse(page.lowercased().contains("<script"))
        XCTAssertTrue(page.contains(#"<meta name="referrer" content="no-referrer">"#), "its address can hold a code")
        XCTAssertFalse(String(decoding: try data("site/sitemap.xml"), as: UTF8.self).contains(address.path))
    }
}

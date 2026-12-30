import Foundation
import XCTest
@testable import ContinoidMac

@MainActor
final class LocalPairingPageTests: XCTestCase {
    func testPairingPageServesOnlyTheExpiringURL() async throws {
        let device = "7a4d8a7f-caf8-4c77-b1b3-ae37e4ef862f"
        let server = LocalPairingPage(host: "127.0.0.1", deviceID: device, installer: nil)
        server.start()
        defer { server.stop() }

        for _ in 0..<60 {
            if server.url != nil || server.failed { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let url = try XCTUnwrap(server.url)
        let link = try XCTUnwrap(server.appLink)
        let deadline = try XCTUnwrap(server.expiresAt)
        XCTAssertEqual(link.scheme, "https")
        XCTAssertEqual(link.host, "continoid.github.io")
        XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.path, "/pair/")
        XCTAssertNil(link.query)
        XCTAssertEqual(link.fragment,
                       "127.0.0.1:\(TestInstance.listeningPort):\(device):\(Int(deadline.timeIntervalSince1970)):\(try XCTUnwrap(url.port)):\(url.lastPathComponent)")
        let oldURL = url
        var request = URLRequest(url: url)
        request.setValue("ru-RU, en;q=0.4", forHTTPHeaderField: "Accept-Language")
        let (data, reply) = try await URLSession.shared.data(for: request)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#"lang="ru""#))
        XCTAssertEqual((reply as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual((reply as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("device=\(device)"))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("continoid://lan-pair?"))
        let (_, badReply) = try await URLSession.shared.data(from: url.deletingLastPathComponent().appendingPathComponent("bad-token"))
        XCTAssertEqual((badReply as? HTTPURLResponse)?.statusCode, 404)
        server.expire()
        XCTAssertNil(server.url)
        XCTAssertNil(server.appLink)
        XCTAssertTrue(server.failed)
        server.regenerate()
        for _ in 0..<60 {
            if server.url != nil || server.failed { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let regenerated = try XCTUnwrap(server.url)
        XCTAssertNotEqual(server.appLink, link)
        XCTAssertNotEqual(regenerated.path, oldURL.path)
        let expiredOnNewListener = regenerated.deletingLastPathComponent().appendingPathComponent(oldURL.lastPathComponent)
        let (_, expiredReply) = try await URLSession.shared.data(from: expiredOnNewListener)
        XCTAssertEqual((expiredReply as? HTTPURLResponse)?.statusCode, 404)
    }

    func testDownloadURLServesOnlyTheBundledInstaller() async throws {
        let installer = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).apk")
        let contents = Data("Test APK contents".utf8)
        try contents.write(to: installer)
        defer { try? FileManager.default.removeItem(at: installer) }

        let server = LocalPairingPage(host: "127.0.0.1", installer: installer)
        server.start()
        defer { server.stop() }

        for _ in 0..<60 {
            if server.url != nil || server.failed { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let url = try XCTUnwrap(server.url)
        XCTAssertNil(server.appLink)
        XCTAssertEqual(url.lastPathComponent, "android.apk")
        let (data, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual(data, contents)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual((response as? HTTPURLResponse)?.mimeType, "application/vnd.android.package-archive")
        XCTAssertEqual((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Accept-Ranges"), "bytes")
        var resumed = URLRequest(url: url)
        resumed.setValue("bytes=5-", forHTTPHeaderField: "Range")
        let (remainder, resumedResponse) = try await URLSession.shared.data(for: resumed)
        XCTAssertEqual(remainder, Data(contents.dropFirst(5)))
        XCTAssertEqual((resumedResponse as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual((resumedResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"),
                       "bytes 5-\(contents.count - 1)/\(contents.count)")

        let (_, pairingResponse) = try await URLSession.shared.data(from: url.deletingLastPathComponent())
        XCTAssertEqual((pairingResponse as? HTTPURLResponse)?.statusCode, 404)
    }
}

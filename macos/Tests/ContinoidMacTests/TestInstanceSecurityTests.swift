import Darwin
import Foundation
import XCTest
@testable import ContinoidMac

final class TestInstanceSecurityTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testControlsRequirePrivateDirectoriesAndRejectLinks() throws {
        XCTAssertNil(TestInstance.controlDirectory, "Ordinary launches have no test controls")
        let root = try temporaryRoot()
        let directory = try XCTUnwrap(TestInstance.privateDirectory(named: "test-control", root: root))
        XCTAssertEqual(TestInstance.privateDirectory(named: "test-control", root: root), directory)
        XCTAssertTrue(LocalAgentCodesSocket.isPrivate(directory.path, kind: S_IFDIR, mode: 0o700))
        XCTAssertNil(TestInstance.privateDirectory(named: "../test", root: root))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: directory)
        XCTAssertNil(TestInstance.privateDirectory(named: "alias", root: root))
        XCTAssertEqual(chmod(directory.path, 0o755), 0)
        XCTAssertNil(TestInstance.privateDirectory(named: "test-control", root: root))
        XCTAssertEqual(chmod(root.path, 0o755), 0)
        XCTAssertNil(TestInstance.privateDirectory(named: "test-browsers", root: root))
    }

    func testCommandsAreBoundedPlainFilesAndSnapshotsStayInTheControlFolder() throws {
        let root = try temporaryRoot()
        let directory = try XCTUnwrap(TestInstance.privateDirectory(named: "test-control", root: root))
        let command = directory.appendingPathComponent("allow")
        try Data().write(to: command)
        XCTAssertEqual(TestInstance.command("allow", in: directory, consume: false), "")
        XCTAssertEqual(TestInstance.command("allow", in: directory), "")
        XCTAssertNil(TestInstance.command("allow", in: directory))
        let target = root.appendingPathComponent("other")
        try Data("keep".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: command, withDestinationURL: target)
        XCTAssertNil(TestInstance.command("allow", in: directory))
        try FileManager.default.linkItem(at: target, to: directory.appendingPathComponent("pair"))
        XCTAssertNil(TestInstance.command("pair", in: directory))
        XCTAssertEqual(try Data(contentsOf: target), Data("keep".utf8))
        try Data(count: (1 << 20) + 1).write(to: directory.appendingPathComponent("send-file"))
        XCTAssertNil(TestInstance.command("send-file", in: directory))
        XCTAssertEqual(TestInstance.snapshot("screen.png", in: directory), directory.appendingPathComponent("screen.png"))
        for name in ["../outside.png", "/tmp/outside.png", "image\0.png", "image"] {
            XCTAssertNil(TestInstance.snapshot(name, in: directory))
        }
    }
}

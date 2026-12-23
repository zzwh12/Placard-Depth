import Foundation
import XCTest
@testable import DepthCore

final class ImportSourceTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: root) }

    private func url(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: false) }

    func testFileSelectionWaitsForDismissalAndRunsOnce() {
        var flow = ImportFlow()
        let file = url("wallpaper.tendies")
        flow.open(.file)
        XCTAssertNil(flow.picked(.file(file)))
        XCTAssertNil(flow.panel)
        XCTAssertEqual(flow.dismissed(), .file(file))
        XCTAssertNil(flow.dismissed())
    }

    func testSelfDismissalThenDelegateAndOpenInPlace() {
        var flow = ImportFlow()
        let file = url("云端壁纸.tendies")
        flow.open(.file)
        flow.panel = nil
        XCTAssertNil(flow.dismissed())
        XCTAssertEqual(flow.picked(.file(file)), .file(file))
        XCTAssertNil(flow.dismissed())
        XCTAssertEqual(flow.picked(.file(file)), .file(file))
    }

    func testFolderSelectionRetainsPermissionURL() {
        var flow = ImportFlow()
        let file = url("wallpaper.ZIP")
        flow.open(.folder)
        XCTAssertNil(flow.picked(.folder(root)))
        XCTAssertEqual(flow.dismissed(), .folder(root))
        flow.open(.contents(root))
        XCTAssertEqual(flow.panel, .contents(root))
        XCTAssertNil(flow.picked(.file(file, folder: root)))
        XCTAssertEqual(flow.dismissed(), .file(file, folder: root))
    }

    func testCancelAndErrorDoNotReplayAnImport() {
        var flow = ImportFlow()
        flow.open(.file)
        XCTAssertNil(flow.picked(nil))
        XCTAssertNil(flow.dismissed())
        flow.open(.folder)
        XCTAssertNil(flow.picked(.failure("No URL")))
        XCTAssertEqual(flow.dismissed(), .failure("No URL"))
        XCTAssertNil(flow.dismissed())
    }

    func testListOnlyVisibleImmediateRegularFiles() async throws {
        for name in ["2.TENDIES", "10.zIp", "text.txt", ".hidden.tendies", "invalid.zip.txt"] {
            try Data([42]).write(to: url(name))
        }
        let subdirectory = root.appendingPathComponent("other.tendies", isDirectory: true)
        try fm.createDirectory(at: subdirectory, withIntermediateDirectories: true)
        try Data([1]).write(to: subdirectory.appendingPathComponent("sub.zip"))
        try fm.createSymbolicLink(at: url("link.zip"), withDestinationURL: url("2.TENDIES"))
        let files = try await ImportSource.files(in: root)
        XCTAssertEqual(files.map(\.lastPathComponent), ["2.TENDIES", "10.zIp"])
        XCTAssertThrowsError(try ImportSource.copy(subdirectory))
        XCTAssertThrowsError(try ImportSource.copy(url("2.TENDIES"), in: subdirectory))
    }

    func testFileAndFolderProduceIndependentCopies() async throws {
        let file = url("壁纸 副本 (1).Tendies")
        let data = Data("source bytes".utf8)
        try data.write(to: file)
        let files = try await ImportSource.files(in: root)
        let selected = try XCTUnwrap(files.first)
        let direct = try ImportSource.copy(file)
        defer { try? fm.removeItem(at: direct) }
        let viaFolder = try ImportSource.copy(selected, in: root)
        defer { try? fm.removeItem(at: viaFolder) }
        XCTAssertNotEqual(direct, viaFolder)
        XCTAssertNotEqual(direct, file)
        XCTAssertNotEqual(viaFolder, file)
        XCTAssertEqual(try Data(contentsOf: direct), data)
        try Data("replacement".utf8).write(to: direct)
        XCTAssertEqual(try Data(contentsOf: viaFolder), data)
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testEmptyFolderInvalidExtensionMissingAndEmptyFiles() async throws {
        let files = try await ImportSource.files(in: root)
        XCTAssertTrue(files.isEmpty)
        try Data([1, 2]).write(to: url("wallpaper.png"))
        try Data().write(to: url("empty.tendies"))
        XCTAssertThrowsError(try ImportSource.copy(url("wallpaper.png")))
        XCTAssertThrowsError(try ImportSource.copy(url("missing.ZIP")))
        XCTAssertThrowsError(try ImportSource.copy(url("empty.tendies")))
        XCTAssertThrowsError(try PackageFiles.checkSize(300 * 1024 * 1024 + 1))
    }
}

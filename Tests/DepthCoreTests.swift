import Foundation
import XCTest
import ZIPFoundation
@testable import DepthCore

final class DepthCoreTests: XCTestCase {
    var root: URL!
    let version = "descriptors/TEST/versions/0/"
    var contents: String { version + "contents/" }
    var oldFolder: String { contents + "Sample.wallpaper/" }
    var newFolder: String { contents + "7401.Clownfish-390w-844h@3x~iphone.wallpaper/" }
    let asset = Data([1, 2, 3, 4, 5, 6])
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func url(_ name: String) -> URL { root.appendingPathComponent(name) }
    func plane(_ role: String) -> String { newFolder + "7401.Clownfish_\(role)-390w-844h@3x~iphone.ca/" }
    func fixture(family: String = "Marble", roles: [String] = ["background","floating"], special: String = "") throws -> PackageFiles {
        var files = PackageFiles(scratch: root)
        try files.putPlist(oldFolder + "Wallpaper.plist", [
            "logicalScreenClass":"390w-844h@3x~iphone","identifier":42,"family":family,
            "assets":["lockAndHome":["default":["identifier":7401, "customSetting": "kept"]]],
            "name":"Test"
        ])
        try files.putPlist(contents + PackageFiles.infoName, ["wallpaperRepresentingIdentifier":42])
        try files.put(contents + ".unrelated", Data("kept".utf8))
        for role in roles {
            let folder = oldFolder + role + ".ca/"
            try files.putPlist(folder + "index.xml", ["unitsInPixelsInPlayer":true, "custom":1], xml: true)
            let doc = """
            <caml xmlns="http://www.apple.com/CoreAnimation/1.0"><CALayer id="#1" name="Root" bounds="0 0 1170 2532">
            <contents type="CGImage" src="assets/test.bin"/>
            <states><LKStateSetValue targetId="#1" keyPath="opacity"/></states>\(special)
            </CALayer></caml>
            """
            try files.put(folder + "main.caml", Data(doc.utf8))
            try files.put(folder + "assets/test.bin", asset)
        }
        return files
    }
    func converted(_ files: PackageFiles) throws -> (RepairReport,PackageFiles) {
        try files.save(url("in.tendies"))
        let original = try Data(contentsOf: url("in.tendies"))
        let report = try DepthRepair.process(url("in.tendies"), to: url("out.tendies"))
        XCTAssertEqual(try Data(contentsOf: url("in.tendies")), original)
        var out = PackageFiles(scratch: root)
        if report.changed + report.current > 0 { try out.load(url("out.tendies")) }
        else { XCTAssertFalse(FileManager.default.fileExists(atPath: url("out.tendies").path)) }
        return (report,out)
    }
    func testMigrateAndReopen() throws {
        let (report, out) = try converted(fixture())
        XCTAssertEqual(report.changed, 1)
        let plist = try out.plist(newFolder + "Wallpaper.plist")
        XCTAssertEqual(plist["family"] as? String, "Clownfish")
        let assets = try XCTUnwrap(plist["assets"] as? [String:[String:[String:Any]]])
        let config = try XCTUnwrap(assets["lockAndHome"]?["default"])
        XCTAssertEqual(config["customSetting"] as? String, "kept")
        XCTAssertEqual(config["type"] as? String, "LayeredAnimation")
        XCTAssertEqual(config["floatingAnimationFileNameKey"] as? String, "7401.Clownfish_Floating-390w-844h@3x~iphone.ca")
        for name in ["Background","Floating","Foreground"] {
            let index = try out.plist(plane(name) + "index.xml")
            XCTAssertEqual(index["publishedObjectNames"] as? [String], [name])
            let text = String(decoding: try out.data(plane(name) + "main.caml"), as: UTF8.self)
            XCTAssertEqual(try LayerDocument.rootID(text), name)
            if name != "Foreground" {
                XCTAssertTrue(text.contains("targetId=\"\(name)\""))
                XCTAssertEqual(try out.data(plane(name) + "assets/test.bin"), asset)
            }
        }
        for path in [contents + PackageFiles.optionsName,version + PackageFiles.renderingName] {
            let archive = try out.plist(path)
            let objects = try XCTUnwrap(archive["$objects"] as? [Any])
            XCTAssertEqual(objects.compactMap { ($0 as? [String:Any])?["depthEffectDisabled"] as? Bool }, [false])
        }
        XCTAssertEqual(try out.data(contents + ".unrelated"),Data("kept".utf8))
        let again = try DepthRepair.process(url("out.tendies"), to: url("again.tendies"))
        XCTAssertEqual(again.current,1)
        XCTAssertEqual(again.changed,0)
        XCTAssertEqual(try Data(contentsOf: url("out.tendies")), try Data(contentsOf: url("again.tendies")))
    }
    func testNonDestructiveFlags() throws {
        var files = try fixture(roles: ["background","foreground","floating"])
        try files.putPlist(version + PackageFiles.renderingName, ["depthEffectDisabled":true, "motionEffectsDisabled":true,"other":77])
        let (_,out) = try converted(files)
        let settings = try out.plist(version + PackageFiles.renderingName)
        XCTAssertEqual(settings["depthEffectDisabled"] as? Bool,false)
        XCTAssertEqual(settings["motionEffectsDisabled"] as? Bool,true)
        XCTAssertEqual(settings["other"] as? Int,77)
        XCTAssertEqual(try out.data(plane("Foreground") + "assets/test.bin"),asset)
    }
    func testLegacyOptionsWithoutRenderSlot() throws {
        var files = try fixture(family: "WWDC22", roles: ["background","floating","foreground"])
        let key = contents + PackageFiles.optionsName
        try files.put(key, DepthTemplates.options)
        var options = try files.plist(key)
        var objects = Array(try XCTUnwrap(options["$objects"] as? [Any]).prefix(8))
        var first = try XCTUnwrap(objects[1] as? [String: Any])
        for k in ["role","preferredRenderingConfiguration","luminance","ambientSupportedDataLayout"] { first[k] = nil }
        first["custom"] = "keep"
        objects[1] = first
        objects[5] = 2
        options["$objects"] = objects
        try files.putPlist(key, options)
        let (report, out) = try converted(files)
        XCTAssertEqual(report.changed, 1)
        let updated = try XCTUnwrap(try out.plist(key)["$objects"] as? [Any])
        XCTAssertEqual(updated.count, 12)
        guard updated.count == 12 else { return }
        XCTAssertEqual((updated[1] as? [String: Any])?["custom"] as? String,"keep")
        XCTAssertNotNil((updated[1] as? [String: Any])?["preferredRenderingConfiguration"])
        XCTAssertEqual(updated[5] as? Int, 2)
        XCTAssertEqual((updated[10] as? [String: Any])?["depthEffectDisabled"] as? Bool, false)
    }
    func testNoInventedSubject() throws {
        let (r,_) = try converted(fixture(roles:["background"]))
        XCTAssertEqual(r.skipped,1)
    }
    func testMercuryIsNotConverted() throws {
        let (r,_) = try converted(fixture(family:"Mercury"))
        XCTAssertEqual(r.skipped,1)
    }
    func testUnsupportedLayoutIsSkipped() throws {
        let (r,_) = try converted(fixture(special:"<CAMeshTransform/>"))
        XCTAssertEqual(r.skipped,1)
    }
    func testPreserveSourceAndOutput() throws {
        try fixture().save(url("in.tendies"))
        let before = try Data(contentsOf: url("in.tendies"))
        XCTAssertThrowsError(try DepthRepair.process(url("in.tendies"), to: url("in.tendies")))
        XCTAssertEqual(try Data(contentsOf: url("in.tendies")),before)
    }
    func testUnsafeNames() {
        for key in ["../file", "/test", "a//image", "x\\name", "a/../../escape", "a/.", "a:a"] {
            XCTAssertThrowsError(try PackageFiles.check(key))
        }
    }
    func testCorruptFile() throws {
        try Data([0,1,2]).write(to: url("bad.tendies"))
        XCTAssertThrowsError(try DepthRepair.process(url("bad.tendies"), to: url("out.tendies")))
    }
    func testScriptRemovedButAnimationKept() throws {
        let (r,out) = try converted(fixture(special:"<scriptObject src=\"test.js\"/>"))
        XCTAssertTrue(r.notes.contains { $0.contains("脚本") })
        let text = String(decoding: try out.data(plane("Floating") + "main.caml"), as: UTF8.self)
        XCTAssertFalse(text.contains("scriptObject"))
        XCTAssertTrue(text.contains("LKStateSetValue"))
    }

    func testCommunityMetadata() throws {
        guard let folder = ProcessInfo.processInfo.environment["FORMAT_SAMPLES"] else {
            throw XCTSkip("No optional public examples supplied.")
        }
        let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "tendies" }
        guard !urls.isEmpty else { throw XCTSkip("Public samples are offline.") }
        for sample in urls {
            let result = url("checked-" + sample.lastPathComponent)
            let r = try DepthRepair.process(sample, to: result)
            print("Public sample \(sample.lastPathComponent) changed=\(r.changed) ready=\(r.current) skipped=\(r.skipped) \(r.notes)")
            XCTAssertGreaterThan(r.changed + r.current, 0, sample.lastPathComponent)
            if r.changed + r.current == 0 { continue }
            var checked = PackageFiles(scratch: root)
            try checked.load(result)
            XCTAssertTrue(checked.map.keys.contains { $0.hasSuffix(PackageFiles.optionsName) })
            XCTAssertTrue(checked.map.keys.contains { $0.hasSuffix(PackageFiles.renderingName) })
            let second = try DepthRepair.process(result, to: url("again-" + sample.lastPathComponent))
            XCTAssertEqual(second.changed, 0)
            XCTAssertGreaterThanOrEqual(second.current, 1)
        }
    }
}

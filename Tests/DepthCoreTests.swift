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

    private func authoredLayer(_ role: String, oldBug: Bool = false) -> String {
        let identifier = oldBug ? role : "__capRootLayer__"
        let zoom = oldBug ? " scale(2.659090909090909, 2.659090909090909, 1)" : ""
        return """
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer id="\(identifier)" name="CAPlayground Root Layer" bounds="0 0 440 956" position="220 478" transform="rotate(0deg)\(zoom)">
            <sublayers>
              <CALayer id="stage" name="Root Layer" bounds="0 0 440 956" position="220 478" transform="rotate(0deg)">
                <sublayers><CALayer id="hero" position="220 377" bounds="0 0 440 780"/></sublayers>
              </CALayer>
            </sublayers>
            <states><LKState name="Locked"><elements><LKStateSetValue targetId="hero" keyPath="position.y"><value type="integer" value="377"/></LKStateSetValue></elements></LKState></states>
          </CALayer>
        </caml>
        """
    }

    func testPointCanvasIsFittedOnceAndBuild3IsRepairable() throws {
        var files = try fixture(family: "WWDC22")
        let roles = ["Background","Floating"]
        for role in roles {
            let dir = oldFolder + role.lowercased() + ".ca/"
            try files.putPlist(dir + "index.xml", ["rootDocument":"main.caml"], xml:true)
            try files.put(dir + "main.caml",Data(authoredLayer(role).utf8))
        }
        let (first, repaired) = try converted(files)
        XCTAssertEqual(first.changed, 1)
        var old = repaired
        for role in roles {
            let key = plane(role) + "main.caml"
            let text = String(decoding: try repaired.data(key), as: UTF8.self)
            XCTAssertTrue(text.contains("bounds=\"0 0 390 844\" position=\"195 422\""))
            XCTAssertTrue(text.contains("bounds=\"0 0 440 956\" position=\"195 422\""))
            XCTAssertTrue(text.contains("scale(0.8863636363636364, 0.8863636363636364, 1)"))
            XCTAssertFalse(text.contains("2.659"))
            XCTAssertEqual(text.components(separatedBy: "scale(").count, 2)
            XCTAssertTrue(text.contains("id=\"hero\" position=\"220 377\""))
            XCTAssertTrue(text.contains("type=\"integer\" value=\"377\""))
            try old.put(key, Data(authoredLayer(role, oldBug:true).utf8))
        }
        try old.save(url("build3.tendies"))
        let migration = try DepthRepair.process(url("build3.tendies"), to: url("build4.tendies"))
        XCTAssertEqual(migration.changed,1)
        var updated = PackageFiles(scratch: root)
        try updated.load(url("build4.tendies"))
        for key in repaired.map.keys {
            XCTAssertEqual(try repaired.data(key),try updated.data(key),key)
        }
        let again = try DepthRepair.process(url("build4.tendies"), to: url("next.tendies"))
        XCTAssertEqual(again.changed,0)
        XCTAssertEqual(again.current,1)
        XCTAssertEqual(try Data(contentsOf: url("build4.tendies")),try Data(contentsOf: url("next.tendies")))
    }

    func testDoNotOverrideAuthoredLayout() throws {
        let canvas = try Canvas("390w-844h@3x~iphone")
        let base = authoredLayer("Background")
        let custom = base.replacingOccurrences(of: "rotate(0deg)", with: "rotate(0deg) scale(1.2, 1.2, 1)")
        XCTAssertNil(try LayerDocument.alignCAP(custom, canvas:canvas, legacyOnly:true))
        XCTAssertNil(try LayerDocument.alignCAP(custom, canvas:canvas, legacyOnly:false))
        let extra = base.replacingOccurrences(of: "  </CALayer>\n    </sublayers>", with: "  </CALayer><CALayer name=\"other\"/>\n    </sublayers>")
        XCTAssertNotEqual(extra, base)
        XCTAssertNil(try LayerDocument.alignCAP(extra, canvas:canvas, legacyOnly:false))
        let offset = base.replacingOccurrences(of: "220 478", with: "224 470")
        XCTAssertNil(try LayerDocument.alignCAP(offset, canvas:canvas, legacyOnly:false))
        let two = try Canvas("390w-844h@2x~iphone")
        XCTAssertEqual(try LayerDocument.alignCAP(base,canvas:canvas,legacyOnly:false),
                       try LayerDocument.alignCAP(base,canvas:two,legacyOnly:false))
    }

    func testCommunityMetadata() async throws {
        guard let folder = ProcessInfo.processInfo.environment["FORMAT_SAMPLES"] else {
            throw XCTSkip("No optional public examples supplied.")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let urls = try await ImportSource.files(in: directory)
        guard !urls.isEmpty else { throw XCTSkip("Public samples are offline.") }
        for sample in urls {
            let result = url("checked-" + sample.lastPathComponent)
            let copy = try ImportSource.copy(sample, in: directory)
            defer { try? FileManager.default.removeItem(at: copy) }
            let r = try DepthRepair.process(copy, to: result)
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

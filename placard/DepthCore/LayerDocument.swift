import Foundation

// Keep authored content, states, timing and image references verbatim.
// Only change presentation containers and references to the published root.
enum LayerDocument {
    static func root(_ text: String) throws -> Range<String.Index> {
        guard let tag = text.range(of: #"<CALayer\b[^>]*>"#, options: .regularExpression) else {
            throw RepairFailure.unsupported("主图层格式不受支持。")
        }
        return tag
    }

    static func attribute(_ name: String, in tag: String) -> Range<String.Index>? {
        let regex = try? NSRegularExpression(pattern: #"\s"# + name + #"\s*=\s*(["'])(.*?)\1"#)
        guard let match = regex?.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        return Range(match.range(at: 2), in: tag)
    }
    static func get(_ name: String, in tag: String) -> String? {
        attribute(name, in: tag).map { String(tag[$0]) }
    }
    static func set(_ name: String, _ value: String, in tag: inout String) {
        if let range = attribute(name, in: tag) { tag.replaceSubrange(range, with: value) }
        else { tag.insert(contentsOf: " \(name)=\"\(value)\"", at: tag.index(tag.startIndex, offsetBy: 8)) }
    }
    static func rootID(_ text: String) throws -> String? {
        let tag = try root(text)
        return get("id", in: String(text[tag]))
    }

    static func publish(_ original: String, role: Plane, canvas: Canvas, pixels: Bool, notes: inout [String]) throws -> String {
        guard !original.contains("<!DOCTYPE"),
              original.range(of: #"<LKState(Add|Remove)Element\b|CAMeshTransform|\bmeshTransform\s*="#, options: .regularExpression) == nil else {
            throw RepairFailure.unsupported("此包使用会影响景深的网格或动态增删图层，已跳过并保留动画。")
        }
        let stripped = original.replacingOccurrences(of: #"(?s)<scriptObject\b[^>]*?/\s*>|<scriptObject\b[^>]*?>.*?</scriptObject>"#, with: "", options: .regularExpression)
        if stripped != original { notes.append("副本已移除不兼容的脚本引用，部分交互可能改变。") }
        let range = try root(stripped)
        var tag = String(stripped[range])
        let old = get("id", in: tag)
        let name = role.rawValue
        if old != name && stripped.range(of: #"\sid\s*=\s*["']"# + name + #"["']"#, options: .regularExpression) != nil {
            throw RepairFailure.unsupported("存在重复的图层 ID，无法保留动画引用。")
        }
        set("id", name, in: &tag)
        // Screen density must never be applied to a canvas authored in points.
        // Legacy CAP files often omit units entirely.
        if pixels, get("name", in: tag) != "CAPlayground Root Layer",
           let bounds = get("bounds", in: tag) {
            let parts = bounds.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            if parts.count == 4, parts[2] > 0, parts[3] > 0 {
                let w = Double(canvas.width), h = Double(canvas.height)
                if abs(parts[2]/w - 1) >= 0.05 || abs(parts[3]/h - 1) >= 0.05 {
                    let scale = max(w/parts[2], h/parts[3]) * Double(canvas.scale)
                    guard scale.isFinite && scale > 0.05 && scale < 20 else {
                        throw RepairFailure.unsupported("画布比例异常，已保留原始图层。")
                    }
                    if abs(scale - 1) > 0.000001 {
                        let transform = get("transform", in: tag).map { $0 + " " } ?? ""
                        set("transform", transform + "scale(\(scale), \(scale), 1)", in: &tag)
                    }
                }
            }
        }
        var text = stripped.replacingCharacters(in: range, with: tag)
        if let old, !old.isEmpty, old != name {
            let pattern = #"(\btargetId\s*=\s*["'])"# + NSRegularExpression.escapedPattern(for: old) + #"(["'])"#
            text = text.replacingOccurrences(of: pattern, with: "$1" + name + "$2", options: .regularExpression)
        }
        if let aligned = try alignCAP(text, canvas: canvas, legacyOnly: false) {
            text = aligned
        }
        try validate(text)
        return text
    }

    static func validate(_ text: String) throws {
        guard !text.contains("<!DOCTYPE") else { throw RepairFailure.unsupported("图层文档不受支持。") }
        let parser = XMLParser(data: Data(text.utf8))
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { throw RepairFailure.unsupported("图层文档损坏，已跳过这份样式。") }
    }
}

extension PackageFiles {
    mutating func publishPlane(_ folder: String, role: Plane, canvas: Canvas, notes: inout [String]) throws {
        let key = folder + "/main.caml", indexKey = folder + "/index.xml"
        let index = map[indexKey] != nil ? try plist(indexKey) : [:]
        guard let text = String(data: try data(key), encoding: .utf8) else {
            throw RepairFailure.unsupported("图层文档编码不受支持。")
        }
        let pixelUnits = (index["unitsInPixelsInPlayer"] as? Bool) ?? false
        let updated = try LayerDocument.publish(text, role: role, canvas: canvas, pixels: pixelUnits, notes: &notes)
        try put(key, Data(updated.utf8))
        try writeIndex(folder, original: index, role: role, canvas: canvas)
    }

    mutating func emptyPlane(_ folder: String, role: Plane, canvas: Canvas) throws {
        let text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <caml xmlns="http://www.apple.com/CoreAnimation/1.0">
          <CALayer id="\(role.rawValue)" name="\(role.rawValue)" bounds="0 0 \(canvas.width) \(canvas.height)" position="\(Double(canvas.width)/2) \(Double(canvas.height)/2)" geometryFlipped="0" hidden="0" contentsFormat="RGBA8"/>
        </caml>
        """
        try put(folder + "/main.caml", Data(text.utf8))
        try writeIndex(folder, original: [:], role: role, canvas: canvas)
    }

    mutating func writeIndex(_ folder: String, original: [String: Any], role: Plane, canvas: Canvas) throws {
        var index = original
        index["rootDocument"] = "main.caml"
        index["assetManifest"] = "assetManifest.caml"
        index["documentWidth"] = Double(canvas.width)
        index["documentHeight"] = Double(canvas.height)
        index["documentResizesToView"] = false
        index["publishedObjectNames"] = [role.rawValue]
        index["scalesToFitInPlayer"] = true
        index["unitsInPixelsInPlayer"] = false
        if index["geometryFlipped"] == nil { index["geometryFlipped"] = false }
        if index["loopingEnabled"] == nil { index["loopingEnabled"] = true }
        try putPlist(folder + "/index.xml", index, xml: true)
        let manifest = folder + "/assetManifest.caml"
        if map[manifest] == nil {
            try put(manifest, Data(#"<caml xmlns="http://www.apple.com/CoreAnimation/1.0"><MicaAssetManifest><modules type="NSArray"/></MicaAssetManifest></caml>"#.utf8))
        }
    }
}

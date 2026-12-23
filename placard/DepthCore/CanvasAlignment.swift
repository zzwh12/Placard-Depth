import Foundation

extension LayerDocument {
    // CAPlayground exports a viewport and a nested artboard in points, e.g.
    // 440x956, even when the descriptor says 390w-844h@3x. The inner layer is
    // the coordinate space of every keyframe, so fit it exactly once. Never
    // rewrite the individual character positions or use @3x as a zoom factor.
    static func alignCAP(_ source: String, canvas: Canvas, legacyOnly: Bool) throws -> String? {
        let outerRange = try root(source)
        var outer = String(source[outerRange])
        guard get("name", in: outer) == "CAPlayground Root Layer",
              let rect = numbers("bounds", in: outer), rect.count == 4,
              rect[0] == 0, rect[1] == 0, rect[2] > 0, rect[3] > 0,
              centered(outer, in: rect) else { return nil }
        let w = Double(canvas.width), h = Double(canvas.height)
        let sx = w / rect[2], sy = h / rect[3]
        guard rect[2] != w || rect[3] != h,
              (0.5...1.6).contains(sx), (0.5...1.6).contains(sy),
              abs(sx / sy - 1) < 0.16 else { return nil }

        let fit = max(sx, sy)
        var transform = get("transform", in: outer) ?? ""
        let oldScale = fit * Double(canvas.scale)
        let suffix = "scale(\(oldScale), \(oldScale), 1)"
        let oldBug = (abs(rect[2]/w - 1) >= 0.05 || abs(rect[3]/h - 1) >= 0.05)
            && (transform == suffix || transform.hasSuffix(" " + suffix))
        if legacyOnly && !oldBug { return nil }
        if oldBug {
            transform.removeLast(suffix.count)
            transform = transform.trimmingCharacters(in: .whitespaces)
            set("transform", transform.isEmpty ? "scale(1, 1, 1)" : transform, in: &outer)
        }
        guard !transform.contains("scale(") else { return nil }

        let tail = String(source[outerRange.upperBound...])
        guard let start = tail.range(of: #"^\s*<sublayers>\s*<CALayer\b[^>]*>"#, options: .regularExpression) else { return nil }
        let prefix = String(tail[start])
        let childRange = try root(prefix)
        var artboard = String(prefix[childRange])
        guard get("name", in: artboard) == "Root Layer",
              numbers("bounds", in: artboard) == rect, centered(artboard, in: rect),
              !source.contains("<!DOCTYPE") else { return nil }
        // Reject additional sibling layers: scaling just one would split the scene.
        let scan = ArtboardScan()
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = scan
        guard parser.parse(), scan.children == 1 else { return nil }
        for tag in [outer, artboard] {
            if let id = get("id", in: tag), !id.isEmpty {
                let target = #"\btargetId\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: id) + #"["']"#
                if source.range(of: target, options: .regularExpression) != nil { return nil }
            }
        }
        var innerTransform = get("transform", in: artboard) ?? ""
        guard !innerTransform.contains("scale(") else { return nil }
        let center = half(canvas.width) + " " + half(canvas.height)
        set("bounds", "0 0 \(canvas.width) \(canvas.height)", in: &outer)
        set("position", center, in: &outer)
        set("position", center, in: &artboard)
        if abs(fit - 1) > 0.000001 {
            if !innerTransform.isEmpty { innerTransform += " " }
            innerTransform += "scale(\(fit), \(fit), 1)"
            set("transform", innerTransform, in: &artboard)
        }
        let wrapper = prefix.replacingCharacters(in: childRange, with: artboard)
        return String(source[..<outerRange.lowerBound]) + outer + wrapper + String(tail[start.upperBound...])
    }

    private static func numbers(_ field: String, in tag: String) -> [Double]? {
        guard let text = get(field, in: tag) else { return nil }
        let words = text.split(whereSeparator: \.isWhitespace)
        let values = words.compactMap { Double($0) }
        guard words.count == values.count && values.allSatisfy({ $0.isFinite }) else { return nil }
        return values
    }

    private static func centered(_ tag: String, in rect: [Double]) -> Bool {
        if get("anchorPoint", in: tag) != nil && numbers("anchorPoint", in: tag) != [0.5, 0.5] { return false }
        guard let p = numbers("position", in: tag), p.count == 2 else { return false }
        return abs(p[0] - rect[2]/2) < 0.01 && abs(p[1] - rect[3]/2) < 0.01
    }

    private static func half(_ value: Int) -> String {
        value % 2 == 0 ? String(value/2) : String(Double(value)/2)
    }
}

private final class ArtboardScan: NSObject, XMLParserDelegate {
    private var stack: [String] = []
    var children = 0
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if stack == ["caml", "CALayer", "sublayers"] { children += 1 }
        stack.append(elementName)
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = stack.popLast()
    }
}

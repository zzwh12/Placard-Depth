import Foundation

enum Plane: String, CaseIterable {
    case background = "Background", floating = "Floating", foreground = "Foreground"
    var keys: [String] {
        let name = rawValue.lowercased() + "AnimationFileName"
        return self == .floating ? [name + "Key", name] : [name, name + "Key"]
    }
    static func recognize(_ name: String) -> Plane? {
        let words = name.lowercased().split(whereSeparator: { !$0.isLetter })
        for (plane, short) in [(Plane.background, "bg"), (.floating, "fl"), (.foreground, "fg")] {
            if words.contains(Substring(plane.rawValue.lowercased())) || words.contains(Substring(short)) { return plane }
        }
        return nil
    }
}

struct Canvas {
    let name: String
    let width: Int
    let height: Int
    let scale: Int
    init(_ value: String?) throws {
        let text = value ?? ""
        let parts = text.split(whereSeparator: { !$0.isNumber })
        guard text.range(of: #"^[0-9]{2,4}w-[0-9]{2,4}h@[1-4]x[A-Za-z0-9.~_-]{0,64}$"#, options: .regularExpression) != nil,
              parts.count >= 3, let w = Int(parts[0]), let h = Int(parts[1]), let s = Int(parts[2]),
              w > 0 && h > 0 else { throw RepairFailure.unsupported("屏幕尺寸不明，已保留原始比例。") }
        name = text
        width = w
        height = h
        scale = s
    }
}

extension PackageFiles {
    static let optionsName = ".com.apple.posterkit.provider.contents.configurableOptions.plist"
    static let renderingName = "com.apple.posterkit.provider.instance.renderingConfiguration.plist"
    static let infoName = "com.apple.posterkit.provider.contents.userInfo"

    // Read property lists as data. Never unarchive classes from an input package.
    mutating func enableDepth(_ key: String, template: Data) throws -> Bool {
        guard map[key] != nil else { try put(key, template); return true }
        var archive = try plist(key)
        guard var objects = archive["$objects"] as? [Any] else {
            if let disabled = archive["depthEffectDisabled"] as? Bool {
                if !disabled { return false }
                archive["depthEffectDisabled"] = false
                try putPlist(key, archive)
                return true
            }
            throw RepairFailure.unsupported("已有自定义景深设置，无法在保留其他选项的同时修复。")
        }
        var seen = false, changed = false
        for i in objects.indices {
            guard var object = objects[i] as? [String: Any], let off = object["depthEffectDisabled"] as? Bool else { continue }
            seen = true
            if off { object["depthEffectDisabled"] = false; objects[i] = object; changed = true }
        }
        // A common WWDC22 archive already has options but no rendering object.
        // Preserve all eight original slots and their UID links.
        if !seen, key.hasSuffix(Self.optionsName), objects.count == 8,
           (objects[7] as? [String: Any])?["$classname"] as? String == "PRPosterConfigurableOptions",
           var root = objects[1] as? [String: Any], root["preferredRenderingConfiguration"] == nil,
           let modern = try PropertyListSerialization.propertyList(from: template, options: [], format: nil) as? [String: Any],
           let additional = modern["$objects"] as? [Any], additional.count == 12,
           let fields = additional[1] as? [String: Any] {
            for field in ["role", "preferredRenderingConfiguration", "luminance", "ambientSupportedDataLayout"] where root[field] == nil {
                root[field] = fields[field]
            }
            objects[1] = root
            objects.append(contentsOf: additional.dropFirst(8))
            seen = true
            changed = true
        }
        guard seen else { throw RepairFailure.unsupported("未识别已有的渲染选项，已保留原配置。") }
        if changed { archive["$objects"] = objects; try putPlist(key, archive) }
        return changed
    }

    mutating func modernize(_ path: String, report: inout RepairReport) throws -> Bool {
        let parts = path.components(separatedBy: "/")
        let count = parts.count
        guard count >= 6, parts[count-5] == "versions", parts[count-3] == "contents",
              !path.lowercased().contains("mercuryposter"), !path.lowercased().contains("video-descriptor")
        else { throw RepairFailure.unsupported("跳过空间照片、视频或不匹配的目录结构。") }
        let folder = parts.dropLast().joined(separator: "/")
        let contents = parts.dropLast(2).joined(separator: "/")
        let version = parts.dropLast(3).joined(separator: "/")
        var wp = try plist(path)
        let family = (wp["family"] as? String ?? "").lowercased()
        guard family != "mercury" else { throw RepairFailure.unsupported("空间照片使用另一种格式，已跳过。") }
        var assets = wp["assets"] as? [String: Any] ?? [:]
        var group = assets["lockAndHome"] as? [String: Any] ?? [:]
        var primary = group["default"] as? [String: Any] ?? [:]
        let candidates = Set(map.keys.compactMap { entry -> String? in
            guard entry.hasPrefix(folder + "/") else { return nil }
            let component = entry.dropFirst(folder.count + 1).split(separator: "/").first
            guard let name = component, name.hasSuffix(".ca") else { return nil }
            return String(name)
        })
        var planes = [Plane:String]()
        for role in Plane.allCases {
            let explicit = role.keys.compactMap { primary[$0] as? String }.first
            if let explicit, candidates.contains(explicit) { planes[role] = explicit; continue }
            let matches = candidates.filter { Plane.recognize($0) == role }
            if matches.count == 1 { planes[role] = matches.first }
        }
        guard planes[.background] != nil, planes[.foreground] != nil || planes[.floating] != nil else {
            throw RepairFailure.unsupported("缺少独立背景或主体图层，无法从单层画面恢复景深。")
        }
        guard Set(planes.values) == candidates, planes.count == candidates.count else {
            throw RepairFailure.unsupported("多组或重复图层无法安全合并，保留原有样式。")
        }
        let optionsKey = contents + "/" + Self.optionsName
        let renderingKey = version + "/" + Self.renderingName
        let optionsChanged = try enableDepth(optionsKey, template: DepthTemplates.options)
        let renderingChanged = try enableDepth(renderingKey, template: DepthTemplates.rendering)
        let bound = try planes.allSatisfy { role, name in
            let key = folder + "/" + name
            guard map[key + "/index.xml"] != nil else { return false }
            let index = try plist(key + "/index.xml")
            guard let names = index["publishedObjectNames"] as? [String], names.contains(role.rawValue),
                  let caml = String(data: try data(key + "/main.caml"), encoding: .utf8) else { return false }
            return try LayerDocument.rootID(caml) == role.rawValue
        }
        let attached = planes.allSatisfy { role, name in role.keys.contains { (primary[$0] as? String) == name } }
        if family == "clownfish" && bound && attached && planes.count == 3 {
            // Build 3 could publish valid depth metadata with an extra @Nx
            // transform. Recognize that exact layout before the ready shortcut.
            var aligned = false
            if let canvas = try? Canvas(wp["logicalScreenClass"] as? String) {
                for name in planes.values {
                    let key = folder + "/" + name + "/main.caml"
                    guard let text = String(data: try data(key), encoding: .utf8),
                          let corrected = try LayerDocument.alignCAP(text, canvas: canvas, legacyOnly: true) else { continue }
                    try LayerDocument.validate(corrected)
                    try put(key, Data(corrected.utf8))
                    aligned = true
                }
            }
            if aligned { report.note("已修正旧版的额外放大与位置偏移，保留原动画坐标。") }
            return optionsChanged || renderingChanged || aligned
        }
        let canvas = try Canvas(wp["logicalScreenClass"] as? String)
        let idValue = primary["identifier"] ?? wp["identifier"]
        let id = (idValue as? NSNumber)?.stringValue ?? (idValue as? String) ?? "7400"
        guard id.range(of: #"^[0-9]{1,18}$"#, options: .regularExpression) != nil else {
            throw RepairFailure.unsupported("无法识别这份壁纸的图层标识。")
        }
        let bundleName = "\(id).Clownfish-\(canvas.name).wallpaper"
        var names = [Plane:String]()
        var notes: [String] = []
        for role in Plane.allCases {
            let name = "\(id).Clownfish_\(role.rawValue)-\(canvas.name).ca"
            let newPath = folder + "/" + name
            if let old = planes[role] {
                let oldPath = folder + "/" + old
                try publishPlane(oldPath, role: role, canvas: canvas, notes: &notes)
                try rename(oldPath, newPath)
            } else {
                try emptyPlane(newPath, role: role, canvas: canvas)
                notes.append("已补齐透明占位层，保留原有主体。遮挡范围取决于原壁纸的图层。")
            }
            names[role] = name
        }

        primary["type"] = "LayeredAnimation"
        if primary["identifier"] == nil, let n = Int(id) { primary["identifier"] = n }
        for role in Plane.allCases { primary[role.keys[0]] = names[role] }
        group["default"] = primary
        assets["lockAndHome"] = group
        for (key, value) in assets {
            guard var variants = value as? [String: Any] else { continue }
            for (variantKey, raw) in variants {
                guard var variant = raw as? [String: Any] else { continue }
                for role in Plane.allCases {
                    for field in role.keys where variant[field] != nil {
                        if let previous = variant[field] as? String, !previous.isEmpty,
                           previous != names[role], previous != planes[role] {
                            throw RepairFailure.unsupported("浅色和深色样式引用了不同图层，已跳过。")
                        }
                        variant[field] = names[role]
                    }
                }
                variants[variantKey] = variant
            }
            assets[key] = variants
        }
        wp["family"] = "Clownfish"
        wp["assets"] = assets
        if ((wp["contentVersion"] as? NSNumber)?.doubleValue ?? 0) < 1.01 { wp["contentVersion"] = 1.01 }
        if wp["disableAdaptiveTime"] == nil { wp["disableAdaptiveTime"] = true }
        if wp["maximumAdaptiveTimeMultiplier"] == nil { wp["maximumAdaptiveTimeMultiplier"] = 2.0 }
        try putPlist(path, wp)
        try rename(folder, contents + "/" + bundleName)
        let info = contents + "/" + Self.infoName
        if map[info] != nil {
            var user = try plist(info)
            user["wallpaperRepresentingFileName"] = bundleName
            try putPlist(info, user)
        }
        for note in notes { report.note(note) }
        return true
    }
}

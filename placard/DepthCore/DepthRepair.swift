import Foundation
import ZIPFoundation

enum RepairFailure: LocalizedError {
    case invalid(String)
    case unsupported(String)
    var errorDescription: String? {
        switch self {
        case .invalid(let message), .unsupported(let message): return message
        }
    }
}

struct RepairReport: Codable, Sendable {
    var changed = 0
    var current = 0
    var skipped = 0
    var notes: [String] = []
    mutating func note(_ message: String) {
        if notes.count < 6 && !notes.contains(message) { notes.append(message) }
    }

    var title: String {
        if changed > 0 { return skipped > 0 ? "已修复部分配置" : "已修复景深配置" }
        return current > 0 ? "已包含景深配置" : "未找到可修复的图层"
    }
}

// Logical archive names are never used as paths on disk. Each regular file
// lives in a flat scratch directory. A failed conversion discards the plan.
struct PackageFiles {
    let scratch: URL
    var map = [String: URL]()
    static let limit: UInt64 = 512 * 1024 * 1024
    static func check(_ path: String) throws {
        let components = path.components(separatedBy: "/")
        guard path.utf8.count <= 1024, components.count <= 38,
              !path.contains("\\"), !path.contains(":"), !path.contains("\0"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 })
        else { throw RepairFailure.invalid("壁纸包中的文件名无效。") }
    }

    static func checkSize(_ bytes: Int) throws {
        guard bytes > 0 && bytes <= 300 * 1024 * 1024 else {
            throw RepairFailure.invalid("请选择大小在 300 MB 以内的壁纸包。")
        }
    }

    mutating func load(_ source: URL) throws {
        try Self.checkSize(source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        let archive = try Archive(url: source, accessMode: .read)
        var names = Set<String>()
        var total: UInt64 = 0
        for (index, entry) in archive.enumerated() {
            try Task.checkCancellation()
            guard index < 6000, entry.type != .symlink else {
                throw RepairFailure.invalid("壁纸包内有链接或文件过多。")
            }
            if entry.type == .directory { continue }
            var path = entry.path
            while path.hasPrefix("./") { path.removeFirst(2) }
            try Self.check(path)
            if path.split(separator: "/").contains("__MACOSX") || path.hasSuffix(".DS_Store") { continue }
            guard names.insert(path.lowercased()).inserted, entry.uncompressedSize <= Self.limit - total else {
                throw RepairFailure.invalid("壁纸包有重复文件或解压后超过 512 MB。")
            }
            let file = scratch.appendingPathComponent(UUID().uuidString)
            guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
                throw RepairFailure.invalid("暂存失败，请检查储存空间。")
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            var count: UInt64 = 0
            let crc = try archive.extract(entry, bufferSize: 65_536) { chunk in
                try Task.checkCancellation()
                guard UInt64(chunk.count) <= entry.uncompressedSize - count else {
                    throw RepairFailure.invalid("壁纸包中的文件长度异常。")
                }
                count += UInt64(chunk.count)
                try handle.write(contentsOf: chunk)
            }
            guard crc == entry.checksum && count == entry.uncompressedSize else {
                throw RepairFailure.invalid("壁纸包校验失败，请重新下载。")
            }
            total += count
            map[path] = file
        }
    }

    func data(_ key: String) throws -> Data {
        guard let file = map[key], let count = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              count > 0, count <= 10 * 1024 * 1024 else {
            throw RepairFailure.unsupported("缺少图层文件或配置过大。")
        }
        return try Data(contentsOf: file)
    }

    func plist(_ key: String) throws -> [String: Any] {
        let raw = try data(key)
        guard let dict = try? PropertyListSerialization.propertyList(from: raw, options: [], format: nil) as? [String: Any]
        else { throw RepairFailure.unsupported("配置文件格式无法识别。") }
        return dict
    }

    mutating func put(_ key: String, _ data: Data) throws {
        try Self.check(key)
        let file = scratch.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        map[key] = file
    }

    mutating func putPlist(_ key: String, _ dict: [String: Any], xml: Bool = false) throws {
        try put(key, PropertyListSerialization.data(fromPropertyList: dict, format: xml ? .xml : .binary, options: 0))
    }

    mutating func rename(_ old: String, _ new: String) throws {
        guard old != new else { return }
        let files = map.filter { $0.key.hasPrefix(old + "/") }
        guard !files.isEmpty, !map.keys.contains(where: { $0.lowercased().hasPrefix(new.lowercased() + "/") && !$0.hasPrefix(old + "/") })
        else { throw RepairFailure.unsupported("图层名称重复，已保留原有配置。") }
        for (key, file) in files {
            let renamed = new + key.dropFirst(old.count)
            try Self.check(renamed)
            map[key] = nil
            map[renamed] = file
        }
    }

    func save(_ destination: URL) throws {
        let archive = try Archive(url: destination, accessMode: .create)
        var names = Set<String>()
        for key in map.keys.sorted() {
            try Task.checkCancellation()
            guard let file = map[key], names.insert(key.lowercased()).inserted else {
                throw RepairFailure.invalid("导出文件名称重复。")
            }
            try archive.addEntry(with: key, fileURL: file, compressionMethod: .deflate, bufferSize: 65_536)
        }
    }
}

enum DepthRepair {
    static func process(_ source: URL, to destination: URL, progress: @Sendable (String) -> Void = { _ in }) throws -> RepairReport {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else { throw RepairFailure.invalid("无法覆盖已有文件。") }
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        var files = PackageFiles(scratch: temp)
        progress("正在校验壁纸包")
        try files.load(source)
        let plistKeys = files.map.keys.filter { $0.hasSuffix(".wallpaper/Wallpaper.plist") }.sorted()
        guard plistKeys.count <= 48 else { throw RepairFailure.invalid("壁纸版本过多，无法安全处理。") }
        guard !plistKeys.isEmpty else { throw RepairFailure.unsupported("未检测到分层壁纸。空间照片、普通视频和单张照片不能从此处生成景深。") }
        var report = RepairReport()
        for path in plistKeys {
            try Task.checkCancellation()
            progress("正在检查图层和景深选项")
            var plan = files
            do {
                if try plan.modernize(path, report: &report) {
                    report.changed += 1
                    files = plan
                } else { report.current += 1 }
            } catch RepairFailure.unsupported(let why) {
                report.skipped += 1
                report.note(why)
            }
        }
        if report.changed + report.current == 0 { return report }
        progress("正在生成副本")
        let out = temp.appendingPathComponent("result.tendies")
        if report.changed == 0 {
            try fm.copyItem(at: source, to: out)
        } else {
            try files.save(out)
            let check = try Archive(url: out, accessMode: .read)
            guard Set(check.map(\.path)) == Set(files.map.keys) else {
                throw RepairFailure.invalid("导出校验未通过。")
            }
        }
        try Task.checkCancellation()
        try fm.moveItem(at: out, to: destination)
        return report
    }
}

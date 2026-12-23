import SwiftUI
import Foundation

struct RepairRecord: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let original: String
    let report: RepairReport

    static var root: URL { URL.applicationSupportDirectory.appendingPathComponent("DepthLibrary", isDirectory: true) }
    var directory: URL { Self.root.appendingPathComponent(id.uuidString, isDirectory: true) }
    var output: URL {
        let base = (original as NSString).deletingPathExtension
        let safe = String(base.prefix(48)).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let suffix = report.changed == 0 ? "" : (safe.hasSuffix("-Depth") ? "-Aligned" : "-Depth")
        let filename = (safe.isEmpty ? "Wallpaper" : safe) + suffix + ".tendies"
        let saved = directory.appendingPathComponent(filename)
        if suffix == "-Aligned", !FileManager.default.fileExists(atPath: saved.path) {
            let previous = directory.appendingPathComponent(safe + "-Depth.tendies")
            if FileManager.default.fileExists(atPath: previous.path) { return previous }
        }
        return saved
    }
    var hasFile: Bool { report.changed + report.current > 0 }

    static func history() -> [RepairRecord] {
        let list = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return list.compactMap { dir -> RepairRecord? in
            guard let bytes = try? Data(contentsOf: dir.appendingPathComponent("report.json")),
                  let item = try? JSONDecoder().decode(RepairRecord.self, from: bytes),
                  item.id.uuidString == dir.lastPathComponent,
                  FileManager.default.fileExists(atPath: item.output.path) else { return nil }
            return item
        }.sorted { $0.date > $1.date }
    }

    static func perform(url: URL, folder: URL?, progress: @escaping @Sendable (String) -> Void) async throws -> RepairRecord {
        let fm = FileManager.default
        let name = url.lastPathComponent
        guard ImportSource.accepts(url) else {
            throw RepairFailure.invalid("请选择 .tendies 或 .zip 壁纸包。")
        }
        let local: URL
        if url.isFileURL {
            progress("正在读取壁纸副本")
            do {
                local = try ImportSource.copy(url, in: folder)
            } catch let error as CocoaError {
                throw RepairFailure.invalid("无法读取“\(name)”。\(error.localizedDescription) 请先将文件下载到“我的 iPhone”或“我的 iPad”，再从文件夹选择。")
            }
        } else {
            guard url.scheme == "https", url.host == "raw.githubusercontent.com" else {
                throw RepairFailure.invalid("壁纸库的下载地址无效。")
            }
            progress("正在下载原始壁纸")
            let (temp, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? fm.removeItem(at: temp)
                throw RepairFailure.invalid("下载失败，请稍后再试，或从“文件”导入。")
            }
            local = temp
        }
        defer { try? fm.removeItem(at: local) }
        try Task.checkCancellation()
        let staged = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staged) }
        let report = try DepthRepair.process(local, to: staged, progress: progress)
        let record = RepairRecord(id: UUID(), date: Date(), original: name, report: report)
        guard record.hasFile else { return record }
        try Task.checkCancellation()
        try fm.createDirectory(at: record.directory, withIntermediateDirectories: true)
        do {
            try fm.moveItem(at: staged, to: record.output)
            try JSONEncoder().encode(record).write(to: record.directory.appendingPathComponent("report.json"), options: .atomic)
            var directory = record.directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            return record
        } catch {
            try? fm.removeItem(at: record.directory)
            throw error
        }
    }
}

@MainActor
final class RepairStore: ObservableObject {
    @Published var records = RepairRecord.history()
    @Published var selected: RepairRecord?
    @Published var message: String?
    @Published var stage: String?
    private var job: Task<Void, Never>?
    private var activeID: UUID?

    func start(_ url: URL, folder: URL? = nil) {
        guard job == nil else {
            message = "正在处理上一份壁纸，请完成后再导入。"
            return
        }
        let id = UUID()
        activeID = id
        stage = "正在打开壁纸"
        selected = nil
        job = Task {
            defer { stage = nil; job = nil; activeID = nil }
            do {
                let record = try await RepairRecord.perform(url: url, folder: folder) { [weak self] phase in
                    Task { @MainActor in
                        if let self, self.activeID == id { self.stage = phase }
                    }
                }
                if record.hasFile { records.insert(record, at: 0) }
                selected = record
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
    func cancel() { job?.cancel() }
    func remove(_ item: RepairRecord) {
        do {
            try FileManager.default.removeItem(at: item.directory)
            records.removeAll { $0.id == item.id }
        } catch { message = error.localizedDescription }
    }
}

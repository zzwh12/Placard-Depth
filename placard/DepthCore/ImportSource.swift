import Foundation

enum ImportPanel: Identifiable, Equatable {
    case file, folder, contents(URL)

    var id: String {
        switch self {
        case .file: "file"
        case .folder: "folder"
        case .contents(let folder): folder.absoluteString
        }
    }
}

enum ImportSelection: Equatable {
    case file(URL, folder: URL? = nil)
    case folder(URL)
    case failure(String)
}

// UIKit may dismiss the picker itself. Accept either callback order and
// only show the next panel or the repair result after Files has closed.
struct ImportFlow {
    var panel: ImportPanel?
    private var pending: ImportSelection?
    private var waitingForDismissal = false

    mutating func open(_ next: ImportPanel) {
        waitingForDismissal = true
        panel = next
    }

    mutating func picked(_ selection: ImportSelection?) -> ImportSelection? {
        if let selection { pending = selection }
        panel = nil
        return waitingForDismissal ? nil : takeSelection()
    }

    mutating func dismissed() -> ImportSelection? {
        waitingForDismissal = false
        return takeSelection()
    }

    private mutating func takeSelection() -> ImportSelection? {
        defer { pending = nil }
        return pending
    }
}

enum ImportSource {
    static func accepts(_ url: URL) -> Bool {
        ["tendies", "zip"].contains(url.pathExtension.lowercased())
    }

    // Keep the security scope on the URL actually handed to us by Files.
    // A child of a picked folder does not carry a grant of its own.
    private static func read<T>(_ url: URL, grant: URL, body: @escaping (URL) throws -> T) throws -> T {
        let access = grant.startAccessingSecurityScopedResource()
        defer { if access { grant.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        var error: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { item in
            result = Result {
                try Task.checkCancellation()
                return try body(item)
            }
        }
        if let error { throw error }
        guard let result else { throw RepairFailure.invalid("无法读取所选项目。请先在“文件”中下载到本机，再重新选择。") }
        return try result.get()
    }

    // Return only immediate children. Do not keep the directory open while
    // the user browses the list or request access to nested folders.
    static func files(in folder: URL) async throws -> [URL] {
        try read(folder, grant: folder) { directory in
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            let items = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            )
            var files: [URL] = []
            for item in items where accepts(item) {
                try Task.checkCancellation()
                guard let info = try? item.resourceValues(forKeys: keys),
                      info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                files.append(folder.appendingPathComponent(item.lastPathComponent, isDirectory: false))
            }
            return files.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
        }
    }

    // Always return a private snapshot. Only this URL may be removed by the
    // caller. This also handles open-in-place URLs from other apps.
    static func copy(_ source: URL, in folder: URL? = nil) throws -> URL {
        guard source.isFileURL, accepts(source) else {
            throw RepairFailure.invalid("请选择 .tendies 或 .zip 壁纸包。")
        }
        if let folder, source.deletingLastPathComponent().standardizedFileURL.path != folder.standardizedFileURL.path {
            throw RepairFailure.invalid("请重新选择壁纸所在文件夹。")
        }
        return try read(source, grant: folder ?? source) { item in
            let info = try item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else {
                throw RepairFailure.invalid("请选取壁纸文件，文件夹和链接无法导入。")
            }
            if let size = info.fileSize { try PackageFiles.checkSize(size) }
            let fm = FileManager.default
            let local = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try fm.copyItem(at: item, to: local)
                try Task.checkCancellation()
                return local
            } catch {
                try? fm.removeItem(at: local)
                throw error
            }
        }
    }
}

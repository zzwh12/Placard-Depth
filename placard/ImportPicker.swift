import SwiftUI
import UIKit
import UniformTypeIdentifiers

// A provider can assign its own type to .tendies or expose it as an
// unclassified item. Validate the extension and archive after selection.
struct ImportPicker: UIViewControllerRepresentable {
    let directory: Bool
    let finish: (ImportSelection?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(directory: directory, finish: finish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker: UIDocumentPickerViewController
        if directory {
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        } else {
            let wallpaper = UTType(importedAs: "io.github.zzwh12.placard.tendies", conformingTo: .data)
            var types: [UTType] = [.item, .data, .zip, wallpaper]
            for type in UTType.types(tag: "tendies", tagClass: .filenameExtension, conformingTo: nil)
                where !types.contains(type) {
                types.append(type)
            }
            picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        }
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let directory: Bool
        private var finish: ((ImportSelection?) -> Void)?

        init(directory: Bool, finish: @escaping (ImportSelection?) -> Void) {
            self.directory = directory
            self.finish = finish
        }

        private func deliver(_ selection: ImportSelection?) {
            let callback = finish
            finish = nil
            callback?(selection)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first, url.isFileURL else {
                deliver(.failure("未收到所选项目。请把壁纸保存到本机，然后点“从文件夹选择”。"))
                return
            }
            deliver(directory ? .folder(url) : .file(url))
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            deliver(nil)
        }
    }
}

struct FolderContents: View {
    let folder: URL
    let finish: (ImportSelection?) -> Void
    @State private var files: [URL]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let error {
                    ContentUnavailableView("无法读取文件夹", systemImage: "folder.badge.questionmark",
                                           description: Text(error))
                } else if let files {
                    if files.isEmpty {
                        ContentUnavailableView("没有找到壁纸包", systemImage: "folder",
                                               description: Text("只列出当前文件夹中的 .tendies 和 .zip 文件。请返回并选择壁纸所在的文件夹。"))
                    } else {
                        List(files, id: \.self) { file in
                            Button { finish(.file(file, folder: folder)) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "doc.zipper").foregroundStyle(.teal)
                                    Text(file.lastPathComponent).font(.body).foregroundStyle(.primary)
                                        .lineLimit(3).truncationMode(.middle)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 8).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    ProgressView("正在读取文件夹")
                }
            }
            .navigationTitle("选择壁纸包").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { finish(nil) } }
            }
            .task(id: folder) {
                do {
                    files = try await ImportSource.files(in: folder)
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
        }
    }
}

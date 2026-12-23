import SwiftUI
import UIKit

@main
struct PlacardDepthApp: App {
    @StateObject private var store = RepairStore()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(store) }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: RepairStore
    @State private var imports = ImportFlow()
    @State private var tab = 0
    @State private var deleting: RepairRecord?

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                List {
                    Section {
                        ImportCard { imports.open($0) }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    Section("最近的副本") {
                        if store.records.isEmpty {
                            Label("处理后的壁纸会保存在这里", systemImage: "tray")
                                .foregroundStyle(.secondary).font(.subheadline).padding(.vertical, 10)
                        }
                        ForEach(store.records) { item in
                            Button { store.selected = item } label: {
                                HStack(spacing: 13) {
                                    Image(systemName: item.report.changed > 0 ? "square.3.layers.3d" : "checkmark.circle")
                                        .font(.title2).foregroundStyle(.teal)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.original).lineLimit(1).truncationMode(.middle)
                                            .font(.headline).foregroundStyle(.primary)
                                        Text(item.report.title + " · " + item.date.formatted(date: .numeric, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                                }.padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("移除", role: .destructive) { deleting = item }
                            }
                        }
                    }
                    Section {
                        DisclosureGroup("哪些壁纸可以修复？") {
                            Text("适用于已分开制作背景和主体的分层壁纸。单张照片、视频和空间场景无法通过修改配置生成前景。")
                            Text("只在本机生成副本，不写入系统墙纸库。景深按钮和实际遮挡效果取决于锁屏渲染。")
                        }
                        .font(.subheadline)
                    } footer: { Text("Placard Depth  ·  2.1.0 (5)") }
                }
                .navigationTitle("景深修复")
                .confirmationDialog("从本机移除这份副本？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                    titleVisibility: .visible, presenting: deleting) { item in
                    Button("移除副本", role: .destructive) { store.remove(item) }
                    Button("取消", role: .cancel) {}
                } message: { _ in Text("不会删除原始文件或已经导出的副本。") }
            }
            .tabItem { Label("修复", systemImage: "square.3.layers.3d") }.tag(0)
            NavigationStack { CatalogView() }
                .tabItem { Label("壁纸库", systemImage: "rectangle.grid.2x2") }.tag(1)
        }
        .tint(Color(red: 0.01, green: 0.55, blue: 0.53))
        .overlay {
            if let stage = store.stage {
                ZStack {
                    Color.black.opacity(0.22).ignoresSafeArea()
                    VStack(spacing: 18) {
                        ProgressView().controlSize(.large)
                        Text(stage).font(.headline)
                        Button("取消") { store.cancel() }
                    }
                    .padding(34).placardGlass(in: RoundedRectangle(cornerRadius: 28))
                }
            }
        }
        .sheet(item: $imports.panel, onDismiss: { processSelection(imports.dismissed()) }) { panel in
            switch panel {
            case .file: ImportPicker(directory: false, finish: didPick).ignoresSafeArea()
            case .folder: ImportPicker(directory: true, finish: didPick).ignoresSafeArea()
            case .contents(let folder): FolderContents(folder: folder, finish: didPick)
            }
        }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            tab = 0
            didPick(.file(url))
        }
        .sheet(item: $store.selected) { item in ResultSheet(item: item) }
        .alert("无法处理壁纸", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(store.message ?? "") }
    }

    private func didPick(_ selection: ImportSelection?) {
        processSelection(imports.picked(selection))
    }

    private func processSelection(_ selection: ImportSelection?) {
        guard let selection else { return }
        switch selection {
        case .file(let url, let folder): store.start(url, folder: folder)
        case .folder(let folder): imports.open(.contents(folder))
        case .failure(let message): store.message = message
        }
    }
}

private struct ImportCard: View {
    let open: (ImportPanel) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 26).fill(
                    LinearGradient(colors: [Color(red: 0.09, green: 0.19, blue: 0.31), Color(red: 0.16, green: 0.63, blue: 0.65)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
                VStack(spacing: -34) {
                    Text("9:41").font(.system(size: 76, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white).monospacedDigit()
                    Image(systemName: "mountain.2.fill").resizable().scaledToFit().frame(height: 103)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(red: 0.05, green: 0.23, blue: 0.29), .mint)
                        .accessibilityHidden(true)
                }.padding(.top, 20).accessibilityHidden(true)
            }
            .frame(height: 162).clipShape(.rect(cornerRadius: 24))
            Text("为分层壁纸找回景深").font(.title3.bold())
            Text("导入 .tendies 文件后自动检查图层，修复可识别的旧版配置。原文件保持不变。")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button { open(.file) } label: {
                Label("导入并修复", systemImage: "square.and.arrow.down")
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(Color.white)
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
            .tint(Color(red: 0, green: 0.40, blue: 0.40))
            Button { open(.folder) } label: {
                Label("从文件夹选择", systemImage: "folder")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
            }.buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)
            Text("点文件没反应？选择壁纸所在的文件夹，点“打开”，再回到这里选择壁纸包。")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 4)
    }
}

private struct ResultSheet: View {
    let item: RepairRecord
    @State private var exporting = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: item.hasFile ? "checkmark.circle.fill" : "info.circle.fill")
                            .font(.system(size: 46)).foregroundStyle(item.hasFile ? Color.teal : Color.orange)
                        Text(item.report.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text(item.original).foregroundStyle(.secondary).font(.footnote).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).padding(.vertical).listRowBackground(Color.clear)
                }
                Section("检测结果") {
                    LabeledContent("已修复", value: String(item.report.changed))
                    LabeledContent("原配置已就绪", value: String(item.report.current))
                    LabeledContent("已跳过", value: String(item.report.skipped))
                    ForEach(item.report.notes, id: \.self) { note in Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
                if item.hasFile {
                    Section {
                        Button { exporting = true } label: { Label("保存到“文件”", systemImage: "folder") }
                        ShareLink(item: item.output) { Label("分享壁纸包", systemImage: "square.and.arrow.up") }
                    } footer: {
                        Text("已保留本机副本。这里检查的是文件配置，实际景深效果需要在锁屏上确认。")
                    }
                }
            }
            .navigationTitle("处理结果").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $exporting) { ExportPicker(url: item.output).ignoresSafeArea() }
        }
    }
}

private struct ExportPicker: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
}

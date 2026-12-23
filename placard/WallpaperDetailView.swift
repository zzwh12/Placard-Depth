import SwiftUI

struct CatalogView: View {
    @State private var collection = WallpaperCollection.caPlayground
    @State private var results: [Wallpaper] = []
    @State private var search = ""
    @State private var loading = true
    @State private var failed = false
    private var filtered: [Wallpaper] {
        if search.isEmpty { return results }
        return results.filter { $0.name.localizedCaseInsensitiveContains(search) || ($0.authors ?? "").localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        VStack(spacing: 4) {
            Picker("来源", selection: $collection) {
                ForEach(WallpaperCollection.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal)
            ScrollView {
                if loading { WallpaperLoadingGrid() }
                else if failed {
                    ContentUnavailableView {
                        Label("暂时无法载入壁纸库", systemImage: "wifi.exclamationmark")
                    } description: { Text("本地文件仍可离线修复。") }
                    actions: { Button("重试") { Task { await load(refresh: true) } } }
                } else if filtered.isEmpty { ContentUnavailableView.search(text: search) }
                else { WallpaperGrid(wallpapers: filtered) }
            }
            .refreshable { await load(refresh: true) }
        }
        .navigationTitle("壁纸库")
        .searchable(text: $search, prompt: "搜索名称或作者")
        .task(id: collection) { await load(refresh: false) }
    }
    @MainActor
    private func load(refresh: Bool) async {
        let target = collection
        loading = true
        failed = false
        do {
            let items = try await WallpaperCatalog.live.fetch(target, refresh ? .refresh : .cached)
            guard target == collection && !Task.isCancelled else { return }
            results = Array(items.reversed())
        } catch {
            guard target == collection && !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}

struct WallpaperDetailView: View {
    let wallpaper: Wallpaper
    let showsAuthor: Bool
    let transitionNamespace: Namespace.ID
    @EnvironmentObject private var store: RepairStore
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                RemoteWallpaperPreview(url: wallpaper.previewURL, aspectRatio: 0.51, playback: .animated)
                    .frame(maxWidth: 260).clipShape(.rect(cornerRadius: 26))
                Text(wallpaper.name).font(.title2.bold()).multilineTextAlignment(.center)
                if showsAuthor, let author = wallpaper.authors { Text(author).foregroundStyle(.secondary) }
                if let desc = wallpaper.description, !desc.isEmpty { Text(desc).font(.subheadline).multilineTextAlignment(.center) }
            }.padding()
        }
        .navigationTitle("预览").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button { store.start(wallpaper.downloadURL) } label: {
                Label("下载并修复", systemImage: "arrow.down.circle")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 5)
            }.buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
                .padding().background(.bar)
        }
        .navigationTransition(.zoom(sourceID: wallpaper.id, in: transitionNamespace))
    }
}

import SwiftUI

struct CatalogView: View {
    @State private var collection = WallpaperCollection.caPlayground
    @State private var search = ""
    @State private var selectedWallpaper: Wallpaper?
    @Namespace private var transitionNamespace

    var body: some View {
        VStack(spacing: 4) {
            Picker("来源", selection: $collection) {
                ForEach(WallpaperCollection.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal)
            CatalogPage(collection: collection, search: search, transitionNamespace: transitionNamespace,
                        selectedWallpaper: $selectedWallpaper)
                .id(collection)
        }
        .navigationTitle("壁纸库")
        .searchable(text: $search, prompt: "搜索名称或作者")
        .navigationDestination(item: $selectedWallpaper) { wallpaper in
            WallpaperDetailView(wallpaper: wallpaper, showsAuthor: wallpaper.authors != nil,
                                transitionNamespace: transitionNamespace)
        }
    }
}

private struct CatalogPage: View {
    let collection: WallpaperCollection
    let search: String
    let transitionNamespace: Namespace.ID
    @Binding var selectedWallpaper: Wallpaper?
    @State private var visibleID: Wallpaper.ID?
    @State private var results: [Wallpaper]?
    @State private var failed = false
    @State private var refreshFailed = false
    @State private var requestID: UUID?

    var body: some View {
        ScrollView {
            if let results {
                let filtered = search.isEmpty ? results : results.filter {
                    $0.name.localizedCaseInsensitiveContains(search) ||
                    ($0.authors ?? "").localizedCaseInsensitiveContains(search)
                }
                if filtered.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    WallpaperGrid(wallpapers: filtered, transitionNamespace: transitionNamespace,
                                  selectedWallpaper: $selectedWallpaper)
                }
            } else if failed {
                ContentUnavailableView {
                    Label("暂时无法载入壁纸库", systemImage: "wifi.exclamationmark")
                } description: { Text("本地文件仍可离线修复。") }
                actions: { Button("重试") { Task { await load(refresh: true) } } }
            } else {
                WallpaperLoadingGrid()
            }
        }
        .scrollPosition(id: $visibleID)
        .refreshable { await load(refresh: true) }
        .task {
            // This task runs again when popping a preview. Replacing the grid
            // with six placeholders would clamp its offset back to the top.
            if results == nil { await load(refresh: false) }
        }
        .alert("刷新失败，已保留当前列表", isPresented: $refreshFailed) {
            Button("好", role: .cancel) {}
        }
    }

    @MainActor
    private func load(refresh: Bool) async {
        let id = UUID()
        requestID = id
        failed = false
        do {
            let items = try await WallpaperCatalog.live.fetch(collection, refresh ? .refresh : .cached)
            guard requestID == id && !Task.isCancelled else { return }
            results = Array(items.reversed())
        } catch {
            guard requestID == id && !Task.isCancelled else { return }
            if results == nil { failed = true } else { refreshFailed = true }
        }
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
            }.accessibilityIdentifier("catalog.download")
                .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
                .padding().background(.bar)
        }
        .navigationTransition(.zoom(sourceID: wallpaper.id, in: transitionNamespace))
    }
}

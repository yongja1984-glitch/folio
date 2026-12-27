import SwiftUI

struct FolderRoute: Hashable {
    var location: String
    var path: String
    var name: String
}

struct FilesView: View {
    @EnvironmentObject private var library: Library

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(library.locations) { location in
                        row(location)
                            .swipeActions(edge: .trailing) {
                                if !location.isApp {
                                    Button("연결 해제", role: .destructive) {
                                        library.disconnect(location)
                                    }
                                }
                            }
                    }
                } footer: {
                    Text("‘파일’ 앱의 나의 iPhone(iPad) › Folio 폴더에 HTML을 넣으면 여기에 바로 보입니다. 연결을 해제해도 원본 파일은 그대로 남습니다.")
                }
            }
            .navigationTitle("파일")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AddMenu {
                        Image(systemName: "plus")
                            .accessibilityLabel("추가")
                    }
                }
            }
            .navigationDestination(for: FolderRoute.self) { route in
                FolderView(route: route)
            }
        }
    }

    @ViewBuilder
    private func row(_ location: Location) -> some View {
        if location.url != nil {
            NavigationLink(value: FolderRoute(location: location.id, path: "", name: location.name)) {
                Label {
                    Text(location.name)
                        .padding(.vertical, 6)
                } icon: {
                    Image(systemName: location.isApp ? "books.vertical" : "folder")
                }
            }
        } else {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(location.name)
                    Text("연결할 수 없음")
                        .font(.caption)
                }
                .padding(.vertical, 4)
            } icon: {
                Image(systemName: "folder.badge.questionmark")
            }
            .foregroundStyle(Color.secondary)
        }
    }
}

struct FolderView: View {
    @EnvironmentObject private var library: Library
    let route: FolderRoute

    @AppStorage("folderShowsList") private var showsList = false
    @AppStorage("folderSortsByName") private var sortsByName = false
    @State private var items: [FileItem] = []
    @State private var isLoading = true
    @State private var failure: String?

    private var folders: [FileItem] {
        items.filter { $0.isFolder }
            .sorted { $0.ref.name.localizedStandardCompare($1.ref.name) == .orderedAscending }
    }

    private var files: [FileItem] {
        let all = items.filter { !$0.isFolder }
        if sortsByName {
            return all.sorted { $0.ref.name.localizedStandardCompare($1.ref.name) == .orderedAscending }
        }
        return all.sorted { $0.modified > $1.modified }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !folders.isEmpty { folderList }
                if !files.isEmpty {
                    if showsList { fileList } else { fileGrid }
                }
            }
            .padding(20)
        }
        .overlay { status }
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { optionsMenu }
        }
        .task(id: library.filesVersion) { await refresh() }
        .refreshable { await refresh() }
    }

    private var folderList: some View {
        VStack(spacing: 0) {
            ForEach(folders) { folder in
                NavigationLink(
                    value: FolderRoute(location: route.location, path: folder.ref.path, name: folder.ref.name)
                ) {
                    HStack(spacing: 14) {
                        Image(systemName: "folder")
                            .frame(width: 26)
                        Text(folder.ref.name)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
                    .padding(.leading, 40)
            }
        }
    }

    private var fileGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 22, alignment: .top)],
            alignment: .leading,
            spacing: 26
        ) {
            ForEach(files) { file in
                BookCell(ref: file.ref, needsDownload: file.needsDownload)
            }
        }
    }

    private var fileList: some View {
        LazyVStack(spacing: 0) {
            ForEach(files) { file in
                FileRow(item: file)
                Divider()
                    .padding(.leading, 56)
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            Picker("보기", selection: $showsList) {
                Label("표지로 보기", systemImage: "square.grid.2x2").tag(false)
                Label("목록으로 보기", systemImage: "list.bullet").tag(true)
            }
            Picker("정렬", selection: $sortsByName) {
                Text("최근 수정순").tag(false)
                Text("이름순").tag(true)
            }
        } label: {
            Image(systemName: "ellipsis")
                .accessibilityLabel("보기 방식")
        }
    }

    @ViewBuilder
    private var status: some View {
        if isLoading && items.isEmpty {
            ProgressView()
        } else if let failure {
            ContentUnavailableView(
                "폴더를 열 수 없습니다", systemImage: "folder.badge.questionmark", description: Text(failure))
        } else if items.isEmpty {
            ContentUnavailableView(
                "HTML 파일이 없습니다", systemImage: "book.closed",
                description: Text("이 폴더에 HTML 파일을 넣으면 표지로 표시됩니다."))
        }
    }

    private func refresh() async {
        guard let root = library.location(route.location)?.url else {
            failure = "저장 위치와 연결이 끊겼습니다."
            isLoading = false
            return
        }
        let location = route.location
        let path = route.path
        let result = await Task.detached { () -> Result<[FileItem], Error> in
            Result { try FileScanner.list(root: root, location: location, path: path) }
        }.value
        switch result {
        case .success(let loaded):
            items = loaded
            failure = nil
        case .failure(let error):
            items = []
            failure = error.localizedDescription
        }
        isLoading = false
    }
}

struct SearchView: View {
    @EnvironmentObject private var library: Library
    @State private var query = ""
    @State private var index: [FileItem] = []
    @State private var isIndexing = false

    private var results: [FileItem] {
        let words = query.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return index.filter { item in
            let text = item.ref.path + " " + library.title(for: item.ref)
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    var body: some View {
        NavigationStack {
            List(results) { item in
                FileRow(item: item, showsLocation: true)
            }
            .listStyle(.plain)
            .overlay { status }
            .navigationTitle("검색")
            .searchable(
                text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "파일 이름, 제목, 폴더"
            )
            .task(id: library.filesVersion) { await buildIndex() }
        }
    }

    @ViewBuilder
    private var status: some View {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            ContentUnavailableView(
                isIndexing ? "파일을 찾아보는 중" : "HTML \(index.count)개",
                systemImage: "magnifyingglass",
                description: Text("연결한 모든 폴더에서 한 번에 찾습니다."))
        } else if results.isEmpty {
            if isIndexing {
                ProgressView()
            } else {
                ContentUnavailableView.search(text: query)
            }
        }
    }

    private func buildIndex() async {
        isIndexing = true
        var all: [FileItem] = []
        for location in library.locations {
            guard let root = location.url else { continue }
            let id = location.id
            let work = Task.detached { FileScanner.walk(root: root, location: id) }
            let found = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            if Task.isCancelled { return }
            all.append(contentsOf: found)
            index = all.sorted { $0.modified > $1.modified }
        }
        isIndexing = false
    }
}

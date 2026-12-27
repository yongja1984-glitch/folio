import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var library: Library
    @State private var added: [FileItem] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    if let latest = library.recents.first {
                        ContinueCard(record: latest)
                            .padding(.horizontal, 20)
                    }
                    shelf("최근 본 파일", refs: library.recents.dropFirst().prefix(12).map { $0.ref })
                    shelf("즐겨찾기", refs: library.favorites.map { $0.ref })
                    shelf("새로 들어온 파일", refs: added.map { $0.ref })
                    addButton
                        .padding(.horizontal, 20)
                }
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .navigationTitle("홈")
            .task(id: library.filesVersion) { await refresh() }
            .refreshable { await refresh() }
        }
    }

    @ViewBuilder
    private func shelf(_ title: String, refs: [FileRef]) -> some View {
        if !refs.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.title2.bold())
                    .padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(refs) { ref in
                            BookCell(ref: ref)
                                .frame(width: 128)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private var addButton: some View {
        AddMenu {
            Label("폴더 연결 · 파일 가져오기", systemImage: "plus")
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
        }
    }

    /// 앱 전용 폴더에 새로 들어왔지만 아직 열지 않은 파일
    private func refresh() async {
        let root = Library.documents
        let items = await Task.detached {
            FileScanner.walk(root: root, location: Location.appID, limit: 500)
        }.value
        added = Array(
            items
                .filter { library.records[$0.ref.id]?.openedAt == nil }
                .sorted { $0.modified > $1.modified }
                .prefix(12))
    }
}

struct ContinueCard: View {
    @EnvironmentObject private var library: Library
    let record: Record

    var body: some View {
        Button {
            library.open(record.ref)
        } label: {
            HStack(alignment: .center, spacing: 18) {
                CoverView(ref: record.ref)
                    .frame(width: 96, height: 128)
                VStack(alignment: .leading, spacing: 6) {
                    Text("이어 보기")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                    Text(library.title(for: record.ref))
                        .font(.title3.bold())
                        .foregroundStyle(Color.primary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .background(
                Color(uiColor: .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .fileMenu(record.ref)
    }

    private var detail: String {
        [Format.progress(record.progress), Format.when(record.openedAt)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

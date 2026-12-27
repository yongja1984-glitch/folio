import SwiftUI

@main
struct FolioApp: App {
    @StateObject private var library = Library()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .onOpenURL { url in
                    library.openExternal(url)
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var library: Library

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("홈", systemImage: "book.fill") }
            FilesView()
                .tabItem { Label("파일", systemImage: "folder.fill") }
            SearchView()
                .tabItem { Label("검색", systemImage: "magnifyingglass") }
        }
        .tint(Color.primary)
        .fullScreenCover(item: $library.current) { ref in
            ViewerScreen(ref: ref)
                .id(ref.id)
                .environmentObject(library)
        }
        .alert("알림", isPresented: messageShown) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(library.message ?? "")
        }
    }

    private var messageShown: Binding<Bool> {
        Binding(
            get: { library.message != nil },
            set: { shown in
                if !shown { library.message = nil }
            }
        )
    }
}

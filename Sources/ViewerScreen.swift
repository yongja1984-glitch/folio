import SwiftUI

struct ViewerScreen: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var heightClass
    @StateObject private var page = PageModel()
    @State private var showsBar = true
    @State private var hasStarted = false

    let ref: FileRef

    var body: some View {
        VStack(spacing: 0) {
            if showsBar { topBar }
            WebViewContainer(webView: page.webView)
                .ignoresSafeArea(edges: showsBar ? [.bottom, .horizontal] : .all)
                .overlay { status }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            if !showsBar { restoreButton }
        }
        .statusBarHidden(!showsBar)
        .persistentSystemOverlays(showsBar ? .automatic : .hidden)
        .sheet(item: $page.shareItem) { item in
            ShareSheet(url: item.url)
        }
        .alert("알림", isPresented: noticeShown) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(page.notice ?? "")
        }
        .task { await start() }
        .onAppear { showsBar = heightClass != .compact }
        .onChange(of: heightClass) { _, value in
            // 아이폰을 가로로 돌리면 자동으로 전체화면이 됩니다.
            withAnimation(.easeInOut(duration: 0.2)) { showsBar = value != .compact }
        }
        .onChange(of: showsBar) { _, visible in
            UIApplication.shared.isIdleTimerDisabled = !visible
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { savePosition() }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private var noticeShown: Binding<Bool> {
        Binding(
            get: { page.notice != nil },
            set: { shown in
                if !shown { page.notice = nil }
            }
        )
    }

    // MARK: - 위쪽 막대

    private var topBar: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(library.title(for: ref))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let progress = Format.progress(page.scrollProgress) {
                    Text(progress)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.horizontal, 104)

            HStack(spacing: 8) {
                Button {
                    close()
                } label: {
                    CircleIcon(name: "xmark")
                }
                .accessibilityLabel("닫기")

                if page.canGoBack {
                    Button {
                        page.webView.goBack()
                    } label: {
                        CircleIcon(name: "chevron.backward")
                    }
                    .accessibilityLabel("이전 화면")
                }

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showsBar = false }
                } label: {
                    CircleIcon(name: "arrow.up.left.and.arrow.down.right")
                }
                .accessibilityLabel("전체화면")

                moreMenu
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private var moreMenu: some View {
        Menu {
            Button {
                library.toggleFavorite(ref)
            } label: {
                if library.record(ref).favorite {
                    Label("즐겨찾기 해제", systemImage: "star.slash")
                } else {
                    Label("즐겨찾기", systemImage: "star")
                }
            }
            Button {
                page.find()
            } label: {
                Label("화면에서 찾기", systemImage: "magnifyingglass")
            }
            Button {
                page.reload()
            } label: {
                Label("새로고침", systemImage: "arrow.clockwise")
            }
            Picker("화면 맞춤", selection: fitSelection) {
                ForEach(FitMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.menu)
            Divider()
            Button {
                if let url = library.url(for: ref) { page.shareItem = ShareItem(url: url) }
            } label: {
                Label("HTML 공유", systemImage: "square.and.arrow.up")
            }
            Button {
                page.exportPDF(name: ref.baseName)
            } label: {
                Label("PDF로 내보내기", systemImage: "doc.richtext")
            }
        } label: {
            CircleIcon(name: "ellipsis")
        }
        .accessibilityLabel("더 보기")
    }

    private var fitSelection: Binding<FitMode> {
        Binding(
            get: { library.record(ref).fit },
            set: { mode in
                library.update(ref) { $0.fit = mode }
                page.changeFit(mode)
            }
        )
    }

    private var restoreButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showsBar = true }
        } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .padding(12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(0.6)
        .accessibilityLabel("전체화면 끝내기")
    }

    @ViewBuilder
    private var status: some View {
        if let failure = page.failure {
            ContentUnavailableView {
                Label("열 수 없습니다", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure)
            } actions: {
                Button("다시 시도") {
                    page.failure = nil
                    Task { await load() }
                }
            }
            .background(Color(uiColor: .systemBackground))
        } else if page.isLoading {
            ProgressView()
        }
    }

    // MARK: - 동작

    private func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        let library = self.library
        let ref = self.ref
        page.onReady = { title, image in
            library.update(ref) { $0.title = title }
            if let image {
                CoverStore.save(image, for: ref)
                library.coverChanged()
            }
        }
        await load()
        // 창이 뜨는 동안 홈 목록이 움직이지 않도록 연 시각은 나중에 기록합니다.
        library.update(ref) { $0.openedAt = Date() }
    }

    private func load() async {
        guard let root = library.location(ref.location)?.url, let url = library.url(for: ref) else {
            page.failure = "저장 위치와 연결이 끊겼습니다."
            return
        }
        let isExternal = ref.location != Location.appID
        let result = await Task.detached { () -> Result<FilePreparer.Prepared, Error> in
            Result { try FilePreparer.prepare(url: url, root: root, isExternal: isExternal) }
        }.value
        switch result {
        case .success(let prepared):
            let record = library.record(ref)
            page.open(prepared, fit: record.fit, resumeAt: record.progress)
        case .failure(let error):
            page.failure = error.localizedDescription
        }
    }

    private func savePosition() {
        // 아직 덜 열렸거나 링크를 따라 다른 화면으로 갔을 때는 기록하지 않습니다.
        guard page.isReady, page.failure == nil, !page.canGoBack else { return }
        let progress = page.scrollProgress
        library.update(ref) { $0.progress = progress }
    }

    private func close() {
        savePosition()
        dismiss()
    }
}

struct CircleIcon: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.primary)
            .frame(width: 34, height: 34)
            .background(Color(uiColor: .secondarySystemBackground), in: Circle())
            .contentShape(Circle())
    }
}

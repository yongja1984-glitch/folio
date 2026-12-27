import SwiftUI

enum Format {
    static func when(_ date: Date?) -> String {
        guard let date, date != .distantPast else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "오늘" }
        if calendar.isDateInYesterday(date) { return "어제" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        let sameYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        formatter.dateFormat = sameYear ? "M월 d일" : "yyyy년 M월 d일"
        return formatter.string(from: date)
    }

    static func progress(_ value: Double?) -> String? {
        guard let value else { return nil }
        return "\(Int((value * 100).rounded()))%"
    }
}

/// 서가에 놓인 책 한 권
struct BookCell: View {
    @EnvironmentObject private var library: Library
    let ref: FileRef
    var needsDownload: Bool = false

    var body: some View {
        Button {
            library.open(ref)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                CoverView(ref: ref)
                Text(library.title(for: ref))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 4) {
                    Text(caption)
                    Spacer(minLength: 0)
                    if library.records[ref.id]?.favorite == true {
                        Image(systemName: "star.fill")
                    }
                    if needsDownload {
                        Image(systemName: "icloud.and.arrow.down")
                    }
                }
                .font(.caption)
                .foregroundStyle(Color.secondary)
            }
        }
        .buttonStyle(PressStyle())
        .fileMenu(ref)
    }

    private var caption: String {
        let record = library.record(ref)
        guard record.openedAt != nil else { return "새 파일" }
        return Format.progress(record.progress) ?? Format.when(record.openedAt)
    }
}

struct FileRow: View {
    @EnvironmentObject private var library: Library
    let item: FileItem
    var showsLocation: Bool = false

    var body: some View {
        Button {
            library.open(item.ref)
        } label: {
            HStack(spacing: 14) {
                CoverView(ref: item.ref)
                    .frame(width: 42, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(library.title(for: item.ref))
                        .font(.body)
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if item.needsDownload {
                    Image(systemName: "icloud.and.arrow.down")
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fileMenu(item.ref)
    }

    private var detail: String {
        var parts: [String] = []
        if showsLocation {
            let folder = (item.ref.path as NSString).deletingLastPathComponent
            let place = library.location(item.ref.location)?.name ?? ""
            parts.append(folder.isEmpty ? place : place + " / " + folder)
        }
        let date = Format.when(item.modified)
        if !date.isEmpty { parts.append(date) }
        return parts.joined(separator: " · ")
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// 길게 눌렀을 때 나오는 메뉴
private struct FileMenu: ViewModifier {
    @EnvironmentObject private var library: Library
    let ref: FileRef
    @State private var confirmsDelete = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button {
                    library.toggleFavorite(ref)
                } label: {
                    if library.record(ref).favorite {
                        Label("즐겨찾기 해제", systemImage: "star.slash")
                    } else {
                        Label("즐겨찾기", systemImage: "star")
                    }
                }
                if let url = library.url(for: ref) {
                    ShareLink(item: url) {
                        Label("공유", systemImage: "square.and.arrow.up")
                    }
                }
                if library.record(ref).openedAt != nil {
                    Button {
                        library.removeFromRecents(ref)
                    } label: {
                        Label("최근 목록에서 제거", systemImage: "clock.badge.xmark")
                    }
                }
                if ref.location == Location.appID {
                    Button(role: .destructive) {
                        confirmsDelete = true
                    } label: {
                        Label("삭제", systemImage: "trash")
                    }
                }
            }
            .alert("파일을 삭제할까요?", isPresented: $confirmsDelete) {
                Button("삭제", role: .destructive) { library.delete(ref) }
                Button("취소", role: .cancel) {}
            } message: {
                Text("‘\(ref.name)’ 파일이 Folio 폴더에서 완전히 삭제됩니다.")
            }
    }
}

extension View {
    func fileMenu(_ ref: FileRef) -> some View {
        modifier(FileMenu(ref: ref))
    }
}

/// 폴더 연결과 파일 가져오기를 한 버튼에 모았습니다.
struct AddMenu<MenuLabel: View>: View {
    @EnvironmentObject private var library: Library
    @State private var picksFolder = false
    @State private var picksFiles = false
    @ViewBuilder var label: () -> MenuLabel

    var body: some View {
        Menu {
            Button {
                picksFolder = true
            } label: {
                Label("폴더 연결", systemImage: "folder.badge.plus")
            }
            Button {
                picksFiles = true
            } label: {
                Label("HTML 파일 가져오기", systemImage: "doc.badge.plus")
            }
        } label: {
            label()
        }
        .sheet(isPresented: $picksFolder) {
            DocumentPicker(kind: .folder) { urls in
                if let url = urls.first { library.connectFolder(url) }
            }
            .ignoresSafeArea()
        }
        .background {
            // 한 화면에 시트를 두 개 붙이면 하나만 동작하므로 분리합니다.
            Color.clear
                .sheet(isPresented: $picksFiles) {
                    DocumentPicker(kind: .files) { urls in
                        library.importFiles(urls)
                    }
                    .ignoresSafeArea()
                }
        }
    }
}

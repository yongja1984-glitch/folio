import Foundation

/// 파일 하나를 가리키는 값. 절대 경로는 앱을 다시 설치하면 바뀌므로
/// "저장 위치 + 그 안의 상대 경로"로 기억합니다.
struct FileRef: Codable, Hashable, Identifiable {
    var location: String
    var path: String

    var id: String { location + "|" + path }
    var name: String { (path as NSString).lastPathComponent }
    var baseName: String { (name as NSString).deletingPathExtension }
}

enum FitMode: String, Codable, CaseIterable, Identifiable {
    case auto
    case original
    case desktop

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "자동 맞춤"
        case .original: return "원본 그대로"
        case .desktop: return "PC 화면"
        }
    }
}

struct Record: Codable, Hashable {
    var ref: FileRef
    var title: String?
    var openedAt: Date?
    var progress: Double?
    var favorite: Bool = false
    var fit: FitMode = .auto
}

struct Location: Identifiable, Hashable {
    var id: String
    var name: String
    var url: URL?

    static let appID = "app"
    var isApp: Bool { id == Location.appID }
}

struct SavedLocation: Codable {
    var id: String
    var name: String
    var bookmark: Data
}

struct FileItem: Identifiable, Hashable {
    var ref: FileRef
    var isFolder: Bool
    var modified: Date
    var needsDownload: Bool

    var id: String { ref.id }
}

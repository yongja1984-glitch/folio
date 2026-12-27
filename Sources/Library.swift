import SwiftUI

@MainActor
final class Library: ObservableObject {
    @Published private(set) var locations: [Location] = []
    @Published private(set) var records: [String: Record] = [:]
    @Published private(set) var coverVersion = 0
    @Published private(set) var filesVersion = 0
    @Published var current: FileRef?
    @Published var message: String?

    private var saved: [SavedLocation] = []
    private let defaults = UserDefaults.standard
    private let recordsKey = "records.v1"
    private let locationsKey = "locations.v1"

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    init() {
        if let data = defaults.data(forKey: recordsKey),
            let decoded = try? JSONDecoder().decode([String: Record].self, from: data)
        {
            records = decoded
        }
        if let data = defaults.data(forKey: locationsKey),
            let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data)
        {
            saved = decoded
        }
        installGuideIfNeeded()
        locations = [
            Location(id: Location.appID, name: "Folio 폴더", url: Library.documents)
        ] + saved.map { Location(id: $0.id, name: $0.name, url: nil) }
        reconnect()
    }

    // MARK: - 저장 위치

    /// 기억해 둔 폴더 권한을 되살립니다.
    private func reconnect() {
        let pending = saved
        guard !pending.isEmpty else { return }
        Task {
            for entry in pending {
                let resolved = await Task.detached { () -> (url: URL, stale: Bool)? in
                    var stale = false
                    guard
                        let url = try? URL(
                            resolvingBookmarkData: entry.bookmark, options: [], relativeTo: nil,
                            bookmarkDataIsStale: &stale)
                    else { return nil }
                    guard url.startAccessingSecurityScopedResource() else { return nil }
                    return (url, stale)
                }.value

                guard let resolved else { continue }
                if let index = locations.firstIndex(where: { $0.id == entry.id }) {
                    locations[index].url = resolved.url
                }
                if resolved.stale,
                    let fresh = try? resolved.url.bookmarkData(
                        options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
                    let index = saved.firstIndex(where: { $0.id == entry.id })
                {
                    saved[index].bookmark = fresh
                    saveLocations()
                }
            }
            filesVersion += 1
        }
    }

    func connectFolder(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            message = "이 폴더에 접근할 수 없습니다. 다른 폴더를 선택해 주세요."
            return
        }
        if locations.contains(where: { $0.url?.standardizedFileURL == url.standardizedFileURL }) {
            url.stopAccessingSecurityScopedResource()
            message = "이미 연결된 폴더입니다."
            return
        }
        do {
            let bookmark = try url.bookmarkData(
                options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let entry = SavedLocation(id: UUID().uuidString, name: url.lastPathComponent, bookmark: bookmark)
            saved.append(entry)
            saveLocations()
            locations.append(Location(id: entry.id, name: entry.name, url: url))
            filesVersion += 1
        } catch {
            url.stopAccessingSecurityScopedResource()
            message = "폴더를 기억하지 못했습니다.\n\(error.localizedDescription)"
        }
    }

    func disconnect(_ location: Location) {
        guard !location.isApp else { return }
        location.url?.stopAccessingSecurityScopedResource()
        locations.removeAll { $0.id == location.id }
        saved.removeAll { $0.id == location.id }
        for key in records.keys.filter({ records[$0]?.ref.location == location.id }) {
            records[key] = nil
        }
        saveLocations()
        saveRecords()
        filesVersion += 1
    }

    func location(_ id: String) -> Location? {
        locations.first { $0.id == id }
    }

    func url(for ref: FileRef) -> URL? {
        location(ref.location)?.url?.appendingPathComponent(ref.path)
    }

    // MARK: - 파일 열기·가져오기

    func open(_ ref: FileRef) {
        guard location(ref.location)?.url != nil else {
            message = "저장 위치에 연결되지 않았습니다. 파일 탭에서 폴더를 다시 연결해 주세요."
            return
        }
        current = ref
    }

    /// 메일·에어드롭·"파일" 앱에서 넘어온 HTML
    func openExternal(_ url: URL) {
        guard url.isFileURL else { return }
        if let known = knownRef(for: url) {
            open(known)
        } else if let ref = importFile(url) {
            open(ref)
        }
    }

    func importFiles(_ urls: [URL]) {
        let refs = urls.compactMap { importFile($0) }
        if refs.count == 1 { open(refs[0]) }
    }

    private func knownRef(for url: URL) -> FileRef? {
        let target = url.resolvingSymlinksInPath().path
        for location in locations {
            guard let root = location.url?.resolvingSymlinksInPath().path else { continue }
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if target.hasPrefix(prefix) {
                return FileRef(location: location.id, path: String(target.dropFirst(prefix.count)))
            }
        }
        return nil
    }

    private func importFile(_ url: URL) -> FileRef? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try FilePreparer.coordinatedRead(url)
            let name = url.lastPathComponent
            let existing = Library.documents.appendingPathComponent(name)
            if let old = try? Data(contentsOf: existing), old == data {
                return FileRef(location: Location.appID, path: name)
            }
            let target = FileScanner.freeURL(for: name, in: Library.documents)
            try data.write(to: target, options: .atomic)
            filesVersion += 1
            return FileRef(location: Location.appID, path: target.lastPathComponent)
        } catch {
            message = "파일을 가져오지 못했습니다.\n\(error.localizedDescription)"
            return nil
        }
    }

    func delete(_ ref: FileRef) {
        guard ref.location == Location.appID, let url = url(for: ref) else { return }
        do {
            try FileManager.default.removeItem(at: url)
            records[ref.id] = nil
            CoverStore.remove(ref)
            saveRecords()
            filesVersion += 1
        } catch {
            message = "삭제하지 못했습니다.\n\(error.localizedDescription)"
        }
    }

    // MARK: - 읽기 기록

    var recents: [Record] {
        records.values
            .filter { $0.openedAt != nil }
            .sorted { ($0.openedAt ?? .distantPast) > ($1.openedAt ?? .distantPast) }
    }

    var favorites: [Record] {
        records.values
            .filter { $0.favorite }
            .sorted { title(for: $0.ref).localizedStandardCompare(title(for: $1.ref)) == .orderedAscending }
    }

    func record(_ ref: FileRef) -> Record {
        records[ref.id] ?? Record(ref: ref)
    }

    func title(for ref: FileRef) -> String {
        if let title = records[ref.id]?.title, !title.isEmpty { return title }
        return ref.baseName
    }

    func update(_ ref: FileRef, _ change: (inout Record) -> Void) {
        var value = record(ref)
        change(&value)
        guard records[ref.id] != value else { return }
        records[ref.id] = value
        saveRecords()
    }

    func toggleFavorite(_ ref: FileRef) {
        update(ref) { $0.favorite.toggle() }
    }

    func removeFromRecents(_ ref: FileRef) {
        update(ref) { $0.openedAt = nil }
    }

    func coverChanged() {
        coverVersion += 1
    }

    private func saveRecords() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: recordsKey) }
    }

    private func saveLocations() {
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: locationsKey) }
    }

    private func installGuideIfNeeded() {
        guard !defaults.bool(forKey: "guideInstalled"),
            let source = Bundle.main.url(forResource: "guide", withExtension: "html")
        else { return }
        let target = Library.documents.appendingPathComponent("Folio 시작하기.html")
        try? FileManager.default.copyItem(at: source, to: target)
        defaults.set(true, forKey: "guideInstalled")
    }
}

import Foundation

enum FileScanner {
    static let htmlExtensions: Set<String> = ["html", "htm", "xhtml"]

    static func isHTML(_ name: String) -> Bool {
        htmlExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// 폴더 한 단계의 하위 폴더와 HTML 파일만 돌려줍니다.
    static func list(root: URL, location: String, path: String) throws -> [FileItem] {
        let folder = path.isEmpty ? root : root.appendingPathComponent(path, isDirectory: true)
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .contentModificationDateKey, .fileSizeKey, .fileAllocatedSizeKey,
        ]

        var urls: [URL] = []
        var innerError: Error?
        let read: (URL) -> Void = { target in
            do {
                urls = try FileManager.default.contentsOfDirectory(
                    at: target, includingPropertiesForKeys: keys, options: [])
            } catch {
                innerError = error
            }
        }

        if location == Location.appID {
            read(folder)
        } else {
            // iCloud·OneDrive 같은 외부 저장소는 조정자를 거쳐야 최신 목록이 보입니다.
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(
                readingItemAt: folder, options: [], error: &coordinationError, byAccessor: read)
            if let coordinationError { throw coordinationError }
        }
        if let innerError { throw innerError }

        var items: [FileItem] = []
        for url in urls {
            var name = url.lastPathComponent
            var placeholder = false
            if name.hasPrefix(".") {
                // 아직 내려받지 않은 iCloud 파일은 ".이름.html.icloud"로 보일 수 있습니다.
                guard name.hasSuffix(".icloud") else { continue }
                name = String(name.dropFirst().dropLast(7))
                placeholder = true
            }

            let values = try? url.resourceValues(forKeys: Set(keys))
            let isFolder = !placeholder && (values?.isDirectory ?? false)
            guard isFolder || isHTML(name) else { continue }

            let size = values?.fileSize ?? 0
            let allocated = values?.fileAllocatedSize ?? size
            items.append(
                FileItem(
                    ref: FileRef(location: location, path: path.isEmpty ? name : path + "/" + name),
                    isFolder: isFolder,
                    modified: values?.contentModificationDate ?? .distantPast,
                    needsDownload: placeholder || (!isFolder && size > 0 && allocated == 0)
                ))
        }
        return items
    }

    /// 하위 폴더까지 모두 찾습니다. 너무 큰 저장소에서 멈추지 않도록 한도를 둡니다.
    static func walk(root: URL, location: String, limit: Int = 3000, maxDepth: Int = 8) -> [FileItem] {
        var found: [FileItem] = []
        var queue: [(path: String, depth: Int)] = [("", 0)]
        while !queue.isEmpty && found.count < limit && !Task.isCancelled {
            let next = queue.removeFirst()
            guard let items = try? list(root: root, location: location, path: next.path) else { continue }
            for item in items {
                if item.isFolder {
                    if next.depth < maxDepth { queue.append((item.ref.path, next.depth + 1)) }
                } else {
                    found.append(item)
                }
            }
        }
        return found
    }

    /// 같은 이름이 있으면 "이름 2.html"처럼 비어 있는 이름을 찾습니다.
    static func freeURL(for name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            candidate = folder.appendingPathComponent(next)
            number += 1
        }
        return candidate
    }
}

/// 뷰어에 넘기기 전에 파일을 내려받고, 한글이 깨질 파일을 바로잡습니다.
enum FilePreparer {
    struct Prepared {
        var url: URL
        var readAccess: URL
    }

    static func prepare(url: URL, root: URL, isExternal: Bool) throws -> Prepared {
        let data = try coordinatedRead(url)
        let references = data.count < 30_000_000 ? localReferences(in: data) : []

        if isExternal {
            // 외부 저장소의 이미지·CSS도 함께 내려받아 둡니다.
            let folder = url.deletingLastPathComponent()
            for reference in references.prefix(60) {
                let target = folder.appendingPathComponent(reference).standardizedFileURL
                guard target.path.hasPrefix(root.standardizedFileURL.path) else { continue }
                _ = try? coordinatedRead(target)
            }
        }

        // 문자 인코딩 표시가 없는 UTF-8 파일은 한글이 깨지므로 표시를 붙인 사본으로 엽니다.
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        let hasBOM = data.starts(with: [0xEF, 0xBB, 0xBF])
        if references.isEmpty, !hasBOM, !head.contains("charset"), String(data: data, encoding: .utf8) != nil {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("view", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(url.lastPathComponent)
            var marked = Data([0xEF, 0xBB, 0xBF])
            marked.append(data)
            try marked.write(to: copy, options: .atomic)
            return Prepared(url: copy, readAccess: folder)
        }
        return Prepared(url: url, readAccess: root)
    }

    static func coordinatedRead(_ url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
            result = Result { try Data(contentsOf: target, options: .mappedIfSafe) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    static func localReferences(in data: Data) -> [String] {
        let text = String(decoding: data, as: UTF8.self)
        let pattern = "(?:src|href)\\s*=\\s*[\"']([^\"'#?]{1,300})[\"'#?]"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let source = text as NSString
        var found: [String] = []
        regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: source.length)) { match, _, _ in
            guard let match else { return }
            let raw = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            // http:, data:, mailto: 등 주소와 "//", 절대 경로는 로컬 파일이 아닙니다.
            guard !raw.isEmpty, !raw.contains(":"), !raw.hasPrefix("/") else { return }
            found.append(raw.removingPercentEncoding ?? raw)
        }
        return found
    }
}

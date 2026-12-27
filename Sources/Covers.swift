import CryptoKit
import SwiftUI

/// 파일을 처음 열었을 때의 첫 화면을 표지로 저장합니다.
enum CoverStore {
    private static let cache = NSCache<NSString, UIImage>()

    private static func url(for ref: FileRef) -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: Data(ref.id.precomposedStringWithCanonicalMapping.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".jpg")
    }

    static func load(_ ref: FileRef) -> UIImage? {
        if let hit = cache.object(forKey: ref.id as NSString) { return hit }
        guard let image = UIImage(contentsOfFile: url(for: ref).path) else { return nil }
        cache.setObject(image, forKey: ref.id as NSString)
        return image
    }

    static func save(_ image: UIImage, for ref: FileRef) {
        let cover = crop(image)
        guard let data = cover.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: url(for: ref), options: .atomic)
        cache.setObject(cover, forKey: ref.id as NSString)
    }

    static func remove(_ ref: FileRef) {
        cache.removeObject(forKey: ref.id as NSString)
        try? FileManager.default.removeItem(at: url(for: ref))
    }

    /// 위쪽을 기준으로 3:4 비율로 자릅니다.
    private static func crop(_ image: UIImage) -> UIImage {
        let target = CGSize(width: 480, height: 640)
        let scale = max(target.width / image.size.width, target.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(x: (target.width - size.width) / 2, y: 0, width: size.width, height: size.height))
        }
    }
}

struct CoverView: View {
    @EnvironmentObject private var library: Library
    let ref: FileRef

    private struct LoadKey: Equatable {
        var id: String
        var version: Int
    }

    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    PlaceholderCover(title: library.title(for: ref), seed: ref.id)
                }
            }
            .overlay(alignment: .leading) { spine }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
            .shadow(color: Color.black.opacity(0.18), radius: 7, x: 0, y: 5)
            .task(id: LoadKey(id: ref.id, version: library.coverVersion)) {
                image = CoverStore.load(ref)
            }
            .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
    }

    /// 책등처럼 보이는 왼쪽의 얇은 음영
    private var spine: some View {
        LinearGradient(
            colors: [Color.black.opacity(0.14), Color.white.opacity(0.18), Color.black.opacity(0.07), Color.clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(width: 10)
        .allowsHitTesting(false)
    }
}

struct PlaceholderCover: View {
    let title: String
    let seed: String

    private static let palette: [(Color, Color)] = [
        (Color(red: 0.16, green: 0.22, blue: 0.33), Color(red: 0.27, green: 0.36, blue: 0.50)),
        (Color(red: 0.40, green: 0.22, blue: 0.20), Color(red: 0.60, green: 0.36, blue: 0.30)),
        (Color(red: 0.15, green: 0.30, blue: 0.27), Color(red: 0.27, green: 0.45, blue: 0.39)),
        (Color(red: 0.47, green: 0.36, blue: 0.20), Color(red: 0.68, green: 0.54, blue: 0.33)),
        (Color(red: 0.29, green: 0.23, blue: 0.36), Color(red: 0.44, green: 0.37, blue: 0.53)),
        (Color(red: 0.24, green: 0.25, blue: 0.27), Color(red: 0.40, green: 0.41, blue: 0.44)),
    ]

    private var colors: (Color, Color) {
        let sum = seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
        return PlaceholderCover.palette[sum % PlaceholderCover.palette.count]
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [colors.1, colors.0], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: max(7, width * 0.115), weight: .bold))
                        .lineLimit(5)
                        .foregroundStyle(Color.white)
                    Spacer(minLength: 0)
                    if width > 80 {
                        Text("HTML")
                            .font(.system(size: max(7, width * 0.065), weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                }
                .padding(.vertical, width * 0.12)
                .padding(.leading, width * 0.13)
                .padding(.trailing, width * 0.09)
            }
        }
    }
}

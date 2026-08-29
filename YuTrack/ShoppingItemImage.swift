import UIKit

nonisolated enum ShoppingItemImage {
    struct Prepared {
        let full: Data
        let thumbnail: Data
    }

    static func prepare(_ data: Data) -> Prepared? {
        guard let image = UIImage(data: data) else { return nil }

        guard let full = downscaled(image, longestEdge: fullEdge)?.jpegData(compressionQuality: 0.8),
              let thumbnail = downscaled(image, longestEdge: thumbnailEdge)?.jpegData(compressionQuality: 0.7) else {
            return nil
        }

        return Prepared(full: full, thumbnail: thumbnail)
    }

    private static func downscaled(_ image: UIImage, longestEdge: CGFloat) -> UIImage? {
        let currentEdge = max(image.size.width, image.size.height)
        guard currentEdge > longestEdge else { return image }

        let scale = longestEdge / currentEdge
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1

        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static let fullEdge: CGFloat = 1400
    private static let thumbnailEdge: CGFloat = 240
}

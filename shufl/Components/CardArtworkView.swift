import SwiftUI
import UIKit

struct CardArtworkView: View {
    @Environment(CardImageLoader.self) private var imageLoader

    let imageName: String
    var size: CardImageSize = .thumbnail
    var cornerRadius: CGFloat = 8

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String = ""

    private var targetKey: String { "\(imageName)_\(size)" }

    var body: some View {
        let displayImage = (loadedKey == targetKey ? loadedImage : nil)
            ?? imageLoader.cachedImage(imageName: imageName, size: size)

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.quaternary.opacity(0.6))

            if let image = displayImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "rectangle.portrait.fill")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
        }
        .aspectRatio(63.0 / 88.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
        )
        .task(id: targetKey) {
            if let cached = imageLoader.cachedImage(imageName: imageName, size: size) {
                loadedImage = cached
                loadedKey = targetKey
                return
            }
            let image = await imageLoader.loadImage(imageName: imageName, size: size)
            if !Task.isCancelled {
                loadedImage = image
                loadedKey = targetKey
            }
        }
    }
}

#Preview {
    CardArtworkView(imageName: "GD01-001-0.webp", size: .medium)
        .frame(width: 160)
        .environment(CardImageLoader())
}

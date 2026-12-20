import SwiftUI
import AppKit

/// Renders SVG markup onto a crisp card or detail preview off the main thread with caching.
public struct SVGPreviewView: View {
    public let markup: String
    public var backgroundColor: Color

    @State private var renderedImage: NSImage?

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 150
        return c
    }()

    public init(markup: String, backgroundColor: Color = .white) {
        self.markup = markup
        self.backgroundColor = backgroundColor
    }

    public var body: some View {
        ZStack {
            backgroundColor
            if let renderedImage {
                Image(nsImage: renderedImage)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
            } else {
                Image(systemName: "square.on.circle")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(Color.black.opacity(0.45))
            }
        }
        .onAppear(perform: loadSVG)
        .onChange(of: markup) { _, _ in loadSVG() }
    }

    private func loadSVG() {
        let key = "\(markup.hashValue)" as NSString
        if let cached = Self.cache.object(forKey: key) {
            self.renderedImage = cached
            return
        }
        let raw = markup
        DispatchQueue.global(qos: .userInitiated).async {
            if let data = raw.data(using: .utf8),
               let img = NSImage(data: data) {
                Self.cache.setObject(img, forKey: key)
                DispatchQueue.main.async {
                    self.renderedImage = img
                }
            }
        }
    }
}

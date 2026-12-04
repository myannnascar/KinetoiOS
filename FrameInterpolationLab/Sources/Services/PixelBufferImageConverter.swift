import Foundation
import CoreGraphics
import CoreVideo
import ImageIO
import UIKit

/// 把真实 CVPixelBuffer 转成可展示/可保存的图像；不做任何混合或伪造。
enum PixelBufferImageConverter {
    static func uiImage(from buffer: CVPixelBuffer) -> UIImage? {
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = CIContext().createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    static func saveToPhotos(_ buffer: CVPixelBuffer, name: String) {
        guard let image = uiImage(from: buffer) else { return }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        _ = name
    }
}

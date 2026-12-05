import Accelerate
import CoreVideo
import Foundation

/// Converts 10-bit 4:2:0 biplanar video frames into the 8-bit biplanar format
/// reported as supported by VTFrameProcessor. The original sample buffer is
/// still submitted to the display layer; only the analysis copy is converted.
enum PixelBufferConverter {

    private static let poolLock = NSLock()
    private static var pools: [String: CVPixelBufferPool] = [:]

    static func targetFormat(for format: OSType) -> OSType? {
        switch format {
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
            return kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            return kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        default:
            return nil
        }
    }

    static func convert(_ source: CVPixelBuffer, to format: OSType) -> CVPixelBuffer? {
        // MPVUI's native VO hands hardware-decoded frames with zero-copy
        // passthrough: the CVPixelBuffer is owned by mpv's decoder pool and is
        // NOT retained for us (official patch 0005-avfoundation-native-video:
        // `pixbuf = (CVPixelBufferRef)mpi->planes[3]`). A seek can recycle that
        // buffer while our routing queue is converting it. Retain for the
        // duration of this function so base-address reads stay valid.
        CVPixelBufferRetain(source)
        defer { CVPixelBufferRelease(source) }

        guard targetFormat(for: CVPixelBufferGetPixelFormatType(source)) == format,
              CVPixelBufferGetPlaneCount(source) >= 2,
              let destination = makeBuffer(
                  width: CVPixelBufferGetWidth(source),
                  height: CVPixelBufferGetHeight(source),
                  format: format
              ),
              CVPixelBufferGetPlaneCount(destination) >= 2
        else { return nil }

        let lockStatus = CVPixelBufferLockBaseAddress(source, .readOnly)
        guard lockStatus == kCVReturnSuccess else { return nil }
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }

        guard convertPlane(
            source, sourcePlane: 0, destination, destinationPlane: 0, sampleScale: 1
        ), let chromaSourceWidth = planeSampleWidth(source, plane: 1),
           let chromaDestinationWidth = planeSampleWidth(destination, plane: 1),
           chromaSourceWidth == chromaDestinationWidth,
           convertPlane(
               source, sourcePlane: 1, destination, destinationPlane: 1, sampleScale: 2
           )
        else { return nil }

        if let attachments = CVBufferCopyAttachments(source, .shouldPropagate) {
            CVBufferSetAttachments(destination, attachments, .shouldPropagate)
        }
        return destination
    }

    /// Number of vImage samples per row. Plane 0 has one 16-bit sample per
    /// pixel; plane 1 has two interleaved 16-bit samples per pairs of pixels.
    private static func planeSampleWidth(
        _ buffer: CVPixelBuffer, plane: Int
    ) -> Int? {
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let bytesPerSample: Int
        switch format {
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
             kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            bytesPerSample = 2
        default:
            bytesPerSample = 1
        }
        guard bytesPerSample > 0, bytesPerRow % bytesPerSample == 0 else { return nil }
        return bytesPerRow / bytesPerSample
    }

    private static func convertPlane(
        _ source: CVPixelBuffer,
        sourcePlane: Int,
        _ destination: CVPixelBuffer,
        destinationPlane: Int,
        sampleScale: Int
    ) -> Bool {
        guard let sourceBase = CVPixelBufferGetBaseAddressOfPlane(source, sourcePlane),
              let destinationBase = CVPixelBufferGetBaseAddressOfPlane(destination, destinationPlane)
        else { return false }
        let sourceWidth = CVPixelBufferGetWidthOfPlane(source, sourcePlane)
        let destinationWidth = CVPixelBufferGetWidthOfPlane(destination, destinationPlane)
        let sourceHeight = CVPixelBufferGetHeightOfPlane(source, sourcePlane)
        let destinationHeight = CVPixelBufferGetHeightOfPlane(destination, destinationPlane)
        guard sourceHeight == destinationHeight else { return false }
        // Biplanar chroma stores two components per pixel pair; treating them
        // as independent vImage samples keeps the interleaved CbCr order.
        let samples = (sampleScale == 2) ? sourceWidth * 2 : sourceWidth
        let sourceRowBytes = CVPixelBufferGetBytesPerRowOfPlane(source, sourcePlane)
        let destinationRowBytes = CVPixelBufferGetBytesPerRowOfPlane(destination, destinationPlane)
        guard samples == destinationWidth * sampleScale || samples == sourceWidth else { return false }
        guard samples * 2 <= sourceRowBytes, samples <= destinationRowBytes else { return false }

        var src = vImage_Buffer(
            data: sourceBase,
            height: vImagePixelCount(sourceHeight),
            width: vImagePixelCount(samples),
            rowBytes: sourceRowBytes
        )
        var dst = vImage_Buffer(
            data: destinationBase,
            height: vImagePixelCount(destinationHeight),
            width: vImagePixelCount(samples),
            rowBytes: destinationRowBytes
        )
        return vImageConvert_16UToPlanar8(&src, &dst, vImage_Flags(kvImageNoFlags)) == kvImageNoError
    }

    private static func makeBuffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        let key = "\(width)x\(height)-\(format)"
        poolLock.lock()
        let existing = pools[key]
        poolLock.unlock()
        if let existing, let buffer = getBuffer(from: existing) { return buffer }

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: format),
            kCVPixelBufferWidthKey as String: NSNumber(value: width),
            kCVPixelBufferHeightKey as String: NSNumber(value: height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault, nil, attributes as CFDictionary, &pool
        )
        guard status == noErr, let pool else { return nil }
        poolLock.lock()
        pools[key] = pool
        poolLock.unlock()
        return getBuffer(from: pool)
    }

    private static func getBuffer(from pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == noErr
        else { return nil }
        return buffer
    }
}

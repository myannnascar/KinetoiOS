import CoreMedia

/// Integer-tick timing helpers for the frame-interpolation pipeline.
///
/// Kept free of VideoToolbox types so the arithmetic compiles and unit-tests
/// without the device-only frame-interpolation APIs (absent on the simulator).
enum FrameInterpolationTiming {

    /// Exact integer-tick midpoint. Avoids the -0.833 ms quantization error of
    /// converting to Double seconds and back through CMTime(seconds:...).
    static func midpoint(of a: CMTime, and b: CMTime) -> CMTime {
        guard a.timescale > 0, b.timescale > 0 else { return a }
        if a.timescale == b.timescale {
            return CMTime(value: a.value + b.value, timescale: a.timescale * 2)
        }
        let timescale = max(a.timescale, b.timescale) * 2
        let av = CMTimeConvertScale(a, timescale: timescale, method: .default).value
        let bv = CMTimeConvertScale(b, timescale: timescale, method: .default).value
        // Both values are already expressed in units of 1/timescale (the
        // timescale is already doubled), so the midpoint is (av + bv) / 2.
        // Returning av + bv directly would put the frame at a + b instead.
        return CMTime(value: (av + bv) / 2, timescale: timescale)
    }
}

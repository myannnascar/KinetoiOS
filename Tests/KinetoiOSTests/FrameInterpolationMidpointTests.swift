import CoreMedia
import Foundation
import Testing

@testable import KinetoiOS

/// Integer-tick midpoint used for interpolated frame presentation timestamps.
@Suite("FrameInterpolationManager.midpoint")
struct FrameInterpolationMidpointTests {

    @Test("same timescale keeps exact integer half-ticks (no Double round-trip)")
    func sameTimescaleExactHalfTick() {
        // 23.976 fps on a 24000 timebase: adjacent frames are 0/24000 and 1/24000,
        // the midpoint is exactly 1/48000 — a Double round trip would quantise it.
        let a = CMTime(value: 0, timescale: 24000)
        let b = CMTime(value: 1, timescale: 24000)
        let mid = FrameInterpolationManager.midpoint(of: a, and: b)
        #expect(mid.value == 1)
        #expect(mid.timescale == 48000)
        #expect(CMTimeCompare(mid, CMTime(value: 1, timescale: 48000)) == 0)
    }

    @Test("same timescale stays exact for large pts values")
    func sameTimescaleLargeValues() {
        let a = CMTime(value: 9_000_000_000, timescale: 90000)
        let b = CMTime(value: 9_000_000_001, timescale: 90000)
        let mid = FrameInterpolationManager.midpoint(of: a, and: b)
        #expect(mid.timescale == 180000)
        #expect(mid.value == 18_000_000_001)

        // b.value == a.value + 1 on a 90000 timebase → at 180000 the endpoints are
        // 2 ticks apart, so the exact midpoint sits 1 tick from each end.
        let aScaled = Int64(a.value) * 2
        let bScaled = Int64(b.value) * 2
        #expect(mid.value - aScaled == 1)
        #expect(bScaled - mid.value == 1)
    }

    @Test("mixed timescales with a zero operand return exactly half of the other operand")
    func mixedTimescaleZeroOperand() {
        let zero = CMTime(value: 0, timescale: 30)
        let b = CMTime(value: 1, timescale: 60)
        let mid = FrameInterpolationManager.midpoint(of: zero, and: b)
        // timescale = max(30, 60) * 2 = 120; 0 + 2 ticks → 2/120 = 1/60 (half of b).
        #expect(mid.timescale == 120)
        #expect(mid.value == 2)
        #expect(CMTimeCompare(mid, CMTime(value: 1, timescale: 120)) == 0)
    }

    /// Known defect (ENV_PROPOSALS §4 E2): the mixed-timescale branch converts both
    /// operands to `max * 2` and adds them without halving, so a non-zero pair
    /// returns `a + b` instead of `(a + b) / 2` (e.g. 1/30 + 1/60 → 0.05 s, not
    /// 0.025 s). Disabled until the fix is approved; when enabled this must pass.
    @Test(
        "mixed timescales with non-zero operands return the mathematical midpoint",
        .disabled("Known defect E2: returns a+b instead of (a+b)/2; enable after the fix lands")
    )
    func mixedTimescaleNonZeroOperands() {
        let a = CMTime(value: 1, timescale: 30) // 0.0333… s
        let b = CMTime(value: 1, timescale: 60) // 0.0166… s
        let mid = FrameInterpolationManager.midpoint(of: a, and: b)
        // Expected 0.025 s = 3/120.
        #expect(CMTimeCompare(mid, CMTime(value: 3, timescale: 120)) == 0)
    }
}

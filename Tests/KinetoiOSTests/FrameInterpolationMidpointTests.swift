import CoreMedia
import Foundation
import Testing

// This bundle compiles Sources/Player/FrameInterpolation/FrameInterpolationTiming.swift
// directly (no app host, no VideoToolbox).

/// Integer-tick midpoint used for interpolated frame presentation timestamps.
@Suite("FrameInterpolationTiming.midpoint")
struct FrameInterpolationMidpointTests {

    @Test("same timescale keeps exact integer half-ticks (no Double round-trip)")
    func sameTimescaleExactHalfTick() {
        // 23.976 fps on a 24000 timebase: adjacent frames are 0/24000 and 1/24000,
        // the midpoint is exactly 1/48000 — a Double round trip would quantise it.
        let a = CMTime(value: 0, timescale: 24000)
        let b = CMTime(value: 1, timescale: 24000)
        let mid = FrameInterpolationTiming.midpoint(of: a, and: b)
        #expect(mid.value == 1)
        #expect(mid.timescale == 48000)
        #expect(CMTimeCompare(mid, CMTime(value: 1, timescale: 48000)) == 0)
    }

    @Test("same timescale stays exact for large pts values")
    func sameTimescaleLargeValues() {
        let a = CMTime(value: 9_000_000_000, timescale: 90000)
        let b = CMTime(value: 9_000_000_001, timescale: 90000)
        let mid = FrameInterpolationTiming.midpoint(of: a, and: b)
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
        let mid = FrameInterpolationTiming.midpoint(of: zero, and: b)
        // timescale = max(30, 60) * 2 = 120; (0 + 2) / 2 = 1 tick → 1/120 = b / 2.
        #expect(mid.timescale == 120)
        #expect(mid.value == 1)
        #expect(CMTimeCompare(mid, CMTime(value: 1, timescale: 120)) == 0)
    }

    /// Regression for defect E2: the mixed-timescale branch used to return a + b
    /// (1/30 + 1/60 → 0.05 s) because the already-doubled timescale was not paired
    /// with a division by two.
    @Test("mixed timescales with non-zero operands return the mathematical midpoint")
    func mixedTimescaleNonZeroOperands() {
        let a = CMTime(value: 1, timescale: 30) // 0.0333… s
        let b = CMTime(value: 1, timescale: 60) // 0.0166… s
        let mid = FrameInterpolationTiming.midpoint(of: a, and: b)
        // Expected 0.025 s = 3/120.
        #expect(mid.timescale == 120)
        #expect(mid.value == 3)
        #expect(CMTimeCompare(mid, CMTime(value: 3, timescale: 120)) == 0)
    }

    @Test("mixed timescales midpoint is symmetric and stays in integer ticks")
    func mixedTimescaleIsSymmetric() {
        // 1 s @ 90000 and 1 s @ 48000 → 1 s exactly, at timescale 180000.
        let a = CMTime(value: 90000, timescale: 90000)
        let b = CMTime(value: 48000, timescale: 48000)
        let ab = FrameInterpolationTiming.midpoint(of: a, and: b)
        let ba = FrameInterpolationTiming.midpoint(of: b, and: a)
        #expect(ab.timescale == 180000)
        #expect(ab.value == 180000)
        #expect(CMTimeCompare(ab, CMTime(value: 1, timescale: 1)) == 0)
        #expect(CMTimeCompare(ab, ba) == 0)

        // 1/30 s and 1/120 s → (8 + 2) / 2 = 5 ticks @ 240 = 0.020833 s.
        let c = CMTime(value: 1, timescale: 30)
        let d = CMTime(value: 1, timescale: 120)
        let cd = FrameInterpolationTiming.midpoint(of: c, and: d)
        #expect(cd.timescale == 240)
        #expect(cd.value == 5)
    }
}

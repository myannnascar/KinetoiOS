import Foundation

/// Lock-protected, allocation-free sliding-window counters for the formal
/// frame-interpolation pipeline. All events are recorded at their real source:
/// eligible-frame intake, VideoToolbox completion, and display-layer submission.
/// No value is inferred from video PTS and no UI work happens here.
final class FrameInterpolationStats {

    struct Snapshot: Equatable, Sendable {
        let enabled: Bool
        let degraded: Bool
        let inputFPS: Double
        let interpolatedFPS: Double
        let submittedFPS: Double
        let averageProcessingMs: Double
        let maximumProcessingMs: Double
        let queueDepth: Int
        let droppedFrames: Int
        let timeouts: Int
        let failures: Int
    }

    /// Ten 100 ms buckets give a true one-second window with O(1) recording.
    private struct Bucket {
        var slot = -1
        var input = 0
        var interpolated = 0
        var submitted = 0
        var durationSum: Double = 0
        var durationMax: Double = 0
        var durationCount = 0
    }

    private static let bucketCount = 10

    private let lock = NSLock()
    private var buckets = [Bucket](repeating: Bucket(), count: FrameInterpolationStats.bucketCount)
    private var droppedFrames = 0
    private var timeouts = 0
    private var failures = 0
    private var currentQueueDepth = 0
    private var isEnabled = false
    private var isDegraded = false

    private func slotNow() -> Int {
        Int(Date().timeIntervalSince1970 * Double(Self.bucketCount))
    }

    private func bucket(for slot: Int) -> Bucket {
        let index = ((slot % Self.bucketCount) + Self.bucketCount) % Self.bucketCount
        if buckets[index].slot != slot {
            buckets[index] = Bucket(slot: slot)
        }
        return buckets[index]
    }

    private func record(_ update: (inout Bucket) -> Void) {
        let slot = slotNow()
        let index = ((slot % Self.bucketCount) + Self.bucketCount) % Self.bucketCount
        if buckets[index].slot != slot {
            buckets[index] = Bucket(slot: slot)
        }
        update(&buckets[index])
    }

    // MARK: - Event sources

    /// A real eligible frame entered the interpolation module.
    func recordInput() {
        lock.lock()
        record { $0.input += 1 }
        lock.unlock()
    }

    /// VideoToolbox completed successfully and produced a middle frame.
    func recordInterpolated() {
        lock.lock()
        record { $0.interpolated += 1 }
        lock.unlock()
    }

    /// A sample buffer was actually handed to the display layer.
    func recordSubmission() {
        lock.lock()
        record { $0.submitted += 1 }
        lock.unlock()
    }

    /// Measured wall-clock time of one interpolation task, in milliseconds.
    func recordProcessing(milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        lock.lock()
        record { bucket in
            bucket.durationSum += milliseconds
            bucket.durationCount += 1
            bucket.durationMax = max(bucket.durationMax, milliseconds)
        }
        lock.unlock()
    }

    func recordDrop(_ count: Int = 1) {
        lock.lock()
        droppedFrames += count
        lock.unlock()
    }

    func recordTimeout() {
        lock.lock()
        timeouts += 1
        lock.unlock()
    }

    func recordFailure() {
        lock.lock()
        failures += 1
        lock.unlock()
    }

    func setQueueDepth(_ depth: Int) {
        lock.lock()
        currentQueueDepth = depth
        lock.unlock()
    }

    func setEnabled(_ value: Bool) {
        lock.lock()
        isEnabled = value
        if !value {
            droppedFrames = 0
            timeouts = 0
            failures = 0
            currentQueueDepth = 0
            isDegraded = false
            buckets = [Bucket](repeating: Bucket(), count: Self.bucketCount)
        }
        lock.unlock()
    }

    func setDegraded(_ value: Bool) {
        lock.lock()
        isDegraded = value
        lock.unlock()
    }

    // MARK: - Snapshot

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = slotNow()
        var input = 0
        var interpolated = 0
        var submitted = 0
        var durationSum = 0.0
        var durationMax = 0.0
        var durationCount = 0
        for bucket in buckets where now - bucket.slot < Self.bucketCount {
            input += bucket.input
            interpolated += bucket.interpolated
            submitted += bucket.submitted
            durationSum += bucket.durationSum
            durationMax = max(durationMax, bucket.durationMax)
            durationCount += bucket.durationCount
        }
        return Snapshot(
            enabled: isEnabled,
            degraded: isDegraded,
            inputFPS: Double(input),
            interpolatedFPS: Double(interpolated),
            submittedFPS: Double(submitted),
            averageProcessingMs: durationCount > 0 ? durationSum / Double(durationCount) : 0,
            maximumProcessingMs: durationMax,
            queueDepth: currentQueueDepth,
            droppedFrames: droppedFrames,
            timeouts: timeouts,
            failures: failures
        )
    }
}

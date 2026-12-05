import Foundation

/// Lock-protected, allocation-free sliding-window counters for the formal
/// frame-interpolation pipeline. All events are recorded at their real source:
/// eligible-frame intake, VideoToolbox completion, and display-layer submission.
/// No value is inferred from video PTS and no UI work happens here.
final class FrameInterpolationStats {

    struct Snapshot: Equatable, Sendable {
        let enabled: Bool
        let hookAttached: Bool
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

        // Lightweight fault-localization fields. The values below are the last
        // real observation, not estimates, and persist across generations.
        let inputSize: String
        let inputFormat: String
        let observedFormat: String
        let supportedFormats: String
        let enqueueEvents: Int
        let conversionCount: Int
        let averageConversionMs: Double
        let frameIntervalMs: Double
        let destinationInfo: String
        let lastVTError: String
        let cmsSampleStatus: Int32
        let busyCount: Int
        let wrapFailureCount: Int
        let staleCount: Int
        let cmsFailureCount: Int
        let processFailureCount: Int
        let lateCompletionCount: Int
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
    private var isHookAttached = false
    private var isDegraded = false

    // Diagnostic observations
    private var inputSize = "—"
    private var inputFormat = "—"
    private var observedFormat = "—"
    private var supportedFormats = "—"
    private var enqueueEvents = 0
    private var conversionCount = 0
    private var conversionSumMs: Double = 0
    private var frameIntervalMs: Double = 0
    private var destinationInfo = "—"
    private var lastVTError = "—"
    private var cmsSampleStatus: Int32 = 0
    private var busyCount = 0
    private var wrapFailureCount = 0
    private var staleCount = 0
    private var cmsFailureCount = 0
    private var processFailureCount = 0
    private var lateCompletionCount = 0

    static func fourCC(_ value: OSType) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
        return String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08X", value)
    }

    private func slotNow() -> Int {
        Int(Date().timeIntervalSince1970 * Double(Self.bucketCount))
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

    func recordInputFormat(width: Int, height: Int, format: OSType, intervalMs: Double) {
        lock.lock()
        inputSize = "\(width)×\(height)"
        inputFormat = Self.fourCC(format)
        if intervalMs.isFinite, intervalMs > 0 { frameIntervalMs = intervalMs }
        lock.unlock()
    }

    /// Records the actual pixel format observed at the interception point,
    /// including frames rejected by eligibility. This distinguishes
    /// "hook not reached" from "format unsupported".
    func recordObserved(size: String, format: OSType, supportedFormats: [OSType]) {
        lock.lock()
        observedFormat = "\(size) · \(Self.fourCC(format))"
        if !supportedFormats.isEmpty {
            self.supportedFormats = supportedFormats.map(Self.fourCC).joined(separator: "/")
        }
        lock.unlock()
    }

    func recordEnqueue() {
        lock.lock()
        enqueueEvents += 1
        lock.unlock()
    }

    func recordConversion(milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        lock.lock()
        conversionCount += 1
        conversionSumMs += milliseconds
        lock.unlock()
    }

    func recordDestination(count: Int, valid: Bool, format: OSType, width: Int, height: Int) {
        lock.lock()
        destinationInfo = String(
            format: "%d buf · %@ · %d×%d · %@",
            count, Self.fourCC(format), width, height, valid ? "有效" : "无效"
        )
        lock.unlock()
    }

    func recordVTError(code: Int, description: String) {
        lock.lock()
        lastVTError = "VT err=\(code) \(String(description.prefix(48)))"
        lock.unlock()
    }

    func recordSampleBufferStatus(_ status: OSStatus) {
        lock.lock()
        cmsSampleStatus = status
        if status != noErr { cmsFailureCount += 1 }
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

    /// A completion arrived after its pair had already expired.
    func recordLateCompletion() {
        lock.lock()
        lateCompletionCount += 1
        lock.unlock()
    }

    func recordFailure(kind: FailureKind = .process) {
        lock.lock()
        failures += 1
        switch kind {
        case .process: processFailureCount += 1
        case .busy: busyCount += 1
        case .wrap: wrapFailureCount += 1
        case .stale: staleCount += 1
        case .sampleBuffer: cmsFailureCount += 1
        }
        lock.unlock()
    }

    enum FailureKind {
        case process, busy, wrap, stale, sampleBuffer
    }

    func setHookAttached(_ value: Bool) {
        lock.lock()
        isHookAttached = value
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
                isHookAttached = false
                droppedFrames = 0
            timeouts = 0
            failures = 0
            currentQueueDepth = 0
            isDegraded = false
            busyCount = 0
            wrapFailureCount = 0
            staleCount = 0
            cmsFailureCount = 0
            processFailureCount = 0
            lateCompletionCount = 0
            conversionCount = 0
            conversionSumMs = 0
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
            hookAttached: isHookAttached,
            degraded: isDegraded,
            inputFPS: Double(input),
            interpolatedFPS: Double(interpolated),
            submittedFPS: Double(submitted),
            averageProcessingMs: durationCount > 0 ? durationSum / Double(durationCount) : 0,
            maximumProcessingMs: durationMax,
            queueDepth: currentQueueDepth,
            droppedFrames: droppedFrames,
            timeouts: timeouts,
            failures: failures,
            inputSize: inputSize,
            inputFormat: inputFormat,
            observedFormat: observedFormat,
            supportedFormats: supportedFormats,
            enqueueEvents: enqueueEvents,
            conversionCount: conversionCount,
            averageConversionMs: conversionCount > 0 ? conversionSumMs / Double(conversionCount) : 0,
            frameIntervalMs: frameIntervalMs,
            destinationInfo: destinationInfo,
            lastVTError: lastVTError,
            cmsSampleStatus: cmsSampleStatus,
            busyCount: busyCount,
            wrapFailureCount: wrapFailureCount,
            staleCount: staleCount,
            cmsFailureCount: cmsFailureCount,
            processFailureCount: processFailureCount,
            lateCompletionCount: lateCompletionCount
        )
    }
}

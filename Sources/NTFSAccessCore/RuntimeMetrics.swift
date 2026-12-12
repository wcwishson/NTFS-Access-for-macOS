import CryptoKit
import Foundation

public struct RuntimeMetricsSnapshot: Equatable, Sendable {
    // Keep the top bucket well above ordinary mount and scan latencies. A
    // 32-bucket power-of-two histogram saturated at roughly 2.1 seconds,
    // which made the finite interval maximum print as UInt64.max.
    public static let latencyBucketCount = 64

    public let commandCount: Int
    public let commandDurationNanoseconds: UInt64
    public let maximumCommandDurationNanoseconds: UInt64
    public let commandCountsByIdentifier: [String: Int]
    public let commandLatencyHistogram: [UInt64]
    public let stageCountsByIdentifier: [String: Int]
    public let stageDurationNanosecondsByIdentifier: [String: UInt64]
    public let maximumStageDurationNanosecondsByIdentifier: [String: UInt64]
    public let stageLatencyHistogramsByIdentifier: [String: [UInt64]]

    public init(
        commandCount: Int = 0,
        commandDurationNanoseconds: UInt64 = 0,
        maximumCommandDurationNanoseconds: UInt64 = 0,
        commandCountsByIdentifier: [String: Int] = [:],
        commandLatencyHistogram: [UInt64] = Array(
            repeating: 0,
            count: RuntimeMetricsSnapshot.latencyBucketCount
        ),
        stageCountsByIdentifier: [String: Int] = [:],
        stageDurationNanosecondsByIdentifier: [String: UInt64] = [:],
        maximumStageDurationNanosecondsByIdentifier: [String: UInt64] = [:],
        stageLatencyHistogramsByIdentifier: [String: [UInt64]] = [:]
    ) {
        self.commandCount = commandCount
        self.commandDurationNanoseconds = commandDurationNanoseconds
        self.maximumCommandDurationNanoseconds = maximumCommandDurationNanoseconds
        self.commandCountsByIdentifier = commandCountsByIdentifier
        self.commandLatencyHistogram = commandLatencyHistogram
        self.stageCountsByIdentifier = stageCountsByIdentifier
        self.stageDurationNanosecondsByIdentifier = stageDurationNanosecondsByIdentifier
        self.maximumStageDurationNanosecondsByIdentifier = maximumStageDurationNanosecondsByIdentifier
        self.stageLatencyHistogramsByIdentifier = stageLatencyHistogramsByIdentifier
    }

    public func delta(from earlier: RuntimeMetricsSnapshot) -> RuntimeMetricsSnapshot {
        var counts: [String: Int] = [:]
        for key in Set(commandCountsByIdentifier.keys).union(earlier.commandCountsByIdentifier.keys) {
            let value = commandCountsByIdentifier[key, default: 0] - earlier.commandCountsByIdentifier[key, default: 0]
            if value > 0 {
                counts[key] = value
            }
        }
        let latencyHistogram = Self.histogramDelta(
            current: commandLatencyHistogram,
            previous: earlier.commandLatencyHistogram
        )

        var stageCounts: [String: Int] = [:]
        for key in Set(stageCountsByIdentifier.keys).union(earlier.stageCountsByIdentifier.keys) {
            let value = stageCountsByIdentifier[key, default: 0] - earlier.stageCountsByIdentifier[key, default: 0]
            if value > 0 {
                stageCounts[key] = value
            }
        }

        var stageDurations: [String: UInt64] = [:]
        for key in Set(stageDurationNanosecondsByIdentifier.keys).union(earlier.stageDurationNanosecondsByIdentifier.keys) {
            let current = stageDurationNanosecondsByIdentifier[key, default: 0]
            let previous = earlier.stageDurationNanosecondsByIdentifier[key, default: 0]
            if current >= previous {
                stageDurations[key] = current - previous
            }
        }

        var stageLatencyHistograms: [String: [UInt64]] = [:]
        for key in Set(stageLatencyHistogramsByIdentifier.keys)
            .union(earlier.stageLatencyHistogramsByIdentifier.keys) {
            let histogram = Self.histogramDelta(
                current: stageLatencyHistogramsByIdentifier[key, default: []],
                previous: earlier.stageLatencyHistogramsByIdentifier[key, default: []]
            )
            if histogram.contains(where: { $0 > 0 }) {
                stageLatencyHistograms[key] = histogram
            }
        }

        // A lifetime maximum cannot be subtracted. Preserve an exact value when
        // the interval advances it; otherwise use the bounded histogram's
        // upper bound so a lower-latency interval is not reported as zero.
        var maximumStageDurations: [String: UInt64] = [:]
        for key in Set(maximumStageDurationNanosecondsByIdentifier.keys)
            .union(earlier.maximumStageDurationNanosecondsByIdentifier.keys)
            .union(stageLatencyHistograms.keys) {
            let current = maximumStageDurationNanosecondsByIdentifier[key, default: 0]
            let previous = earlier.maximumStageDurationNanosecondsByIdentifier[key, default: 0]
            if current > previous {
                maximumStageDurations[key] = current
            } else if let histogram = stageLatencyHistograms[key] {
                maximumStageDurations[key] = Self.maximumUpperBoundNanoseconds(in: histogram)
            }
        }

        return RuntimeMetricsSnapshot(
            commandCount: max(0, commandCount - earlier.commandCount),
            commandDurationNanoseconds: commandDurationNanoseconds >= earlier.commandDurationNanoseconds
                ? commandDurationNanoseconds - earlier.commandDurationNanoseconds
                : 0,
            maximumCommandDurationNanoseconds: maximumCommandDurationNanoseconds > earlier.maximumCommandDurationNanoseconds
                ? maximumCommandDurationNanoseconds
                : Self.maximumUpperBoundNanoseconds(in: latencyHistogram),
            commandCountsByIdentifier: counts,
            commandLatencyHistogram: latencyHistogram,
            stageCountsByIdentifier: stageCounts,
            stageDurationNanosecondsByIdentifier: stageDurations,
            maximumStageDurationNanosecondsByIdentifier: maximumStageDurations,
            stageLatencyHistogramsByIdentifier: stageLatencyHistograms
        )
    }

    public var commandSampleCount: UInt64 {
        commandLatencyHistogram.reduce(0, +)
    }

    public func commandPercentileNanoseconds(_ percentile: Double) -> UInt64 {
        percentileNanoseconds(percentile, histogram: commandLatencyHistogram)
    }

    private func percentileNanoseconds(_ percentile: Double, histogram: [UInt64]) -> UInt64 {
        guard !histogram.isEmpty else {
            return 0
        }
        let total = histogram.reduce(0, +)
        guard total > 0 else {
            return 0
        }
        let boundedPercentile = min(max(percentile, 0), 1)
        let rank = max(1, UInt64(ceil(Double(total) * boundedPercentile)))
        var seen: UInt64 = 0
        for (index, count) in histogram.enumerated() {
            seen &+= count
            if seen >= rank {
                return Self.upperBoundNanoseconds(for: index)
            }
        }
        return Self.upperBoundNanoseconds(for: histogram.count - 1)
    }

    private static func upperBoundNanoseconds(for bucket: Int) -> UInt64 {
        guard bucket >= 0 else {
            return 0
        }
        guard bucket < latencyBucketCount - 1 else {
            return .max
        }
        return (UInt64(1) << UInt64(bucket + 1)) - 1
    }

    private static func maximumUpperBoundNanoseconds(in histogram: [UInt64]) -> UInt64 {
        guard let bucket = histogram.lastIndex(where: { $0 > 0 }) else {
            return 0
        }
        return upperBoundNanoseconds(for: bucket)
    }

    private static func histogramDelta(current: [UInt64], previous: [UInt64]) -> [UInt64] {
        var delta = Array(repeating: UInt64(0), count: max(current.count, previous.count))
        for index in delta.indices {
            let currentValue = index < current.count ? current[index] : 0
            let previousValue = index < previous.count ? previous[index] : 0
            delta[index] = currentValue >= previousValue ? currentValue - previousValue : 0
        }
        return delta
    }
}

public final class RuntimeMetrics: @unchecked Sendable {
    private let lock = NSLock()
    private var commandCount = 0
    private var commandDurationNanoseconds: UInt64 = 0
    private var maximumCommandDurationNanoseconds: UInt64 = 0
    private var commandCountsByIdentifier: [String: Int] = [:]
    private var commandLatencyHistogram = Array(
        repeating: UInt64(0),
        count: RuntimeMetricsSnapshot.latencyBucketCount
    )
    private var stageCountsByIdentifier: [String: Int] = [:]
    private var stageDurationNanosecondsByIdentifier: [String: UInt64] = [:]
    private var maximumStageDurationNanosecondsByIdentifier: [String: UInt64] = [:]
    private var stageLatencyHistogramsByIdentifier: [String: [UInt64]] = [:]
    private var identifierCache: [String: String] = [:]
    private var stageIdentifierCache: [String: String] = [:]

    public init() {}

    @discardableResult
    public func measureStage<T>(identifier: String, _ operation: () throws -> T) rethrows -> T {
        let startedAt = DispatchTime.now().uptimeNanoseconds
        defer {
            recordStage(
                identifier: identifier,
                durationNanoseconds: DispatchTime.now().uptimeNanoseconds &- startedAt
            )
        }
        return try operation()
    }

    public func recordCommand(executable: String, durationNanoseconds: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        let identifier = identifierCache[executable] ?? {
            let value = Self.identifier(for: executable)
            identifierCache[executable] = value
            return value
        }()
        commandCount += 1
        commandDurationNanoseconds &+= durationNanoseconds
        maximumCommandDurationNanoseconds = max(maximumCommandDurationNanoseconds, durationNanoseconds)
        commandCountsByIdentifier[identifier, default: 0] += 1
        commandLatencyHistogram[Self.latencyBucket(for: durationNanoseconds)] &+= 1
    }

    public func recordStage(identifier: String, durationNanoseconds: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        let hashedIdentifier = stageIdentifierCache[identifier] ?? {
            let value = Self.identifier(for: "stage:\(identifier)")
            stageIdentifierCache[identifier] = value
            return value
        }()
        stageCountsByIdentifier[hashedIdentifier, default: 0] += 1
        stageDurationNanosecondsByIdentifier[hashedIdentifier, default: 0] &+= durationNanoseconds
        maximumStageDurationNanosecondsByIdentifier[hashedIdentifier] = max(
            maximumStageDurationNanosecondsByIdentifier[hashedIdentifier, default: 0],
            durationNanoseconds
        )
        stageLatencyHistogramsByIdentifier[hashedIdentifier, default: Array(
            repeating: 0,
            count: RuntimeMetricsSnapshot.latencyBucketCount
        )][Self.latencyBucket(for: durationNanoseconds)] &+= 1
    }

    public func snapshot() -> RuntimeMetricsSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return RuntimeMetricsSnapshot(
            commandCount: commandCount,
            commandDurationNanoseconds: commandDurationNanoseconds,
            maximumCommandDurationNanoseconds: maximumCommandDurationNanoseconds,
            commandCountsByIdentifier: commandCountsByIdentifier,
            commandLatencyHistogram: commandLatencyHistogram,
            stageCountsByIdentifier: stageCountsByIdentifier,
            stageDurationNanosecondsByIdentifier: stageDurationNanosecondsByIdentifier,
            maximumStageDurationNanosecondsByIdentifier: maximumStageDurationNanosecondsByIdentifier,
            stageLatencyHistogramsByIdentifier: stageLatencyHistogramsByIdentifier
        )
    }

    public func reset() {
        lock.lock()
        commandCount = 0
        commandDurationNanoseconds = 0
        maximumCommandDurationNanoseconds = 0
        commandCountsByIdentifier.removeAll(keepingCapacity: true)
        commandLatencyHistogram = Array(
            repeating: 0,
            count: RuntimeMetricsSnapshot.latencyBucketCount
        )
        stageCountsByIdentifier.removeAll(keepingCapacity: true)
        stageDurationNanosecondsByIdentifier.removeAll(keepingCapacity: true)
        maximumStageDurationNanosecondsByIdentifier.removeAll(keepingCapacity: true)
        stageLatencyHistogramsByIdentifier.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    private static func latencyBucket(for nanoseconds: UInt64) -> Int {
        guard nanoseconds > 0 else {
            return 0
        }
        return min(
            RuntimeMetricsSnapshot.latencyBucketCount - 1,
            UInt64.bitWidth - nanoseconds.leadingZeroBitCount - 1
        )
    }

    private static func identifier(for executable: String) -> String {
        let name = URL(fileURLWithPath: executable).lastPathComponent
        let digest = SHA256.hash(data: Data(name.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

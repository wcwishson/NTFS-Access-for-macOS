import Foundation
import Darwin
import Dispatch

public struct ShellResult {
    public let status: Int32
    public let stdout: String
    public let stderr: String

    public var stdoutTrimmed: String {
        stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var stderrTrimmed: String {
        stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum ShellLaunchPolicy: Equatable {
    case terminateSurvivingProcessGroup
    case allowSurvivingProcessGroupOnSuccess
}

public struct ShellInheritedFileDescriptor: Equatable {
    public let source: Int32
    public let destination: Int32

    public init(source: Int32, destination: Int32) {
        self.source = source
        self.destination = destination
    }
}

public enum Shell {
    static let maxRetainedOutputBytesPerStream = 1 * 1024 * 1024
    public static let runtimeMetrics = RuntimeMetrics()

    @discardableResult
    public static func run(
        _ executable: String,
        _ arguments: [String] = [],
        environment: [String: String] = [:],
        timeout: TimeInterval = 30
    ) throws -> ShellResult {
        try run(
            executable,
            arguments,
            environment: environment,
            timeout: timeout,
            inheritedFileDescriptors: [],
            launchPolicy: .terminateSurvivingProcessGroup
        )
    }

    @discardableResult
    public static func run(
        _ executable: String,
        _ arguments: [String] = [],
        environment: [String: String] = [:],
        timeout: TimeInterval = 30,
        inheritedFileDescriptors: [ShellInheritedFileDescriptor]
    ) throws -> ShellResult {
        try run(
            executable,
            arguments,
            environment: environment,
            timeout: timeout,
            inheritedFileDescriptors: inheritedFileDescriptors,
            launchPolicy: .terminateSurvivingProcessGroup
        )
    }

    @discardableResult
    public static func run(
        _ executable: String,
        _ arguments: [String] = [],
        environment: [String: String] = [:],
        timeout: TimeInterval = 30,
        inheritedFileDescriptors: [ShellInheritedFileDescriptor] = [],
        launchPolicy: ShellLaunchPolicy
    ) throws -> ShellResult {
        let start = DispatchTime.now().uptimeNanoseconds
        defer {
            runtimeMetrics.recordCommand(
                executable: executable,
                durationNanoseconds: DispatchTime.now().uptimeNanoseconds &- start
            )
        }
        var resolvedEnvironment = ProcessInfo.processInfo.environment
        for (key, value) in environment {
            resolvedEnvironment[key] = value
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        let stdoutCollector = try PipeOutputCollector(
            fileHandle: stdoutPipe.fileHandleForReading,
            maxBytes: maxRetainedOutputBytesPerStream
        )
        let stderrCollector = try PipeOutputCollector(
            fileHandle: stderrPipe.fileHandleForReading,
            maxBytes: maxRetainedOutputBytesPerStream
        )

        stdoutCollector.start()
        stderrCollector.start()

        let process: IsolatedProcess
        do {
            process = try IsolatedProcess.launch(
                executable: executable,
                arguments: arguments,
                environment: resolvedEnvironment,
                standardOutput: stdoutPipe.fileHandleForWriting,
                standardError: stderrPipe.fileHandleForWriting,
                inheritedFileDescriptors: inheritedFileDescriptors
            )
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
        } catch {
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            stdoutCollector.stop()
            stderrCollector.stop()
            _ = stdoutCollector.wait(timeout: 1)
            _ = stderrCollector.wait(timeout: 1)
            throw AppError(message: "Failed to run command: \(executable) \(arguments.joined(separator: " ")) - \(error.localizedDescription)")
        }

        let deadline = monotonicDeadline(after: timeout)
        var pollInterval: TimeInterval = 0.001
        while process.isRunning && DispatchTime.now().uptimeNanoseconds < deadline {
            let remainingNanoseconds = deadline == UInt64.max
                ? UInt64.max
                : deadline &- DispatchTime.now().uptimeNanoseconds
            let remainingSeconds = remainingNanoseconds == UInt64.max
                ? pollInterval
                : TimeInterval(remainingNanoseconds) / 1_000_000_000
            Thread.sleep(forTimeInterval: min(pollInterval, max(0, remainingSeconds)))
            pollInterval = min(pollInterval * 2, 0.05)
        }

        if process.isRunning {
            process.terminateAndReapProcessGroup()
            stdoutCollector.stop()
            stderrCollector.stop()
            _ = stdoutCollector.wait(timeout: 1)
            _ = stderrCollector.wait(timeout: 1)
            throw AppError(message: "Command timed out: \(executable) \(arguments.joined(separator: " "))")
        }

        process.waitUntilExit()
        let terminationStatus = process.terminationStatus

        if launchPolicy == .terminateSurvivingProcessGroup || terminationStatus != 0 {
            process.terminateSurvivingProcessGroup()
        }

        finishOutputDrain(stdoutCollector, stderrCollector)

        let stdout = stdoutCollector.resultString()
        let stderr = stderrCollector.resultString()

        return ShellResult(status: terminationStatus, stdout: stdout, stderr: stderr)
    }

    @discardableResult
    public static func runChecked(
        _ executable: String,
        _ arguments: [String] = [],
        environment: [String: String] = [:],
        timeout: TimeInterval = 30
    ) throws -> ShellResult {
        try runChecked(
            executable,
            arguments,
            environment: environment,
            timeout: timeout,
            inheritedFileDescriptors: [],
            launchPolicy: .terminateSurvivingProcessGroup
        )
    }

    @discardableResult
    public static func runChecked(
        _ executable: String,
        _ arguments: [String] = [],
        environment: [String: String] = [:],
        timeout: TimeInterval = 30,
        inheritedFileDescriptors: [ShellInheritedFileDescriptor]
    ) throws -> ShellResult {
        try runChecked(
            executable,
            arguments,
            environment: environment,
            timeout: timeout,
            inheritedFileDescriptors: inheritedFileDescriptors,
            launchPolicy: .terminateSurvivingProcessGroup
        )
    }

    @discardableResult
    public static func runChecked(
        _ executable: String,
        _ arguments: [String] = [],
        environment: [String: String] = [:],
        timeout: TimeInterval = 30,
        inheritedFileDescriptors: [ShellInheritedFileDescriptor] = [],
        launchPolicy: ShellLaunchPolicy
    ) throws -> ShellResult {
        let result = try run(
            executable,
            arguments,
            environment: environment,
            timeout: timeout,
            inheritedFileDescriptors: inheritedFileDescriptors,
            launchPolicy: launchPolicy
        )
        guard result.status == 0 else {
            let detail = result.stderrTrimmed.isEmpty ? result.stdoutTrimmed : result.stderrTrimmed
            throw AppError(message: "Command failed (\(result.status)): \(executable) \(arguments.joined(separator: " "))\n\(detail)")
        }
        return result
    }

    public static func which(_ executableName: String) -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let defaults = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let candidates = Set(path.split(separator: ":").map(String.init) + defaults)

        for directory in candidates {
            let candidate = (directory as NSString).appendingPathComponent(executableName)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        return nil
    }

    private static func finishOutputDrain(
        _ stdoutCollector: PipeOutputCollector,
        _ stderrCollector: PipeOutputCollector
    ) {
        let collectors = [stdoutCollector, stderrCollector]
        let deadline = DispatchTime.now() + 1
        var allCollectorsFinished = true

        for collector in collectors {
            if !collector.wait(until: deadline) {
                allCollectorsFinished = false
            }
        }

        guard !allCollectorsFinished else {
            return
        }

        for collector in collectors {
            collector.stop()
        }
        for collector in collectors {
            _ = collector.wait(timeout: 1)
        }
    }

    private static func monotonicDeadline(after timeout: TimeInterval) -> UInt64 {
        let now = DispatchTime.now().uptimeNanoseconds
        guard timeout > 0 else {
            return now
        }
        guard timeout.isFinite else {
            return UInt64.max
        }
        let maxSeconds = TimeInterval(UInt64.max - now) / 1_000_000_000
        guard timeout < maxSeconds else {
            return UInt64.max
        }
        return now + UInt64(timeout * 1_000_000_000)
    }
}

public final class IsolatedProcess {
    public let processIdentifier: pid_t

    private let lock = NSLock()
    private var waitStatus: Int32?

    private init(processIdentifier: pid_t) {
        self.processIdentifier = processIdentifier
    }

    public static func launch(
        executable: String,
        arguments: [String],
        environment: [String: String],
        standardOutput: FileHandle,
        standardError: FileHandle,
        inheritedFileDescriptors: [ShellInheritedFileDescriptor] = []
    ) throws -> IsolatedProcess {
        var fileActions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?

        var result = posix_spawn_file_actions_init(&fileActions)
        guard result == 0 else {
            throw spawnError(result, executable: executable)
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        result = posix_spawnattr_init(&attributes)
        guard result == 0 else {
            throw spawnError(result, executable: executable)
        }
        defer { posix_spawnattr_destroy(&attributes) }

        let stdoutDescriptor = standardOutput.fileDescriptor
        let stderrDescriptor = standardError.fileDescriptor
        for (source, destination) in [
            (stdoutDescriptor, STDOUT_FILENO),
            (stderrDescriptor, STDERR_FILENO)
        ] {
            result = posix_spawn_file_actions_adddup2(&fileActions, source, destination)
            guard result == 0 else {
                throw spawnError(result, executable: executable)
            }
            if source != destination {
                result = posix_spawn_file_actions_addclose(&fileActions, source)
                guard result == 0 else {
                    throw spawnError(result, executable: executable)
                }
            }
        }

        var destinations = Set<Int32>()
        for descriptor in inheritedFileDescriptors {
            guard descriptor.source >= 0,
                  descriptor.destination > STDERR_FILENO,
                  destinations.insert(descriptor.destination).inserted else {
                throw AppError(message: "Invalid inherited file descriptor mapping")
            }
            if descriptor.source == descriptor.destination {
                result = posix_spawn_file_actions_addinherit_np(
                    &fileActions,
                    descriptor.destination
                )
            } else {
                result = posix_spawn_file_actions_adddup2(
                    &fileActions,
                    descriptor.source,
                    descriptor.destination
                )
            }
            guard result == 0 else {
                throw spawnError(result, executable: executable)
            }
        }

        result = posix_spawnattr_setpgroup(&attributes, 0)
        guard result == 0 else {
            throw spawnError(result, executable: executable)
        }
        result = posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
        )
        guard result == 0 else {
            throw spawnError(result, executable: executable)
        }

        var argv = makeCStringArray([executable] + arguments)
        defer { freeCStringArray(argv) }
        var envp = makeCStringArray(environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
        defer { freeCStringArray(envp) }

        var pid: pid_t = 0
        result = argv.withUnsafeMutableBufferPointer { argvBuffer in
            envp.withUnsafeMutableBufferPointer { envBuffer in
                posix_spawn(
                    &pid,
                    executable,
                    &fileActions,
                    &attributes,
                    argvBuffer.baseAddress!,
                    envBuffer.baseAddress!
                )
            }
        }
        guard result == 0 else {
            throw spawnError(result, executable: executable)
        }

        guard getpgid(pid) == pid else {
            kill(pid, SIGKILL)
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            throw AppError(message: "Failed to isolate command process group: \(executable)")
        }

        return IsolatedProcess(processIdentifier: pid)
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        updateWaitStatus(options: WNOHANG)
        return waitStatus == nil
    }

    public var terminationStatus: Int32 {
        waitUntilExit()
        lock.lock()
        defer { lock.unlock() }
        return Self.decodedTerminationStatus(waitStatus ?? 0)
    }

    public func waitUntilExit() {
        lock.lock()
        defer { lock.unlock() }
        updateWaitStatus(options: 0)
    }

    public func terminateAndReapProcessGroup() {
        terminateProcessGroup()
        if isRunning {
            _ = kill(processIdentifier, SIGKILL)
        }
        waitUntilExit()
    }

    public func terminateSurvivingProcessGroup() {
        terminateProcessGroup()
    }

    private func terminateProcessGroup() {
        let processGroup = processIdentifier
        guard processGroup > 1 else {
            return
        }

        guard kill(-processGroup, 0) == 0 || errno == EPERM else {
            return
        }
        _ = kill(-processGroup, SIGTERM)

        let deadline = DispatchTime.now() + .milliseconds(400)
        while DispatchTime.now() < deadline {
            if kill(-processGroup, 0) != 0 && errno == ESRCH {
                break
            }
            Thread.sleep(forTimeInterval: 0.02)
        }

        if kill(-processGroup, 0) == 0 || errno == EPERM {
            _ = kill(-processGroup, SIGKILL)
        }
    }

    private func updateWaitStatus(options: Int32) {
        guard waitStatus == nil else {
            return
        }

        var status: Int32 = 0
        while true {
            let result = waitpid(processIdentifier, &status, options)
            if result == processIdentifier {
                waitStatus = status
                return
            }
            if result == 0 {
                return
            }
            if result < 0 && errno == EINTR {
                continue
            }
            if result < 0 && errno == ECHILD {
                waitStatus = 0
            }
            return
        }
    }

    private static func decodedTerminationStatus(_ status: Int32) -> Int32 {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : signal
    }

    private static func makeCStringArray(_ values: [String]) -> [UnsafeMutablePointer<CChar>?] {
        values.map { strdup($0) } + [nil]
    }

    private static func freeCStringArray(_ values: [UnsafeMutablePointer<CChar>?]) {
        for case let value? in values {
            free(value)
        }
    }

    private static func spawnError(_ code: Int32, executable: String) -> AppError {
        AppError(message: "Failed to run command: \(executable) - \(String(cString: strerror(code)))")
    }
}

private final class PipeOutputCollector: @unchecked Sendable {
    private static let readChunkSize = 64 * 1024
    private static let pollTimeoutMilliseconds: Int32 = 100

    private let fileHandle: FileHandle
    private let fileDescriptor: Int32
    private let maxBytes: Int
    private let queue = DispatchQueue(label: "com.ntfsaccess.shell-output", qos: .utility)
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var retainedData = Data()
    private var totalBytes = 0
    private var stopRequested = false

    init(fileHandle: FileHandle, maxBytes: Int) throws {
        self.fileHandle = fileHandle
        self.fileDescriptor = fileHandle.fileDescriptor
        self.maxBytes = maxBytes

        guard fileDescriptor >= 0 else {
            throw AppError(message: "Failed to access command output pipe")
        }

        let currentFlags = fcntl(fileDescriptor, F_GETFL)
        guard currentFlags >= 0,
              fcntl(fileDescriptor, F_SETFL, currentFlags | O_NONBLOCK) == 0 else {
            throw AppError(message: "Failed to configure command output pipe")
        }
    }

    func start() {
        group.enter()
        queue.async { [self] in
            defer { group.leave() }
            drain()
        }
    }

    func stop() {
        lock.lock()
        stopRequested = true
        lock.unlock()
    }

    @discardableResult
    func wait(timeout: TimeInterval) -> Bool {
        group.wait(timeout: .now() + max(0, timeout)) == .success
    }

    @discardableResult
    func wait(until deadline: DispatchTime) -> Bool {
        group.wait(timeout: deadline) == .success
    }

    func resultString() -> String {
        lock.lock()
        let data = retainedData
        let totalBytes = totalBytes
        lock.unlock()

        let output = String(decoding: data, as: UTF8.self)
        guard totalBytes > data.count else {
            return output
        }

        let omittedBytes = totalBytes - data.count
        return output + "\n[output truncated: \(omittedBytes) bytes omitted]\n"
    }

    private func drain() {
        var buffer = [UInt8](repeating: 0, count: Self.readChunkSize)

        while !shouldStop() {
            var descriptor = pollfd(
                fd: fileDescriptor,
                events: Int16(POLLIN | POLLHUP | POLLERR),
                revents: 0
            )
            let pollResult = Darwin.poll(&descriptor, 1, Self.pollTimeoutMilliseconds)

            if pollResult < 0 {
                if errno == EINTR {
                    continue
                }
                return
            }
            if pollResult == 0 {
                continue
            }
            if descriptor.revents & Int16(POLLNVAL) != 0 {
                return
            }
            if descriptor.revents & Int16(POLLIN | POLLHUP | POLLERR) == 0 {
                continue
            }

            while !shouldStop() {
                let readCount = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
                    guard let baseAddress = rawBuffer.baseAddress else {
                        return 0
                    }
                    return Darwin.read(fileDescriptor, baseAddress, rawBuffer.count)
                }

                if readCount > 0 {
                    append(Data(buffer[0..<readCount]))
                    continue
                }
                if readCount == 0 {
                    return
                }
                if errno == EINTR {
                    continue
                }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                return
            }
        }
    }

    private func shouldStop() -> Bool {
        lock.lock()
        let stopRequested = stopRequested
        lock.unlock()
        return stopRequested
    }

    private func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }

        let (newTotalBytes, overflow) = totalBytes.addingReportingOverflow(chunk.count)
        totalBytes = overflow ? Int.max : newTotalBytes
        let remainingCapacity = maxBytes - retainedData.count
        guard remainingCapacity > 0 else {
            return
        }

        retainedData.append(contentsOf: chunk.prefix(remainingCapacity))
    }
}

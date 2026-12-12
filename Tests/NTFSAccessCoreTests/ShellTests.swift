@testable import NTFSAccessCore
import Darwin
import XCTest

final class ShellTests: XCTestCase {
    func testInfiniteTimeoutDoesNotOverflowMonotonicDeadline() throws {
        let result = try Shell.run("/usr/bin/true", timeout: .infinity)

        XCTAssertEqual(result.status, 0)
    }

    func testLargeOutputOnBothStreamsIsDrainedAndTruncated() throws {
        let result = try Shell.run(
            "/usr/bin/perl",
            ["-e", "for (1..2048) { print 'O' x 1024; print STDERR 'E' x 1024; }"],
            timeout: 5
        )

        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.stdout.contains("[output truncated:"))
        XCTAssertTrue(result.stderr.contains("[output truncated:"))
        XCTAssertLessThanOrEqual(
            result.stdout.utf8.count,
            Shell.maxRetainedOutputBytesPerStream + 128
        )
        XCTAssertLessThanOrEqual(
            result.stderr.utf8.count,
            Shell.maxRetainedOutputBytesPerStream + 128
        )
    }

    func testExplicitDescriptorInheritanceSurvivesCloseOnExecDefault() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-shell-fd-\(UUID().uuidString)")
        try Data("descriptor-bound\n".utf8).write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }

        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }

        let result = try Shell.runChecked(
            "/bin/cat",
            ["/dev/fd/9"],
            timeout: 2,
            inheritedFileDescriptors: [
                ShellInheritedFileDescriptor(source: descriptor, destination: 9)
            ]
        )

        XCTAssertEqual(result.stdout, "descriptor-bound\n")
    }

    func testSameDescriptorInheritanceSurvivesCloseOnExecDefault() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-shell-same-fd-\(UUID().uuidString)")
        try Data("same-descriptor-bound\n".utf8).write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }

        let source = open(file.path, O_RDONLY | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(source, 0)
        defer { close(source) }
        let inheritedDescriptor = fcntl(source, F_DUPFD_CLOEXEC, 9)
        XCTAssertGreaterThanOrEqual(inheritedDescriptor, 9)
        defer { close(inheritedDescriptor) }

        let result = try Shell.runChecked(
            "/bin/cat",
            ["/dev/fd/\(inheritedDescriptor)"],
            timeout: 2,
            inheritedFileDescriptors: [
                ShellInheritedFileDescriptor(
                    source: inheritedDescriptor,
                    destination: inheritedDescriptor
                )
            ]
        )

        XCTAssertEqual(result.stdout, "same-descriptor-bound\n")
    }

    func testTimeoutTerminatesProcessGroupAndReapsLeader() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-shell-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let leaderPIDFile = temporaryDirectory.appendingPathComponent("leader-pid")
        let childPIDFile = temporaryDirectory.appendingPathComponent("child-pid")
        let script = temporaryDirectory.appendingPathComponent("ignore-term.sh")
        try """
        #!/bin/sh
        echo $$ > "$1"
        trap '' TERM
        /bin/sh -c 'trap "" TERM; echo $$ > "$1"; while :; do sleep 1; done' child "$2" &
        while :; do
          sleep 1
        done
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        XCTAssertThrowsError(
            try Shell.run("/bin/sh", [script.path, leaderPIDFile.path, childPIDFile.path], timeout: 0.2)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("timed out"))
        }

        let leaderPID = try readPID(from: leaderPIDFile)
        let childPID = try readPID(from: childPIDFile)
        defer {
            kill(leaderPID, SIGKILL)
            kill(childPID, SIGKILL)
        }

        eventually(timeout: 2) {
            !Self.processExists(leaderPID) && !Self.processExists(childPID)
        }
    }

    func testSuccessfulLeaderExitTerminatesSurvivingProcessGroupByDefault() throws {
        let fixture = try makeSuccessfulLeaderWithPersistentChildFixture()
        defer { fixture.cleanup() }

        let result = try Shell.run("/bin/sh", [fixture.script.path, fixture.childPIDFile.path], timeout: 2)
        let childPID = try readPID(from: fixture.childPIDFile)

        XCTAssertEqual(result.status, 0)
        eventually(timeout: 2) {
            !Self.processExists(childPID)
        }
    }

    func testSuccessfulLeaderExitCanExplicitlyAllowSurvivingProcessGroup() throws {
        let fixture = try makeSuccessfulLeaderWithPersistentChildFixture()
        defer { fixture.cleanup() }

        let result = try Shell.run(
            "/bin/sh",
            [fixture.script.path, fixture.childPIDFile.path],
            timeout: 2,
            launchPolicy: .allowSurvivingProcessGroupOnSuccess
        )
        let childPID = try readPID(from: fixture.childPIDFile)

        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(Self.processExists(childPID))
    }

    func testFailedLeaderExitTerminatesSurvivingProcessGroupEvenWhenSuccessMayPersist() throws {
        let fixture = try makeSuccessfulLeaderWithPersistentChildFixture(exitStatus: 9)
        defer { fixture.cleanup() }

        let result = try Shell.run(
            "/bin/sh",
            [fixture.script.path, fixture.childPIDFile.path],
            timeout: 2,
            launchPolicy: .allowSurvivingProcessGroupOnSuccess
        )
        let childPID = try readPID(from: fixture.childPIDFile)

        XCTAssertEqual(result.status, 9)
        eventually(timeout: 2) {
            !Self.processExists(childPID)
        }
    }

    private func makeSuccessfulLeaderWithPersistentChildFixture(exitStatus: Int32 = 0) throws -> (
        script: URL,
        childPIDFile: URL,
        cleanup: () -> Void
    ) {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfsaccess-shell-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        let childPIDFile = temporaryDirectory.appendingPathComponent("child-pid")
        let script = temporaryDirectory.appendingPathComponent("successful-leader.sh")
        try """
        #!/bin/sh
        /usr/bin/perl -e '$SIG{TERM} = "IGNORE"; open(my $fh, ">", $ARGV[0]) or die $!; print $fh "$$\\n"; close($fh); while (1) { select(undef, undef, undef, 1); }' "$1" </dev/null >/dev/null 2>&1 &
        while [ ! -s "$1" ]; do
          /bin/sleep 0.01
        done
        exit \(exitStatus)
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        return (script, childPIDFile, {
            if let childPID = try? self.readPID(from: childPIDFile) {
                kill(childPID, SIGKILL)
            }
            try? FileManager.default.removeItem(at: temporaryDirectory)
        })
    }

    private func readPID(from url: URL) throws -> pid_t {
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return pid
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw AppError(message: "Timed out waiting for child pid file")
    }

    private static func processExists(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    private func eventually(timeout: TimeInterval, predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() {
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertTrue(predicate())
    }
}

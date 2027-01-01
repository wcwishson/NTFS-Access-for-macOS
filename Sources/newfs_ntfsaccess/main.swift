import Foundation
import NTFSAccessCore

@main
struct NewFSNTFSAccessMain {
    static func main() {
        let invocation: ParsedArguments
        do {
            invocation = try parseArguments(Array(CommandLine.arguments.dropFirst()))
        } catch {
            if !error.localizedDescription.isEmpty {
                fputs("Error: \(error.localizedDescription)\n", stderr)
            }
            fputs(usage + "\n", stderr)
            exit(1)
        }

        do {
            let formatter = try FormatterInvocation(label: invocation.label, deviceArgument: invocation.deviceArgument)
            try formatter.run()
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static let usage = """
    usage: newfs_ntfsaccess [-v <volume name>] <device>

    Safety: device must be an unmounted, external, writable partition such as /dev/disk13s2.
    """

    private struct ParsedArguments {
        let label: String?
        let deviceArgument: String
    }

    private static func parseArguments(_ arguments: [String]) throws -> ParsedArguments {
        var label: String?
        var index = 0
        var positional: [String] = []

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-v":
                guard index + 1 < arguments.count else {
                    throw AppError(message: "Missing volume name after -v")
                }
                label = arguments[index + 1]
                index += 2
            case "--help", "-h":
                throw AppError(message: "")
            default:
                if argument.hasPrefix("-") {
                    throw AppError(message: "Unknown option: \(argument)")
                }
                positional.append(argument)
                index += 1
            }
        }

        guard positional.count == 1 else {
            throw AppError(message: "Expected exactly one device argument")
        }

        return ParsedArguments(label: label, deviceArgument: positional[0])
    }

    private struct FormatterInvocation {
        let label: String?
        let geometry: DiskDeviceGeometry

        init(label: String?, deviceArgument: String) throws {
            self.label = label?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.geometry = try DevicePathResolver.formatGeometry(for: deviceArgument)
            try DevicePathResolver.validateSafeFormatTarget(geometry)
        }

        func run() throws {
            guard let mkntfs = DependencyChecker.resolveMKNTFSPath() else {
                throw AppError(message: "mkntfs backend not found")
            }

            let target = try DevicePathResolver.openStableFormatTarget(for: geometry)
            let currentGeometry = try DevicePathResolver.formatGeometry(for: geometry.blockDevicePath)
            try DevicePathResolver.validateSafeFormatTarget(currentGeometry)
            guard geometry.hasSameFormatTarget(as: currentGeometry) else {
                throw AppError(
                    message: "Refusing to format because the target device identity or geometry changed before execution."
                )
            }
            try target.verifyMatches(currentGeometry)

            var arguments = [
                "-Q",
                "-s", "\(currentGeometry.sectorSize)"
            ]
            if let partitionStartSector = currentGeometry.partitionStartSector {
                arguments += ["-p", "\(partitionStartSector)"]
            }
            if let label, !label.isEmpty {
                arguments += ["-L", label]
            }
            arguments.append(target.inheritedPath)
            arguments.append("\(currentGeometry.totalSectors)")

            _ = try Shell.runChecked(
                mkntfs,
                arguments,
                timeout: 180,
                inheritedFileDescriptors: [
                    ShellInheritedFileDescriptor(
                        source: target.fileDescriptor,
                        destination: target.inheritedDescriptor
                    )
                ]
            )
            print("Created NTFS file system on \(currentGeometry.blockDevicePath)")
        }
    }
}

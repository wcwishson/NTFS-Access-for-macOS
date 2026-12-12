import Darwin
import Foundation

public enum MountPointSecurity {
    public static func prepareDirectory(
        at path: String,
        under mountRoot: String,
        requiredOwnerUID: uid_t = geteuid()
    ) throws {
        let rootURL = URL(fileURLWithPath: mountRoot, isDirectory: true).standardizedFileURL
        let mountURL = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let component = mountURL.lastPathComponent

        guard !component.isEmpty,
              component != ".",
              component != "..",
              mountURL.deletingLastPathComponent().path == rootURL.path else {
            throw AppError(message: "Mount point must be a direct child of \(rootURL.path): \(path)")
        }

        let rootDescriptor = Darwin.open(
            rootURL.path,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        )
        guard rootDescriptor >= 0 else {
            throw posixError("Unable to open mount root \(rootURL.path)")
        }
        defer { Darwin.close(rootDescriptor) }

        try requireDirectoryOwner(
            descriptor: rootDescriptor,
            path: rootURL.path,
            requiredOwnerUID: requiredOwnerUID
        )

        let createStatus = component.withCString { pointer in
            mkdirat(rootDescriptor, pointer, mode_t(0o755))
        }
        guard createStatus == 0 || errno == EEXIST else {
            throw posixError("Unable to create mount point \(mountURL.path)")
        }

        let mountDescriptor = component.withCString { pointer in
            openat(
                rootDescriptor,
                pointer,
                O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard mountDescriptor >= 0 else {
            throw posixError("Refusing unsafe mount point \(mountURL.path)")
        }
        defer { Darwin.close(mountDescriptor) }

        try requireDirectoryOwner(
            descriptor: mountDescriptor,
            path: mountURL.path,
            requiredOwnerUID: requiredOwnerUID
        )
        guard fchmod(mountDescriptor, mode_t(0o755)) == 0 else {
            throw posixError("Unable to set mount point permissions for \(mountURL.path)")
        }
    }

    private static func requireDirectoryOwner(
        descriptor: Int32,
        path: String,
        requiredOwnerUID: uid_t
    ) throws {
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else {
            throw posixError("Unable to inspect \(path)")
        }
        guard (metadata.st_mode & S_IFMT) == S_IFDIR else {
            throw AppError(message: "Refusing non-directory mount path: \(path)")
        }
        guard metadata.st_uid == requiredOwnerUID else {
            throw AppError(
                message: "Refusing mount path with unexpected owner uid \(metadata.st_uid): \(path)"
            )
        }
    }

    private static func posixError(_ message: String) -> AppError {
        AppError(message: "\(message): \(String(cString: strerror(errno)))")
    }
}

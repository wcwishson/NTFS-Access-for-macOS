import Foundation

public struct MountConfiguration {
    public let mountRoot: String
    public let additionalOptions: [String]
    public let durabilityMode: MountDurabilityMode

    public init(
        mountRoot: String = "/Volumes",
        additionalOptions: [String] = [],
        durabilityMode: MountDurabilityMode = MountDurabilityMode.defaultMode
    ) {
        self.mountRoot = mountRoot
        self.additionalOptions = additionalOptions
        self.durabilityMode = durabilityMode
    }

    public func mountPoint(for volume: DiskVolume) -> String {
        let stableName = "NTFSAccess-\(sanitizeVolumeName(volume.stableIdentity))"
        return "\(mountRoot)/\(stableName)"
    }

    public func isManagedMountPoint(_ path: String?) -> Bool {
        guard let path, !path.isEmpty else {
            return false
        }

        let rootURL = URL(fileURLWithPath: mountRoot, isDirectory: true).standardizedFileURL
        let mountURL = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        return mountURL.deletingLastPathComponent().path == rootURL.path
            && mountURL.lastPathComponent.hasPrefix("NTFSAccess-")
    }

    public func readWriteOptionSets(for volume: DiskVolume, user: ConsoleUser) -> [[String]] {
        readWriteOptionSets(user: user, volumeName: volume.volumeName)
    }

    public func readWriteOptionSets(user: ConsoleUser, volumeName: String?) -> [[String]] {
        let finderCompatible = ["allow_other", "defer_permissions"]
        let named = finderCompatible + volumeOption(for: volumeName)
        let localNamed = named + ["local"]
        // Native streams and AppleDouble are not interchangeable for existing Mac metadata.
        let appleDoubleExtended = localNamed + extendedWritableOptions(
            xattrOptions: ["auto_xattr"]
        )

        return uniqueOptionSets(
            [appleDoubleExtended, localNamed, named, finderCompatible]
                // Valid device flushes can exceed 60 seconds; retain the deadline on fallback.
                .map { $0 + ["daemon_timeout=180"] }
                .map(withAdditionalOptions)
        )
    }

    public func readOnlyOptionSets(for volume: DiskVolume, user: ConsoleUser) -> [[String]] {
        readOnlyOptionSets(user: user, volumeName: volume.volumeName)
    }

    public func readOnlyOptionSets(user: ConsoleUser, volumeName: String?) -> [[String]] {
        let base = baseOwnershipOptions(for: user)
        let finderCompatible = base + ["allow_other", "ro"]
        let named = finderCompatible + volumeOption(for: volumeName)
        let localNamed = named + ["local"]
        let extended = localNamed + ["noatime"]
        let minimal = base + ["ro"]

        return uniqueOptionSets(
            [localNamed, extended, named, finderCompatible, minimal].map(withAdditionalOptions)
        )
    }

    public func readWriteOptions(for volume: DiskVolume, user: ConsoleUser) -> [String] {
        readWriteOptionSets(for: volume, user: user).first ?? []
    }

    public func withDurabilityMode(_ mode: MountDurabilityMode) -> MountConfiguration {
        MountConfiguration(
            mountRoot: mountRoot,
            additionalOptions: additionalOptions,
            durabilityMode: mode
        )
    }

    private func baseOwnershipOptions(for user: ConsoleUser) -> [String] {
        [
            "uid=\(user.uid)",
            "gid=\(user.gid)",
            "umask=022"
        ]
    }

    private func volumeOption(for volumeName: String?) -> [String] {
        guard let sanitized = sanitizeOptionValue(volumeName) else {
            return []
        }
        return ["volname=\(sanitized)"]
    }

    private func withAdditionalOptions(_ options: [String]) -> [String] {
        var merged = options
        var indexByKey: [String: Int] = [:]
        for (index, option) in merged.enumerated() {
            indexByKey[optionKey(option)] = index
        }

        for option in additionalOptions {
            let key = optionKey(option)
            guard !key.isEmpty else {
                continue
            }
            if let index = indexByKey[key] {
                merged[index] = option
            } else {
                indexByKey[key] = merged.count
                merged.append(option)
            }
        }
        return merged
    }

    private func extendedWritableOptions(xattrOptions: [String]) -> [String] {
        var options = xattrOptions + [
            "auto_cache",
            "big_writes",
            "noatime"
        ]
        switch durabilityMode {
        case .performance:
            options.append(contentsOf: ["nosyncwrites", "nosynconclose"])
        case .balanced:
            options.append("nosyncwrites")
        case .conservative:
            break
        }
        options.append("iosize=1048576")
        return options
    }

    public func sanitizeVolumeName(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_. ")
        let scalars = raw.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) ? Character(scalar) : "_"
        }

        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "NTFS-Volume" : cleaned
    }

    private func sanitizeOptionValue(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        // The display label travels in a single argv value. Keep spaces and
        // Unicode, but never let a label escape into another FUSE option.
        let reserved = CharacterSet(charactersIn: ",/\\:")
            .union(.controlCharacters).union(.newlines)
        let label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: reserved).joined(separator: "_")
        return label.isEmpty || label == "." || label == ".." ? "NTFS-Volume" : label
    }

    private func optionKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = trimmed.firstIndex(of: "=") else {
            return trimmed.lowercased()
        }
        return trimmed[..<separator]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func uniqueOptionSets(_ sets: [[String]]) -> [[String]] {
        var seen = Set<String>()
        return sets.filter { options in
            let key = options.joined(separator: ",")
            return seen.insert(key).inserted
        }
    }
}

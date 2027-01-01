import Foundation

/// One state machine shared by the sidebar, settings and both app menus.
@MainActor
package final class UpdateController {
    package enum Phase: Equatable {
        case idle, checking, downloading(Int), ready(String), installing(String), retry
        package var busy: Bool {
            switch self {
            case .checking, .downloading, .installing: true
            default: false
            }
        }
    }

    package private(set) var phase = Phase.idle { didSet { changed?() } }
    package var status: String? { didSet { changed?() } }
    package var changed: (() -> Void)?
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private var background = false
    private let cached: @Sendable () async -> String?
    private let discover: @Sendable () async throws -> ReleaseCheck
    private let prepare: @Sendable (ReleaseCheck, @escaping @Sendable (Int) -> Void) async throws -> String
    private let install: @Sendable (String) async throws -> Void

    package init(defaults: UserDefaults,
                 cached: @escaping @Sendable () async -> String? = { await SignedUpdate.cached()?.version },
                 discover: @escaping @Sendable () async throws -> ReleaseCheck = ReleaseCheck.latestRelease,
                 prepare: @escaping @Sendable (ReleaseCheck, @escaping @Sendable (Int) -> Void) async throws -> String = {
                     try await SignedUpdate.prepare($0, progress: $1).version
                 },
                 install: @escaping @Sendable (String) async throws -> Void = UpdateInstallation.install) {
        self.defaults = defaults
        self.cached = cached
        self.discover = discover
        self.prepare = prepare
        self.install = install
    }

    package func restore() {
        Task {
            if let version = await cached(), phase == .idle { phase = .ready(version) }
        }
    }

    package func automaticChanged(enabled: Bool) {
        if enabled { check(manual: false, automatic: true) }
        else if background { task?.cancel() }
    }

    package func check(manual: Bool, automatic: Bool) {
        let last = defaults.object(forKey: "LastReleaseCheck") as? Date
        guard !phase.busy, manual || ReleaseCheck.due(enabled: automatic, lastAttempt: last) else { return }
        let previous = phase
        status = nil
        phase = .checking
        background = !manual
        task = Task { [self] in
            defer { task = nil; background = false }
            do {
                let release = try await discover()
                try Task.checkCancellation()
                if release.available {
                    phase = .downloading(0)
                    let version = try await prepare(release) { [weak self] percent in
                        Task { @MainActor in
                            guard let self, case let .downloading(old) = self.phase, percent > old else { return }
                            self.phase = .downloading(percent)
                        }
                    }
                    try Task.checkCancellation()
                    guard version == release.latest else { throw UpdateError.signature }
                    phase = .ready(version)
                } else {
                    phase = .idle
                    status = "Up to date"
                }
                defaults.set(Date(), forKey: "LastReleaseCheck")
            } catch {
                if Task.isCancelled { phase = previous; return }
                if case .downloading = phase {
                    status = (error as? UpdateError ?? .download).rawValue
                    phase = .retry
                } else {
                    status = "Could not check for updates."
                    if let version = await cached() { phase = .ready(version) }
                    else { phase = previous }
                }
            }
        }
    }

    package func restart() {
        guard case let .ready(version) = phase else { return }
        status = nil
        phase = .installing(version)
        task = Task { [self] in
            defer { task = nil }
            do {
                try await install(version)
                phase = .idle
            } catch {
                let problem = error as? UpdateError ?? .installation
                status = problem.rawValue
                phase = problem == .signature ? .retry : .ready(version)
            }
        }
    }
}

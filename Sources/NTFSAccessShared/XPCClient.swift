import Foundation

public final class XPCClient {
    private let connectionFactory: () -> NSXPCConnection
    private let connectionLock = NSLock()
    private var connection: NSXPCConnection?

    public init() {
        self.connectionFactory = {
            NSXPCConnection(machServiceName: XPCConstants.machServiceName, options: .privileged)
        }
        self.connection = nil
        self.connection = makeConnection()
    }

    init(connectionFactory: @escaping () -> NSXPCConnection) {
        self.connectionFactory = connectionFactory
        self.connection = nil
        self.connection = makeConnection()
    }

    deinit {
        connectionLock.lock()
        let connection = self.connection
        self.connection = nil
        connectionLock.unlock()
        connection?.invalidate()
    }

    public func getDashboardState(completion: @escaping (Result<DashboardStateDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.getDashboardState { state in
            completion(.success(state))
        }
    }

    public func getServiceState(completion: @escaping (Result<ServiceStateDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.getServiceState { state in
            completion(.success(state))
        }
    }

    public func getVolumeStates(completion: @escaping (Result<[VolumeStateDTO], Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.getVolumeStates { states in
            completion(.success(states))
        }
    }

    public func scanNow(completion: @escaping (Result<OperationResultDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.scanNow { result in
            completion(.success(result))
        }
    }

    public func scanNowBlocking(completion: @escaping (Result<OperationResultDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.scanNowBlocking { result in
            completion(.success(result))
        }
    }

    public func retryMounts(completion: @escaping (Result<OperationResultDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.retryMounts { result in
            completion(.success(result))
        }
    }

    public func retryMountsBlocking(completion: @escaping (Result<OperationResultDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.retryMountsBlocking { result in
            completion(.success(result))
        }
    }

    public func repairVolume(
        stableIdentity: String,
        action: VolumeRecoveryActionRaw,
        completion: @escaping (Result<OperationResultDTO, Error>) -> Void
    ) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.repairVolume(stableIdentity: stableIdentity, actionRawValue: action.rawValue) { result in
            completion(.success(result))
        }
    }

    public func ejectVolume(
        stableIdentity: String,
        completion: @escaping (Result<OperationResultDTO, Error>) -> Void
    ) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.ejectVolume(stableIdentity: stableIdentity) { result in
            completion(.success(result))
        }
    }

    public func ejectDrive(stableIdentity: String, token: String,
                           completion: @escaping (Result<OperationResultDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }
        proxy.ejectDrive(stableIdentity: stableIdentity, token: token) { completion(.success($0)) }
    }

    public func setNotificationsEnabled(_ enabled: Bool, completion: @escaping (Result<OperationResultDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.setNotificationsEnabled(enabled) { result in
            completion(.success(result))
        }
    }

    public func setDurabilityMode(_ mode: MountDurabilityModeRaw, completion: @escaping (Result<OperationResultDTO, Error>) -> Void) {
        guard let proxy = proxy(completion: completion) else {
            completion(.failure(XPCClientError.proxyUnavailable))
            return
        }

        proxy.setDurabilityMode(mode.rawValue) { result in
            completion(.success(result))
        }
    }

    public func getServiceStateSync(timeout: TimeInterval = 5) throws -> ServiceStateDTO {
        try sync(timeout: timeout, getServiceState)
    }

    public func getDashboardStateSync(timeout: TimeInterval = 5) throws -> DashboardStateDTO {
        try sync(timeout: timeout, getDashboardState)
    }

    public func getVolumeStatesSync(timeout: TimeInterval = 5) throws -> [VolumeStateDTO] {
        try sync(timeout: timeout, getVolumeStates)
    }

    public func scanNowSync(timeout: TimeInterval = 60) throws -> OperationResultDTO {
        try sync(timeout: timeout, scanNow)
    }

    public func scanNowBlockingSync(timeout: TimeInterval = 120) throws -> OperationResultDTO {
        try sync(timeout: timeout, scanNowBlocking)
    }

    public func retryMountsSync(timeout: TimeInterval = 180) throws -> OperationResultDTO {
        try sync(timeout: timeout, retryMounts)
    }

    public func retryMountsBlockingSync(timeout: TimeInterval = 180) throws -> OperationResultDTO {
        try sync(timeout: timeout, retryMountsBlocking)
    }

    public func repairVolumeSync(
        stableIdentity: String,
        action: VolumeRecoveryActionRaw,
        timeout: TimeInterval = 180
    ) throws -> OperationResultDTO {
        try sync(timeout: timeout) { completion in
            repairVolume(stableIdentity: stableIdentity, action: action, completion: completion)
        }
    }

    // Allow the 300-second natural worker exit wait plus detach/confirmation.
    public func ejectVolumeSync(
        stableIdentity: String,
        timeout: TimeInterval = 360
    ) throws -> OperationResultDTO {
        try sync(timeout: timeout) { completion in
            ejectVolume(stableIdentity: stableIdentity, completion: completion)
        }
    }

    public func ejectDriveSync(stableIdentity: String, token: String,
                               timeout: TimeInterval = 360) throws -> OperationResultDTO {
        try sync(timeout: timeout) { completion in
            ejectDrive(stableIdentity: stableIdentity, token: token, completion: completion)
        }
    }

    public func setNotificationsEnabledSync(_ enabled: Bool, timeout: TimeInterval = 5) throws -> OperationResultDTO {
        try sync(timeout: timeout) { completion in
            setNotificationsEnabled(enabled, completion: completion)
        }
    }

    public func setDurabilityModeSync(_ mode: MountDurabilityModeRaw, timeout: TimeInterval = 5) throws -> OperationResultDTO {
        try sync(timeout: timeout) { completion in
            setDurabilityMode(mode, completion: completion)
        }
    }

    package func installSignedUpdate(_ identifier: UUID, version: String, approval: Data) throws -> OperationResultDTO {
        try sync(timeout: 180) { completion in
            guard let proxy = proxy(completion: completion) else {
                completion(.failure(XPCClientError.proxyUnavailable))
                return
            }
            proxy.installSignedUpdate(identifier.uuidString, version: version, approval: approval) {
                completion(.success($0))
            }
        }
    }

    private func sync<T>(timeout: TimeInterval, _ invoke: (@escaping (Result<T, Error>) -> Void) -> Void) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        var output: Result<T, Error> = .failure(XPCClientError.timeout)

        invoke { result in
            output = result
            semaphore.signal()
        }

        let waitResult = semaphore.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            throw XPCClientError.timeout
        }

        return try output.get()
    }

    private func makeConnection() -> NSXPCConnection {
        let connection = connectionFactory()
        connection.remoteObjectInterface = XPCInterfaceFactory.make()
        connection.interruptionHandler = { [weak self, weak connection] in
            self?.resetConnection(connection)
        }
        connection.invalidationHandler = { [weak self, weak connection] in
            self?.resetConnection(connection)
        }
        connection.resume()
        return connection
    }

    private func currentConnection() -> NSXPCConnection {
        connectionLock.lock()
        defer { connectionLock.unlock() }
        if let connection {
            return connection
        }
        let connection = makeConnection()
        self.connection = connection
        return connection
    }

    private func resetConnection(_ failedConnection: NSXPCConnection?) {
        guard let failedConnection else {
            return
        }
        connectionLock.lock()
        guard connection === failedConnection else {
            connectionLock.unlock()
            return
        }
        connection = nil
        connectionLock.unlock()
        failedConnection.invalidate()
    }

    private func proxy<T>(
        completion: @escaping (Result<T, Error>) -> Void
    ) -> NTFSAccessXPCProtocol? {
        let connection = currentConnection()
        return connection.remoteObjectProxyWithErrorHandler { [weak self, weak connection] error in
            self?.resetConnection(connection)
            completion(.failure(error))
        } as? NTFSAccessXPCProtocol
    }
}

public enum XPCClientError: LocalizedError {
    case proxyUnavailable
    case timeout

    public var errorDescription: String? {
        switch self {
        case .proxyUnavailable:
            return "XPC proxy unavailable"
        case .timeout:
            return "XPC request timed out"
        }
    }
}

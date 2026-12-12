public struct AppLaunchConfiguration: Equatable, Sendable {
    public let startWithMacEnabled: Bool
    public let startMinimized: Bool

    public init(startWithMacEnabled: Bool, startMinimized: Bool) {
        self.startWithMacEnabled = startWithMacEnabled
        self.startMinimized = startWithMacEnabled && startMinimized
    }

    public func settingStartWithMacEnabled(_ enabled: Bool) -> AppLaunchConfiguration {
        AppLaunchConfiguration(
            startWithMacEnabled: enabled,
            startMinimized: enabled && startMinimized
        )
    }

    public func settingStartMinimized(_ enabled: Bool) -> AppLaunchConfiguration {
        AppLaunchConfiguration(
            startWithMacEnabled: startWithMacEnabled || enabled,
            startMinimized: enabled
        )
    }
}

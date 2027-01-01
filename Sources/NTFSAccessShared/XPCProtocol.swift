import Foundation

@objc
public protocol NTFSAccessXPCProtocol {
    // Read-only status calls. These must not change mount daemon state.
    func getDashboardState(_ reply: @escaping (DashboardStateDTO) -> Void)
    func getServiceState(_ reply: @escaping (ServiceStateDTO) -> Void)
    func getVolumeStates(_ reply: @escaping ([VolumeStateDTO]) -> Void)

    // Mutating calls. The privileged daemon authorizes these from the
    // NSXPCConnection identity; clients must not provide their own identity.
    func installSignedUpdate(_ identifier: String, version: String, approval: Data, reply: @escaping (OperationResultDTO) -> Void)
    func scanNow(_ reply: @escaping (OperationResultDTO) -> Void)
    func scanNowBlocking(_ reply: @escaping (OperationResultDTO) -> Void)
    func retryMounts(_ reply: @escaping (OperationResultDTO) -> Void)
    func retryMountsBlocking(_ reply: @escaping (OperationResultDTO) -> Void)
    func repairVolume(stableIdentity: String, actionRawValue: String, reply: @escaping (OperationResultDTO) -> Void)
    func ejectVolume(stableIdentity: String, reply: @escaping (OperationResultDTO) -> Void)
    func ejectDrive(stableIdentity: String, token: String, reply: @escaping (OperationResultDTO) -> Void)
    func setNotificationsEnabled(_ enabled: Bool, reply: @escaping (OperationResultDTO) -> Void)
    func setDurabilityMode(_ modeRawValue: String, reply: @escaping (OperationResultDTO) -> Void)
}

public enum XPCInterfaceFactory {
    public static func make() -> NSXPCInterface {
        let interface = NSXPCInterface(with: NTFSAccessXPCProtocol.self)
        let volumeStateReplyClasses = NSSet(array: [NSArray.self, VolumeStateDTO.self]) as! Set<AnyHashable>
        interface.setClasses(
            volumeStateReplyClasses,
            for: #selector(NTFSAccessXPCProtocol.getVolumeStates(_:)),
            argumentIndex: 0,
            ofReply: true
        )
        let serviceStateReplyClasses = NSSet(array: [ServiceStateDTO.self]) as! Set<AnyHashable>
        interface.setClasses(
            serviceStateReplyClasses,
            for: #selector(NTFSAccessXPCProtocol.getServiceState(_:)),
            argumentIndex: 0,
            ofReply: true
        )
        let dashboardReplyClasses = NSSet(array: [
            DashboardStateDTO.self,
            ServiceStateDTO.self,
            NSArray.self,
            VolumeStateDTO.self
        ]) as! Set<AnyHashable>
        interface.setClasses(
            dashboardReplyClasses,
            for: #selector(NTFSAccessXPCProtocol.getDashboardState(_:)),
            argumentIndex: 0,
            ofReply: true
        )
        let operationResultReplyClasses = NSSet(array: [OperationResultDTO.self]) as! Set<AnyHashable>
        let operationSelectors: [Selector] = [
            #selector(NTFSAccessXPCProtocol.installSignedUpdate(_:version:approval:reply:)),
            #selector(NTFSAccessXPCProtocol.scanNow(_:)),
            #selector(NTFSAccessXPCProtocol.scanNowBlocking(_:)),
            #selector(NTFSAccessXPCProtocol.retryMounts(_:)),
            #selector(NTFSAccessXPCProtocol.retryMountsBlocking(_:)),
            #selector(NTFSAccessXPCProtocol.repairVolume(stableIdentity:actionRawValue:reply:)),
            #selector(NTFSAccessXPCProtocol.ejectVolume(stableIdentity:reply:)),
            #selector(NTFSAccessXPCProtocol.ejectDrive(stableIdentity:token:reply:)),
            #selector(NTFSAccessXPCProtocol.setNotificationsEnabled(_:reply:)),
            #selector(NTFSAccessXPCProtocol.setDurabilityMode(_:reply:))
        ]
        for selector in operationSelectors {
            interface.setClasses(
                operationResultReplyClasses,
                for: selector,
                argumentIndex: 0,
                ofReply: true
            )
        }
        return interface
    }
}

#include "CNVMeInfo.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <string.h>

NTFSDiskIdentity NTFSReadNVMeIdentity(uint32_t service) {
    NTFSDiskIdentity result = {0};
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(service, kIONVMeSMARTUserClientTypeID,
                                          kIOCFPlugInInterfaceID, &plugin, &score) != kIOReturnSuccess ||
        !plugin) return result;

    IONVMeSMARTInterface **nvme = NULL;
    HRESULT status = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID),
                                               (LPVOID *)&nvme);
    if (status == S_OK && nvme) {
        NVMeIdentifyControllerStruct identity = {0};
        _Static_assert(sizeof(identity) == 4096, "NVMe controller identify size");
        if ((*nvme)->GetIdentifyData && (*nvme)->GetIdentifyData(nvme, &identity, 0) == kIOReturnSuccess) {
            memcpy(result.model, identity.MODEL_NUMBER, sizeof(identity.MODEL_NUMBER));
            memcpy(result.firmware, identity.FW_REVISION, sizeof(identity.FW_REVISION));
        }
        (*nvme)->Release(nvme);
    }
    IODestroyPlugInInterface(plugin);
    return result;
}

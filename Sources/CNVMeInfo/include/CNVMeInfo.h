#pragma once

#include <stdint.h>

// Fixed-width ASCII fields from Identify Controller. Deliberately omit the
// serial number and other persistent device identifiers.
typedef struct {
    char model[41];
    char firmware[9];
} NTFSDiskIdentity;

NTFSDiskIdentity NTFSReadNVMeIdentity(uint32_t service);

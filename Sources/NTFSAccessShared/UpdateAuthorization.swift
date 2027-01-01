import Foundation
import Security

/// A short-lived administrator approval for one interactive software update.
/// Transfer only the external form over the authenticated local connection.
package enum UpdateAuthorization {
    package enum Failure: Error { case cancelled, denied }

    private static func check(_ reference: AuthorizationRef, interactive: Bool) -> OSStatus {
        "system.privilege.admin".withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { items in
                var rights = AuthorizationRights(count: 1, items: items)
                let flags: AuthorizationFlags = interactive ? [.interactionAllowed, .extendRights] : []
                return AuthorizationCopyRights(reference, &rights, nil, flags, nil)
            }
        }
    }

    package static func withApproval<T>(_ body: (Data) throws -> T) throws -> T {
        var handle: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &handle) == errAuthorizationSuccess, let handle
        else { throw Failure.denied }
        defer { AuthorizationFree(handle, [.destroyRights]) }
        let result = check(handle, interactive: true)
        if result == errAuthorizationCanceled { throw Failure.cancelled }
        var form = AuthorizationExternalForm()
        guard result == errAuthorizationSuccess, AuthorizationMakeExternalForm(handle, &form) == errAuthorizationSuccess
        else { throw Failure.denied }
        return try body(withUnsafeBytes(of: &form) { Data($0) })
    }

    package static func authorized(_ bytes: Data) -> Bool {
        var form = AuthorizationExternalForm()
        guard bytes.count == MemoryLayout.size(ofValue: form) else { return false }
        _ = withUnsafeMutableBytes(of: &form) { bytes.copyBytes(to: $0) }
        var handle: AuthorizationRef?
        guard AuthorizationCreateFromExternalForm(&form, &handle) == errAuthorizationSuccess, let handle
        else { return false }
        defer { AuthorizationFree(handle, []) }
        return check(handle, interactive: false) == errAuthorizationSuccess
    }
}

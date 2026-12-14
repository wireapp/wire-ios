import Foundation
import Security

var keychain: SecKeychain?
let opened = SecKeychainOpen(CommandLine.arguments[1], &keychain)
print("Signing diagnostic: keychain_open=\(opened)")
if let keychain = keychain {
    var status = SecKeychainStatus()
    let result = SecKeychainGetStatus(keychain, &status)
    print("Signing diagnostic: keychain_status=\(result), unlocked=\((status & kSecUnlockStateStatus) != 0)")
    let query: [CFString: Any] = [
        kSecClass: kSecClassIdentity,
        kSecMatchSearchList: [keychain],
        kSecReturnRef: true,
        kSecMatchLimit: kSecMatchLimitOne
    ]
    var item: CFTypeRef?
    let found = SecItemCopyMatching(query as CFDictionary, &item)
    print("Signing diagnostic: identity_lookup=\(found)")
    if found == errSecSuccess, let item = item {
        let identity = item as! SecIdentity
        var key: SecKey?
        let copied = SecIdentityCopyPrivateKey(identity, &key)
        print("Signing diagnostic: private_key_lookup=\(copied)")
        if let key = key {
            var owner: SecKeychain?
            let ownerStatus = SecKeychainItemCopyKeychain(unsafeBitCast(key, to: SecKeychainItem.self), &owner)
            print("Signing diagnostic: key_owner_lookup=\(ownerStatus), key_is_owned=\(owner.map { CFEqual($0, keychain) } ?? false)")
        }
    }
}
var session = SecuritySessionId()
var attributes = SessionAttributeBits()
let sessionStatus = SessionGetInfo(callerSecuritySession, &session, &attributes)
print("Signing diagnostic: session_status=\(sessionStatus), session_attributes=\(attributes)")

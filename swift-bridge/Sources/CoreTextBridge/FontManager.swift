import CoreText
import CoreTextABI
import Dispatch
import Foundation

private func fontManagerScope(_ raw: UInt32) -> CTFontManagerScope? {
    switch raw {
    case 1: return kCTFontManagerScopeProcess
    case 2: return kCTFontManagerScopePersistent
    case 3:
        #if os(macOS)
        return kCTFontManagerScopeSession
        #else
        return nil
        #endif
    default: return kCTFontManagerScopeNone
    }
}

private func fontDescriptors(from urlPath: String) -> [CTFontDescriptor] {
    let url = URL(fileURLWithPath: urlPath) as CFURL
    return typedArray(CTFontManagerCreateFontDescriptorsFromURL(url))
}

@_cdecl("ct_font_manager_copy_available_postscript_names")
public func ct_font_manager_copy_available_postscript_names() -> UnsafeMutablePointer<CoreTextValue>? {
    let names = (CTFontManagerCopyAvailablePostScriptNames() as NSArray) as? [String] ?? []
    return binaryResult(names as CFArray)
}

@_cdecl("ct_font_manager_copy_available_font_family_names")
public func ct_font_manager_copy_available_font_family_names() -> UnsafeMutablePointer<CoreTextValue>? {
    let names = (CTFontManagerCopyAvailableFontFamilyNames() as NSArray) as? [String] ?? []
    return binaryResult(names as CFArray)
}

@_cdecl("ct_font_manager_copy_available_font_urls")
public func ct_font_manager_copy_available_font_urls() -> UnsafeMutablePointer<CoreTextValue>? {
    #if os(macOS)
    let urls = ((CTFontManagerCopyAvailableFontURLs() as NSArray?) ?? [])
        .compactMap { ($0 as? URL)?.path }
    return binaryResult(urls as CFArray)
    #else
    return nil
    #endif
}

@_cdecl("ct_font_manager_get_descriptor_count_for_url")
public func ct_font_manager_get_descriptor_count_for_url(_ urlPath: UnsafePointer<CChar>?) -> Int {
    guard let urlPath = stringFromCString(urlPath) else { return 0 }
    return fontDescriptors(from: urlPath).count
}

@_cdecl("ct_font_manager_copy_descriptors_from_url")
public func ct_font_manager_copy_descriptors_from_url(
    _ urlPath: UnsafePointer<CChar>?,
    _ buffer: UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
    _ capacity: Int
) -> Int {
    guard let urlPath = stringFromCString(urlPath) else { return 0 }
    return fillBoxedArray(fontDescriptors(from: urlPath), buffer: buffer, capacity: capacity)
}

@_cdecl("ct_font_manager_is_supported_font")
public func ct_font_manager_is_supported_font(_ urlPath: UnsafePointer<CChar>?) -> Bool {
    guard let urlPath = stringFromCString(urlPath) else { return false }
    #if os(macOS)
    return CTFontManagerIsSupportedFont(URL(fileURLWithPath: urlPath) as CFURL)
    #else
    return !fontDescriptors(from: urlPath).isEmpty
    #endif
}

@_cdecl("ct_font_manager_register_fonts_for_url")
public func ct_font_manager_register_fonts_for_url(
    _ urlPath: UnsafePointer<CChar>?,
    _ scope: UInt32,
    _ errorOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Bool {
    guard let urlPath = stringFromCString(urlPath) else { return false }
    guard let scope = fontManagerScope(scope) else { return false }
    var error: Unmanaged<CFError>?
    let ok = CTFontManagerRegisterFontsForURL(
        URL(fileURLWithPath: urlPath) as CFURL,
        scope,
        &error
    )
    errorOut?.pointee = duplicateCString(error?.takeRetainedValue().localizedDescription)
    return ok
}

@_cdecl("ct_font_manager_unregister_fonts_for_url")
public func ct_font_manager_unregister_fonts_for_url(
    _ urlPath: UnsafePointer<CChar>?,
    _ scope: UInt32,
    _ errorOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Bool {
    guard let urlPath = stringFromCString(urlPath) else { return false }
    guard let scope = fontManagerScope(scope) else { return false }
    var error: Unmanaged<CFError>?
    let ok = CTFontManagerUnregisterFontsForURL(
        URL(fileURLWithPath: urlPath) as CFURL,
        scope,
        &error
    )
    errorOut?.pointee = duplicateCString(error?.takeRetainedValue().localizedDescription)
    return ok
}

#if os(macOS)
@_cdecl("ct_font_manager_get_scope_for_url")
public func ct_font_manager_get_scope_for_url(_ urlPath: UnsafePointer<CChar>?) -> UInt32 {
    guard let urlPath = stringFromCString(urlPath) else { return 0 }
    return CTFontManagerGetScopeForURL(URL(fileURLWithPath: urlPath) as CFURL).rawValue
}

@_cdecl("ct_font_manager_get_auto_activation_setting")
public func ct_font_manager_get_auto_activation_setting(_ bundleIdentifier: UnsafePointer<CChar>?) -> UInt32 {
    let bundleIdentifier = stringFromCString(bundleIdentifier) as CFString?
    return CTFontManagerGetAutoActivationSetting(bundleIdentifier).rawValue
}
#endif

private func fontManagerErrorMessages(_ errors: CFArray?) -> [String] {
    guard let errors else { return [] }
    return (errors as NSArray).map { value in
        (value as? NSError)?.localizedDescription ?? String(describing: value)
    }
}

private final class FontRegistrationWait {
    private let lock = NSLock()
    private let completion = DispatchSemaphore(value: 0)
    private var messages: [String] = []
    private var finished = false
    private var abandoned = false

    func handle(_ errors: CFArray, _ done: Bool) -> Bool {
        let received = fontManagerErrorMessages(errors)
        lock.lock()
        messages.append(contentsOf: received)
        let completesNow = done && !finished
        if done {
            finished = true
        }
        let keepGoing = !abandoned
        lock.unlock()
        if completesNow {
            completion.signal()
        }
        return keepGoing
    }

    func wait(timeoutNanoseconds: UInt64) -> [String]? {
        if timeoutNanoseconds == UInt64.max {
            completion.wait()
        } else {
            _ = completion.wait(timeout: .now() + .nanoseconds(Int(clamping: timeoutNanoseconds)))
        }
        lock.lock()
        defer { lock.unlock() }
        guard finished else {
            abandoned = true
            return nil
        }
        return Array(Set(messages)).sorted()
    }
}

private func collectFontManagerErrors(
    timeoutNanoseconds: UInt64,
    timedOut: UnsafeMutablePointer<Bool>?,
    _ body: (@escaping (CFArray, Bool) -> Bool) -> Void
) -> [String] {
    let wait = FontRegistrationWait()
    body { errors, done in
        wait.handle(errors, done)
    }
    let messages = wait.wait(timeoutNanoseconds: timeoutNanoseconds)
    timedOut?.pointee = messages == nil
    return messages ?? []
}

@_cdecl("ct_font_manager_test_registration_wait")
public func ct_font_manager_test_registration_wait(
    _ handlerDelayNanoseconds: UInt64,
    _ timeoutNanoseconds: UInt64,
    _ timedOut: UnsafeMutablePointer<Bool>?
) -> UnsafeMutablePointer<CoreTextValue>? {
    let errors = collectFontManagerErrors(timeoutNanoseconds: timeoutNanoseconds, timedOut: timedOut) { handler in
        DispatchQueue.global().asyncAfter(deadline: .now() + .nanoseconds(Int(clamping: handlerDelayNanoseconds))) {
            _ = handler([NSError(domain: "CoreTextBridgeTest", code: 1)] as CFArray, false)
            _ = handler([] as CFArray, true)
        }
    }
    return binaryResult(errors as CFArray)
}

#if os(macOS)
@_cdecl("ct_font_manager_set_auto_activation_setting")
public func ct_font_manager_set_auto_activation_setting(
    _ bundleIdentifier: UnsafePointer<CChar>?,
    _ setting: UInt32
) {
    let bundleIdentifier = stringFromCString(bundleIdentifier) as CFString?
    CTFontManagerSetAutoActivationSetting(
        bundleIdentifier,
        CTFontManagerAutoActivationSetting(rawValue: setting) ?? .default
    )
}
#endif

@_cdecl("ct_font_manager_copy_registered_descriptor_count")
public func ct_font_manager_copy_registered_descriptor_count(_ scope: UInt32, _ enabled: Bool) -> Int {
    #if os(macOS)
    let _ = scope
    let _ = enabled
    return 0
    #else
    guard let scope = fontManagerScope(scope) else { return 0 }
    let descriptors: [CTFontDescriptor] = typedArray(
        CTFontManagerCopyRegisteredFontDescriptors(scope, enabled)
    )
    return descriptors.count
    #endif
}

@_cdecl("ct_font_manager_copy_registered_descriptors")
public func ct_font_manager_copy_registered_descriptors(
    _ scope: UInt32,
    _ enabled: Bool,
    _ buffer: UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
    _ capacity: Int
) -> Int {
    #if os(macOS)
    let _ = scope
    let _ = enabled
    return 0
    #else
    guard let scope = fontManagerScope(scope) else { return 0 }
    let descriptors: [CTFontDescriptor] = typedArray(
        CTFontManagerCopyRegisteredFontDescriptors(scope, enabled)
    )
    return fillBoxedArray(descriptors, buffer: buffer, capacity: capacity)
    #endif
}

@_cdecl("ct_font_manager_create_descriptor_from_data")
public func ct_font_manager_create_descriptor_from_data(
    _ bytes: UnsafePointer<UInt8>?,
    _ length: Int
) -> UnsafeMutableRawPointer? {
    guard let bytes, length > 0 else { return nil }
    let data = Data(bytes: bytes, count: length) as CFData
    guard let descriptor = CTFontManagerCreateFontDescriptorFromData(data) else {
        return nil
    }
    return retainBox(descriptor)
}

@_cdecl("ct_font_manager_create_descriptors_from_data_count")
public func ct_font_manager_create_descriptors_from_data_count(
    _ bytes: UnsafePointer<UInt8>?,
    _ length: Int
) -> Int {
    guard let bytes, length > 0 else { return 0 }
    let data = Data(bytes: bytes, count: length) as CFData
    let descriptors: [CTFontDescriptor] = typedArray(CTFontManagerCreateFontDescriptorsFromData(data))
    return descriptors.count
}

@_cdecl("ct_font_manager_create_descriptors_from_data")
public func ct_font_manager_create_descriptors_from_data(
    _ bytes: UnsafePointer<UInt8>?,
    _ length: Int,
    _ buffer: UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
    _ capacity: Int
) -> Int {
    guard let bytes, length > 0 else { return 0 }
    let data = Data(bytes: bytes, count: length) as CFData
    let descriptors: [CTFontDescriptor] = typedArray(CTFontManagerCreateFontDescriptorsFromData(data))
    return fillBoxedArray(descriptors, buffer: buffer, capacity: capacity)
}

#if os(macOS)
@_cdecl("ct_font_manager_enable_font_descriptors")
public func ct_font_manager_enable_font_descriptors(
    _ descriptorHandles: UnsafePointer<UnsafeMutableRawPointer?>?,
    _ descriptorCount: Int,
    _ enable: Bool
) {
    let descriptors: [CTFontDescriptor] = handlesToValues(descriptorHandles, count: descriptorCount)
    CTFontManagerEnableFontDescriptors(descriptors as CFArray, enable)
}
#endif

@_cdecl("ct_font_manager_register_font_descriptors")
public func ct_font_manager_register_font_descriptors(
    _ descriptorHandles: UnsafePointer<UnsafeMutableRawPointer?>?,
    _ descriptorCount: Int,
    _ scope: UInt32,
    _ enabled: Bool,
    _ timeoutNanoseconds: UInt64,
    _ timedOut: UnsafeMutablePointer<Bool>?
) -> UnsafeMutablePointer<CoreTextValue>? {
    guard let scope = fontManagerScope(scope) else { return nil }
    let descriptors: [CTFontDescriptor] = handlesToValues(descriptorHandles, count: descriptorCount)
    let errors = collectFontManagerErrors(timeoutNanoseconds: timeoutNanoseconds, timedOut: timedOut) { handler in
        CTFontManagerRegisterFontDescriptors(descriptors as CFArray, scope, enabled, handler)
    }
    return binaryResult(errors as CFArray)
}

@_cdecl("ct_font_manager_register_font_urls")
public func ct_font_manager_register_font_urls(
    _ urlPaths: CoreTextStrings,
    _ scope: UInt32,
    _ enabled: Bool,
    _ timeoutNanoseconds: UInt64,
    _ timedOut: UnsafeMutablePointer<Bool>?
) -> UnsafeMutablePointer<CoreTextValue>? {
    guard let scope = fontManagerScope(scope) else { return nil }
    let urls = urlArray(urlPaths)
    let errors = collectFontManagerErrors(timeoutNanoseconds: timeoutNanoseconds, timedOut: timedOut) { handler in
        CTFontManagerRegisterFontURLs(urls as CFArray, scope, enabled, handler)
    }
    return binaryResult(errors as CFArray)
}

@_cdecl("ct_font_manager_register_fonts_for_urls")
public func ct_font_manager_register_fonts_for_urls(
    _ urlPaths: CoreTextStrings,
    _ scope: UInt32,
    _ timeoutNanoseconds: UInt64,
    _ timedOut: UnsafeMutablePointer<Bool>?,
    _ errorOut: UnsafeMutablePointer<UnsafeMutablePointer<CoreTextValue>?>?
) -> Bool {
    guard let scope = fontManagerScope(scope) else { return false }
    let urls = urlArray(urlPaths)
    let errors = collectFontManagerErrors(timeoutNanoseconds: timeoutNanoseconds, timedOut: timedOut) { handler in
        CTFontManagerRegisterFontURLs(urls as CFArray, scope, true, handler)
    }
    if let errorOut {
        errorOut.pointee = binaryResult(errors as CFArray)
    }
    return errors.isEmpty && timedOut?.pointee != true
}

@_cdecl("ct_font_manager_register_fonts_with_asset_names")
public func ct_font_manager_register_fonts_with_asset_names(
    _ assetNames: CoreTextStrings,
    _ scope: UInt32,
    _ enabled: Bool
) -> Bool {
    #if os(macOS)
    let _ = assetNames
    let _ = scope
    let _ = enabled
    return false
    #else
    guard let scope = fontManagerScope(scope) else { return false }
    let names = stringArray(assetNames)
    let errors = collectFontManagerErrors(timeoutNanoseconds: UInt64.max, timedOut: nil) { handler in
        CTFontManagerRegisterFontsWithAssetNames(names as CFArray, nil, scope, enabled, handler)
    }
    return errors.isEmpty
    #endif
}

@_cdecl("ct_font_manager_unregister_font_descriptors")
public func ct_font_manager_unregister_font_descriptors(
    _ descriptorHandles: UnsafePointer<UnsafeMutableRawPointer?>?,
    _ descriptorCount: Int,
    _ scope: UInt32,
    _ timeoutNanoseconds: UInt64,
    _ timedOut: UnsafeMutablePointer<Bool>?
) -> UnsafeMutablePointer<CoreTextValue>? {
    guard let scope = fontManagerScope(scope) else { return nil }
    let descriptors: [CTFontDescriptor] = handlesToValues(descriptorHandles, count: descriptorCount)
    let errors = collectFontManagerErrors(timeoutNanoseconds: timeoutNanoseconds, timedOut: timedOut) { handler in
        CTFontManagerUnregisterFontDescriptors(descriptors as CFArray, scope, handler)
    }
    return binaryResult(errors as CFArray)
}

@_cdecl("ct_font_manager_unregister_font_urls")
public func ct_font_manager_unregister_font_urls(
    _ urlPaths: CoreTextStrings,
    _ scope: UInt32,
    _ timeoutNanoseconds: UInt64,
    _ timedOut: UnsafeMutablePointer<Bool>?
) -> UnsafeMutablePointer<CoreTextValue>? {
    guard let scope = fontManagerScope(scope) else { return nil }
    let urls = urlArray(urlPaths)
    let errors = collectFontManagerErrors(timeoutNanoseconds: timeoutNanoseconds, timedOut: timedOut) { handler in
        CTFontManagerUnregisterFontURLs(urls as CFArray, scope, handler)
    }
    return binaryResult(errors as CFArray)
}

@_cdecl("ct_font_manager_unregister_fonts_for_urls")
public func ct_font_manager_unregister_fonts_for_urls(
    _ urlPaths: CoreTextStrings,
    _ scope: UInt32,
    _ timeoutNanoseconds: UInt64,
    _ timedOut: UnsafeMutablePointer<Bool>?,
    _ errorOut: UnsafeMutablePointer<UnsafeMutablePointer<CoreTextValue>?>?
) -> Bool {
    guard let scope = fontManagerScope(scope) else { return false }
    let urls = urlArray(urlPaths)
    let errors = collectFontManagerErrors(timeoutNanoseconds: timeoutNanoseconds, timedOut: timedOut) { handler in
        CTFontManagerUnregisterFontURLs(urls as CFArray, scope, handler)
    }
    if let errorOut {
        errorOut.pointee = binaryResult(errors as CFArray)
    }
    return errors.isEmpty && timedOut?.pointee != true
}

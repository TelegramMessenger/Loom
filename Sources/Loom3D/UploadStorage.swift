import Metal

extension MTLStorageMode {
    // Storage for textures the CPU fills with replace(region:): managed on macOS, shared on iOS, which has no managed storage.
    static var loomUpload: MTLStorageMode {
        #if os(macOS)
        .managed
        #else
        .shared
        #endif
    }
}

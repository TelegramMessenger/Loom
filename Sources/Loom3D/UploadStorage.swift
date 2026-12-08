import Metal

extension MTLStorageMode {
    static var loomUpload: MTLStorageMode {
        #if os(macOS)
        .managed
        #else
        .shared
        #endif
    }
}

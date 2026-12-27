import CLoomHost
import PlatformLinux

enum HostMicrophone {
    static let bus = LinuxNativeMicrophone(open: loom_microphone_open, take: { loom_microphone_copy($0, &$1, $1.count) }, close: loom_microphone_close,
                                         list: { loom_microphone_list(&$0, $0.count) }, openNamed: { loom_microphone_open_named($0, $1, $2) })
}

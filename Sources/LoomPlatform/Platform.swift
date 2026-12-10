#if os(macOS)
@_exported import AppKit

public typealias LoomPlatformView = NSView
public typealias LoomColor = NSColor
public typealias LoomFont = NSFont
public typealias LoomFontDescriptor = NSFontDescriptor
public typealias LoomImage = NSImage
public typealias LoomEdgeInsets = NSEdgeInsets
public typealias LoomWindow = NSWindow
public typealias LoomResponder = NSResponder
public typealias LoomPlatformAccessibilityElement = NSAccessibilityElement
public typealias LoomPlatformAccessibilityCustomAction = NSAccessibilityCustomAction
public typealias LoomInputEvent = NSEvent
public typealias LoomLayoutDirection = NSUserInterfaceLayoutDirection
#elseif canImport(UIKit)
@_exported import UIKit

public typealias LoomPlatformView = UIView
public typealias LoomColor = UIColor
public typealias LoomFont = UIFont
public typealias LoomFontDescriptor = UIFontDescriptor
public typealias LoomImage = UIImage
public typealias LoomEdgeInsets = UIEdgeInsets
public typealias LoomWindow = UIWindow
public typealias LoomResponder = UIResponder
public typealias LoomPlatformAccessibilityElement = UIAccessibilityElement
public typealias LoomPlatformAccessibilityCustomAction = UIAccessibilityCustomAction
public typealias LoomLayoutDirection = UIUserInterfaceLayoutDirection
#else
@_exported import Foundation
@_exported import LoomGeometry
@_exported import LoomUICore

public typealias LoomEdgeInsets = LoomCoreEdgeInsets
#endif

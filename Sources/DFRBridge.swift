import AppKit
import Darwin
import Foundation
import ObjectiveC

/// Runtime bridge to macOS private DFRFoundation & NSTouchBar system-modal/Control Strip APIs.
/// Uses dynamic symbol resolution so it builds cleanly against the standard public macOS SDK.
final class DFRBridge {
    static let shared = DFRBridge()

    private typealias DFRShowsCloseBoxFn = @convention(c) (ObjCBool) -> Void
    private typealias DFRSetControlStripPresenceFn = @convention(c) (CFString, ObjCBool) -> Void

    private typealias PresentWithPlacementIMP = @convention(c) (AnyObject, Selector, NSTouchBar, Int64, NSString?) -> Void
    private typealias PresentBasicIMP = @convention(c) (AnyObject, Selector, NSTouchBar, NSString?) -> Void
    private typealias TouchBarActionIMP = @convention(c) (AnyObject, Selector, NSTouchBar) -> Void
    private typealias TrayItemActionIMP = @convention(c) (AnyObject, Selector, NSTouchBarItem) -> Void

    private let dfrHandle: UnsafeMutableRawPointer?
    private let showsCloseBoxFn: DFRShowsCloseBoxFn?
    private let setControlStripPresenceFn: DFRSetControlStripPresenceFn?

    let isAvailable: Bool

    private init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)
        self.dfrHandle = handle

        if let handle = handle,
           let sym = dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost") {
            self.showsCloseBoxFn = unsafeBitCast(sym, to: DFRShowsCloseBoxFn.self)
        } else {
            self.showsCloseBoxFn = nil
        }

        if let handle = handle,
           let sym = dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier") {
            self.setControlStripPresenceFn = unsafeBitCast(sym, to: DFRSetControlStripPresenceFn.self)
        } else {
            self.setControlStripPresenceFn = nil
        }

        let presentSel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        let addTraySel = NSSelectorFromString("addSystemTrayItem:")
        let hasPresent = class_getClassMethod(NSTouchBar.self, presentSel) != nil
        let hasTray = class_getClassMethod(NSTouchBarItem.self, addTraySel) != nil
        self.isAvailable = (handle != nil) && (hasPresent || hasTray)
    }

    func setShowsCloseBoxWhenFrontMost(_ show: Bool) {
        showsCloseBoxFn?(ObjCBool(show))
    }

    func setControlStripPresence(_ present: Bool, for identifier: NSTouchBarItem.Identifier) {
        setControlStripPresenceFn?(identifier.rawValue as CFString, ObjCBool(present))
    }

    func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard let method = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        let imp = unsafeBitCast(method_getImplementation(method), to: TrayItemActionIMP.self)
        imp(NSTouchBarItem.self, sel, item)
    }

    func removeSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("removeSystemTrayItem:")
        guard let method = class_getClassMethod(NSTouchBarItem.self, sel) else { return }
        let imp = unsafeBitCast(method_getImplementation(method), to: TrayItemActionIMP.self)
        imp(NSTouchBarItem.self, sel, item)
    }

    /// Presents a system-modal Touch Bar overlay.
    /// placement = 1 overlays full Touch Bar width; placement = 0 sits inside the app region beside Control Strip.
    func presentSystemModal(
        _ touchBar: NSTouchBar,
        placement: Int64 = 0,
        systemTrayIdentifier: NSTouchBarItem.Identifier?
    ) {
        let placementSel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        if let method = class_getClassMethod(NSTouchBar.self, placementSel) {
            let imp = unsafeBitCast(method_getImplementation(method), to: PresentWithPlacementIMP.self)
            imp(NSTouchBar.self, placementSel, touchBar, placement, systemTrayIdentifier?.rawValue as NSString?)
            return
        }

        let basicSel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        if let method = class_getClassMethod(NSTouchBar.self, basicSel) {
            let imp = unsafeBitCast(method_getImplementation(method), to: PresentBasicIMP.self)
            imp(NSTouchBar.self, basicSel, touchBar, systemTrayIdentifier?.rawValue as NSString?)
        }
    }

    func dismissSystemModal(_ touchBar: NSTouchBar) {
        let sel = NSSelectorFromString("dismissSystemModalTouchBar:")
        guard let method = class_getClassMethod(NSTouchBar.self, sel) else { return }
        let imp = unsafeBitCast(method_getImplementation(method), to: TouchBarActionIMP.self)
        imp(NSTouchBar.self, sel, touchBar)
    }

    func minimizeSystemModal(_ touchBar: NSTouchBar) {
        let sel = NSSelectorFromString("minimizeSystemModalTouchBar:")
        guard let method = class_getClassMethod(NSTouchBar.self, sel) else { return }
        let imp = unsafeBitCast(method_getImplementation(method), to: TouchBarActionIMP.self)
        imp(NSTouchBar.self, sel, touchBar)
    }
}

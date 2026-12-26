import AppKit
import SketchUI

// Info.plist names SketchDocument as the document class; this keeps it linked in.
_ = SketchDocument.self
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}

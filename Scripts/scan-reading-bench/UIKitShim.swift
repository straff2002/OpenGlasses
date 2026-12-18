// A module named UIKit for a plain macOS `swiftc` build, so the app's `ScannedPageReader.swift` and
// `OCRService.swift` compile unchanged on the Mac (Plan MA P7). It is never linked into the app.
//
// Those two files reach UIKit for two names only: `UIImage(data:)` (OCRService's JPEG entry, never
// called here) and `PDFPage.thumbnail(of:for:).cgImage` (`PDFPageRasterizer`, the import's page
// render). On the Mac PDFKit's thumbnail is an `NSImage`; `cgImage` here asks it for a bitmap of
// exactly its own size in pixels, as the phone's `UIImage` at scale 1 is. run.sh checks the
// rendered pixel size against the policy's dpi before anything is read.
@_exported import AppKit

public typealias UIImage = NSImage

extension NSImage {
    public var cgImage: CGImage? {
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

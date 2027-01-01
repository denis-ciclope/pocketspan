import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads a picture that was copied as a file, for example in Finder.
public enum ImageFile {
    public static func isImage(_ url: URL) -> Bool {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(filenameExtension: url.pathExtension)
        return type?.conforms(to: .image) ?? false
    }

    /// Formats that every phone app can paste go as they are, the rest (HEIC, TIFF…) as JPEG, or PNG if they are
    /// transparent. Gives nil if the file is not a picture or cannot be read. Slow, so not for the main thread.
    public static func read(_ url: URL) -> Clip? {
        guard isImage(url), let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              // What is too large to send is only mapped: `ClipboardModule` needs its size to refuse it.
              let data = try? Data(contentsOf: url, options: size > ClipboardModule.maxImage ? .alwaysMapped : []),
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = (CGImageSourceGetType(source) as String?).flatMap({ UTType($0) }) else { return nil }
        if let mime = type.preferredMIMEType, ClipboardModule.imageTypes.contains(mime) { return .image(mime: mime, data: data) }

        let main = CGImageSourceGetPrimaryImageIndex(source)
        let about = CGImageSourceCopyPropertiesAtIndex(source, main, nil) as? [CFString: Any]
        let target: UTType = about?[kCGImagePropertyHasAlpha] as? Bool == true ? .png : .jpeg
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, target.identifier as CFString, 1, nil) else { return nil }
        // Copies the orientation too, so photos do not end up on their side.
        CGImageDestinationAddImageFromSource(d, source, main, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { return nil }
        return .image(mime: target.preferredMIMEType!, data: out as Data)
    }
}

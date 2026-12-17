import Foundation
import Darwin

/// A same-volume rename with an atomic no-replace policy. Do not fall back to
/// copy-then-delete for volumes or providers that cannot guarantee exclusivity.
struct SafeFileMove {
    let source: URL
    private let inode: ino_t
    private let device: dev_t
    init(_ url: URL) throws {
        var info = stat()
        guard url.isFileURL, lstat(url.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG, url.pathExtension.lowercased() != "app" else {
            throw CocoaError(.fileWriteNoPermission)
        }
        source = url; inode = info.st_ino; device = info.st_dev
    }

    func perform(in folder: URL, name: String) throws -> URL {
        guard folder.isFileURL, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains(":"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !name.hasPrefix(".") || source.lastPathComponent.hasPrefix(".") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let check = try SafeFileMove(source)
        guard check.inode == inode, check.device == device else { throw CocoaError(.fileWriteFileExists) }
        let target = folder.appendingPathComponent(name, isDirectory: false)
        guard target != source else { return source }
        guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return target
    }
}

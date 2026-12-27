import Cocoa

final class SingleImageSaveDirectory {
  private var activeDirectory: URL?

  deinit {
    activeDirectory?.stopAccessingSecurityScopedResource()
  }

  func restore() throws -> String? {
    if let activeDirectory = activeDirectory {
      return activeDirectory.path
    }

    let bookmark: Data
    do {
      bookmark = try Data(contentsOf: bookmarkFile(createDirectory: false))
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
      return nil
    }
    return try activate(bookmark, persist: false)
  }

  func choose(for window: NSWindow, completion: @escaping (Result<String?, Error>) -> Void) {
    guard window.attachedSheet == nil else {
      completion(.failure(CocoaError(.userCancelled)))
      return
    }

    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.directoryURL = activeDirectory
    panel.beginSheetModal(for: window) { response in
      guard response == .OK else {
        completion(.success(nil))
        return
      }
      guard let selectedDirectory = panel.url else {
        completion(.failure(CocoaError(.fileReadUnknown)))
        return
      }
      do {
        let bookmark = try self.bookmarkFromPanel(selectedDirectory)
        completion(.success(try self.activate(bookmark, persist: true)))
      } catch {
        completion(.failure(error))
      }
    }
  }

  private func bookmarkFromPanel(_ directory: URL) throws -> Data {
    // AppKit starts temporary access for the panel URL. Keep only the bookmark's access.
    defer { directory.stopAccessingSecurityScopedResource() }
    return try directory.bookmarkData(options: .withSecurityScope)
  }

  private func activate(_ bookmark: Data, persist: Bool) throws -> String {
    var isStale = false
    let directory = try URL(
      resolvingBookmarkData: bookmark,
      options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil,
      bookmarkDataIsStale: &isStale
    )
    guard directory.startAccessingSecurityScopedResource() else {
      throw CocoaError(.fileWriteNoPermission)
    }

    let path = directory.path
    do {
      let values = try directory.resourceValues(forKeys: [.isDirectoryKey])
      // Creating a file requires both write and search access on the directory.
      guard values.isDirectory == true,
            FileManager.default.isWritableFile(atPath: path),
            FileManager.default.isExecutableFile(atPath: path) else {
        throw CocoaError(.fileWriteNoPermission)
      }

      if persist || isStale {
        let data = isStale ? try directory.bookmarkData(options: .withSecurityScope) : bookmark
        try data.write(to: bookmarkFile(createDirectory: true), options: .atomic)
      }
    } catch {
      directory.stopAccessingSecurityScopedResource()
      throw error
    }

    activeDirectory?.stopAccessingSecurityScopedResource()
    activeDirectory = directory
    return path
  }

  private func bookmarkFile(createDirectory: Bool) throws -> URL {
    let appSupport = try FileManager.default.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: createDirectory
    )
    return appSupport.appendingPathComponent("SingleImageSaveDirectory.bookmark")
  }
}

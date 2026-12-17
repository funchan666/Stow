import UIKit
import Photos
import PhotosUI
import UniformTypeIdentifiers

@MainActor final class DeviceFiles: NSObject, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
    private var response: CheckedContinuation<[URL],Never>?
    private var selection: CheckedContinuation<[PHPickerResult],Never>?

    func chooseVideos(from host: UIViewController) async throws -> [PHPickerResult] {
        guard response == nil, selection == nil, host.presentedViewController == nil else { throw Issue("Close the current sheet first.") }
        var config = PHPickerConfiguration()
        config.filter = .videos
        config.selectionLimit = 0
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration:config)
        picker.delegate = self
        return await withCheckedContinuation { continuation in
            selection = continuation
            host.present(picker,animated:true)
        }
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated:true) {
            let pending = self.selection
            self.selection = nil
            pending?.resume(returning:results)
        }
    }

    func choose(from host: UIViewController, videosOnly: Bool) async throws -> [URL] {
        guard response == nil, selection == nil, host.presentedViewController == nil else { throw Issue("Close the current sheet first.") }
        return await withCheckedContinuation { continuation in
            response = continuation
            let types: [UTType] = videosOnly ? [.movie, .video] : [.data]
            let picker = UIDocumentPickerViewController(forOpeningContentTypes:types,asCopy:false)
            picker.allowsMultipleSelection = true
            picker.delegate = self
            host.present(picker,animated:true)
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish([]) }
    func documentPicker(_ controller: UIDocumentPickerViewController,didPickDocumentsAt urls: [URL]) { finish(urls) }
    private func finish(_ urls: [URL]) { response?.resume(returning:urls); response = nil }

    func share(_ item: Any, from host: UIViewController, onFinish: (() -> Void)? = nil) {
        let panel = UIActivityViewController(activityItems:[item],applicationActivities:nil)
        panel.completionWithItemsHandler = { _,_,_,_ in onFinish?() }
        if let pop = panel.popoverPresentationController {
            pop.sourceView = host.view
            let area = host.view.safeAreaLayoutGuide.layoutFrame
            pop.sourceRect = CGRect(x:area.midX,y:area.maxY-1,width:1,height:1)
        }
        host.present(panel,animated:true)
    }
}

extension Session {
    // Photos provides a temporary URL valid only during the provider callback.
    // Copy one item at a time directly to the same local store used by Files.
    func importVideos(_ results: [PHPickerResult]) async throws -> [String] {
        let dest = root.appending(path:"Local",directoryHint:.isDirectory)
        var names: [String] = []
        for result in results {
            try api.check()
            let provider = result.itemProvider
            guard provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) else {
                throw Issue("Choose a video from Photos.")
            }
            let title = provider.suggestedName
            let movieType = provider.registeredTypeIdentifiers
                .compactMap { UTType($0) }
                .first { $0.conforms(to:.movie) && $0.preferredFilenameExtension != nil }
            let preferredExtension = movieType?.preferredFilenameExtension
            let name: String = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier:UTType.movie.identifier) { url, _ in
                    guard let url else {
                        continuation.resume(throwing:Issue("Could not load this video from Photos. Check your connection and try again."))
                        return
                    }
                    do {
                        let suggested = (title as NSString?)?.lastPathComponent ?? url.lastPathComponent
                        let ext = url.pathExtension.isEmpty
                            ? preferredExtension ?? (suggested as NSString).pathExtension : url.pathExtension
                        guard !ext.isEmpty else { throw Issue("Photos did not supply a video format.") }
                        let stem = (suggested as NSString).deletingPathExtension
                        let base = stem.isEmpty || stem.hasPrefix(".") ? "Video" : stem
                        let file = base + "." + ext
                        let saved = try Session.copyLocalFile(url, named:file, to:dest)
                        continuation.resume(returning:saved)
                    } catch { continuation.resume(throwing:error) }
                }
            }
            names.append(name)
        }
        try api.check()
        return names
    }

    private nonisolated static func copyLocalFile(_ url: URL, named name: String, to dest: URL) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at:dest,withIntermediateDirectories:true)
        var target = dest.appending(path:name)
        var i = 1
        while fm.fileExists(atPath:target.path) {
            i += 1
            target = dest.appending(path:"\(i) – "+name)
        }
        try fm.copyItem(at:url,to:target)
        return target.lastPathComponent
    }

    func localFile(_ name: String) throws -> URL {
        let parts = name.components(separatedBy:"/")
        guard !parts.contains(where:{ $0 == ".." || $0 == "." || $0.isEmpty }),
              (parts.count == 2 && parts[0] == "Local") ||
                (parts.count == 3 && parts[0] == "Offline" && UUID(uuidString:parts[1]) != nil)
        else { throw Issue.invalid }
        let file = root.appending(path:name).standardizedFileURL
        guard file.resolvingSymlinksInPath() == file || file.resolvingSymlinksInPath().path ==
                root.resolvingSymlinksInPath().appending(path:name).path,
              try file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true
        else { throw Issue("This file is no longer on your device.") }
        return file
    }
    func listLocal() async throws -> [Map] {
        let dir = root.appending(path:"Local",directoryHint:.isDirectory)
        return try await Task.detached(priority:.userInitiated) { () throws -> [Map] in
            let fm = FileManager.default
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            let keys: Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.creationDateKey,.contentTypeKey]
            return try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles).compactMap { url -> Map? in
                let meta = try url.resourceValues(forKeys:keys)
                guard meta.isRegularFile == true, meta.isSymbolicLink != true else { return nil }
                let name = url.lastPathComponent, id = "device:"+name
                let token = digest(id+"|"+String(meta.creationDate?.timeIntervalSince1970 ?? 0))
                var row: Map = ["name":name,"id":id,"local":"Local/"+name,"token":token]
                row["date"] = meta.creationDate?.timeIntervalSinceReferenceDate
                row["size"] = meta.fileSize
                row["mime"] = meta.contentType?.preferredMIMEType
                return row
            }
        }.value
    }
    func copyFiles(_ urls: [URL]) async throws -> [String] {
        let dest = root.appending(path:"Local",directoryHint:.isDirectory)
        var result: [String] = []
        for source in urls {
            try api.check()
            let copied = try await Task.detached(priority:.userInitiated) {
                let access = source.startAccessingSecurityScopedResource()
                defer { if access { source.stopAccessingSecurityScopedResource() } }
                var issue: NSError?
                var saved: String?
                var copyFailure: Error?
                NSFileCoordinator().coordinate(readingItemAt:source,options:[],error:&issue) { url in
                    guard let info = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
                          info.isRegularFile == true, info.isSymbolicLink != true else { return }
                    do {
                        saved = try Session.copyLocalFile(url, named:source.lastPathComponent, to:dest)
                    } catch {
                        copyFailure = error
                    }
                }
                if let copyFailure { throw copyFailure }
                guard let saved else { throw Issue("Some files could not be imported. Check your device storage and try again.") }
                return saved
            }.value
            result.append(copied)
        }
        return result
    }
    func saveVideo(_ name: String) async throws {
        guard name.hasPrefix("Local/") || (online && name.hasPrefix("Offline/")),
              !name.lowercased().hasSuffix(".m3u8") else { throw Issue.access }
        let file = try localFile(name)
        guard UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(file.path) else { throw Issue("This video cannot be exported to Photos.") }
        let auth = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
        guard auth == .authorized || auth == .limited else { throw Issue("Allow access to add videos in Settings.") }
        try api.check()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL:file)
        }
    }
}

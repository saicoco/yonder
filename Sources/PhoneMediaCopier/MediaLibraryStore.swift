@preconcurrency import AppKit
import Foundation
@preconcurrency import ImageCaptureCore
import Observation
import PhoneMediaCore

private struct TransferManifest: Codable {
    var version = 1
    var entries: [String: TransferCheckpoint] = [:]
}

private struct TransferCheckpoint: Codable {
    let sourceName: String
    let expectedBytes: Int64
    var destinationName: String
    var partialName: String
    var receivedBytes: Int64
    var updatedAt: Date
}

private struct ResumableDownloadResult {
    let savedName: String
    let resumedBytes: Int64
}

private struct PreparedDownload {
    let checkpoint: TransferCheckpoint
    let resumeOffset: Int64
}

private enum DownloadPreparation {
    case ready(PreparedDownload)
    case skipped(String)
}

private enum ResumableTransferError: LocalizedError, Sendable {
    case emptyRead
    case sizeMismatch(expected: Int64, received: Int64)
    case destinationExists(String)

    var errorDescription: String? {
        switch self {
        case .emptyRead:
            "iPhone 返回了空数据块，传输已暂停。"
        case let .sizeMismatch(expected, received):
            "文件大小校验失败：应为 \(expected) 字节，实际收到 \(received) 字节。"
        case let .destinationExists(name):
            "目标文件“\(name)”已经存在，已保留断点文件。"
        }
    }
}

@MainActor
@Observable
final class MediaLibraryStore: NSObject {
    var devices: [PhoneDevice] = []
    var selectedDeviceID: String?
    var items: [PhoneMediaItem] = []
    var mediaFilter: MediaFilter = .all {
        didSet {
            if oldValue != mediaFilter {
                selectedIDs.removeAll()
            }
        }
    }
    var searchText = "" {
        didSet {
            if oldValue != searchText {
                selectedIDs.removeAll()
            }
        }
    }
    var sortKey: MediaSortKey = .date
    var sortAscending = false
    var selectedIDs = Set<String>()
    var destinationFolder: URL? {
        didSet {
            guard let destinationFolder else { return }
            UserDefaults.standard.set(
                destinationFolder.path,
                forKey: Self.destinationDefaultsKey
            )
        }
    }
    var connectionMessage = "正在查找 iPhone…"
    var catalogProgress = 0
    var isCataloging = false
    var isTransferring = false
    var includeSidecarFiles = false
    var transferProcessed = 0
    var transferTotal = 0
    var transferCurrentBytes: Int64 = 0
    var transferTotalBytes: Int64 = 0
    var transferMessage: String?
    var errorMessage: String?

    @ObservationIgnored
    private let browser = ICDeviceBrowser()

    @ObservationIgnored
    private var openedDevice: ICCameraDevice?

    private var thumbnails: [String: NSImage] = [:]

    @ObservationIgnored
    private var transferTask: Task<Void, Never>?

    @ObservationIgnored
    private var activeProgress: Progress?

    @ObservationIgnored
    private var stopRequested = false

    @ObservationIgnored
    private var transferStartedAt: Date?

    @ObservationIgnored
    private var transferCompletedBytes: Int64 = 0

    @ObservationIgnored
    private var transferSessionBytes: Int64 = 0

    @ObservationIgnored
    private var transferActivityToken: NSObjectProtocol?

    @ObservationIgnored
    private let transferChunkSize: Int64 = 8 * 1024 * 1024

    @ObservationIgnored
    private let stateFolderName = ".phone-media-copier-state"

    private static let destinationDefaultsKey =
        "phoneMediaCopier.destinationFolder"

    override init() {
        super.init()
        destinationFolder = Self.savedDestinationFolder()
            ?? Self.defaultDestinationFolder()
        browser.delegate = self
        browser.browsedDeviceTypeMask = .camera
        browser.start()
    }

    var visibleItems: [PhoneMediaItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = items.filter { item in
            guard mediaFilter.matches(item.kind) else { return false }
            guard !query.isEmpty else { return true }
            return item.fileName.localizedStandardContains(query)
        }

        return filtered.sorted { lhs, rhs in
            let result: ComparisonResult
            switch sortKey {
            case .date:
                result = compare(lhs.creationDate, rhs.creationDate)
            case .size:
                result = compare(lhs.fileSize, rhs.fileSize)
            case .name:
                result = lhs.fileName.localizedStandardCompare(rhs.fileName)
            }

            if result == .orderedSame {
                return lhs.id < rhs.id
            }
            return sortAscending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    var selectedItems: [PhoneMediaItem] {
        visibleItems.filter { selectedIDs.contains($0.id) }
    }

    var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.fileSize }
    }

    var visibleBytes: Int64 {
        visibleItems.reduce(0) { $0 + $1.fileSize }
    }

    var imageCount: Int {
        items.count { $0.kind == .image }
    }

    var videoCount: Int {
        items.count { $0.kind == .video }
    }

    var canTransfer: Bool {
        !selectedItems.isEmpty
            && !isTransferring
            && openedDevice != nil
            && destinationFolder != nil
    }

    var transferFraction: Double {
        guard transferTotal > 0, transferTotalBytes > 0 else {
            guard transferTotal > 0 else { return 0 }
            return min(Double(transferProcessed) / Double(transferTotal), 1)
        }
        return min(
            Double(transferCurrentBytes) / Double(transferTotalBytes),
            1
        )
    }

    var transferBytesPerSecond: Double {
        guard isTransferring,
              let transferStartedAt,
              transferSessionBytes > 0
        else {
            return 0
        }

        let elapsed = Date().timeIntervalSince(transferStartedAt)
        guard elapsed > 0 else { return 0 }
        return Double(transferSessionBytes) / elapsed
    }

    var remainingTransferSeconds: TimeInterval? {
        guard isTransferring,
              transferBytesPerSecond > 0,
              transferCurrentBytes < transferTotalBytes
        else {
            return nil
        }

        let remainingBytes = transferTotalBytes - transferCurrentBytes
        return Double(remainingBytes) / transferBytesPerSecond
    }

    var resumableItemCount: Int {
        items.count {
            if case .paused = $0.transferState { return true }
            return false
        }
    }

    func selectDevice(_ id: String) {
        guard id != selectedDeviceID,
              let device = devices.first(where: { $0.id == id })?.camera
        else {
            return
        }

        closeCurrentDevice()
        selectedDeviceID = id
        open(device)
    }

    func chooseDestinationFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择 iPhone 媒体保存位置"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destinationFolder

        if panel.runModal() == .OK {
            destinationFolder = panel.url
            transferMessage = nil
        }
    }

    func selectAllVisible() {
        selectedIDs = Set(visibleItems.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
    }

    func selectResumableItems() {
        selectedIDs = Set(
            visibleItems.compactMap { item in
                if case .paused = item.transferState {
                    return item.id
                }
                return nil
            }
        )
    }

    func toggleSortDirection() {
        sortAscending.toggle()
    }

    func thumbnail(for item: PhoneMediaItem) -> NSImage? {
        thumbnails[item.id]
    }

    func requestThumbnail(for item: PhoneMediaItem) {
        guard !isTransferring else { return }
        guard !item.didRequestThumbnail else { return }
        item.didRequestThumbnail = true

        let options: [ICCameraItemThumbnailOption: Any] = [
            .imageSourceThumbnailMaxPixelSize: 160
        ]
        item.file.requestThumbnailData(options: options) {
            @Sendable [weak self, weak item] data, _ in
            guard let data else { return }
            Task { @MainActor [weak self, weak item] in
                guard let self,
                      let item,
                      let image = NSImage(data: data)
                else {
                    return
                }
                self.thumbnails[item.id] = image
            }
        }
    }

    func startTransfer() {
        guard canTransfer,
              openedDevice != nil,
              let destinationFolder
        else {
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: destinationFolder,
                withIntermediateDirectories: true
            )
        } catch {
            errorMessage = "无法创建目标文件夹：\(error.localizedDescription)"
            return
        }

        let queue = selectedItems
        transferTask?.cancel()
        stopRequested = false
        isTransferring = true
        transferProcessed = 0
        transferTotal = queue.count
        transferCurrentBytes = 0
        transferTotalBytes = queue.reduce(0) { $0 + $1.fileSize }
        transferCompletedBytes = 0
        transferSessionBytes = 0
        transferStartedAt = Date()
        transferMessage = "准备拷贝 \(queue.count) 个文件…"
        errorMessage = nil
        transferActivityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "正在从 iPhone 拷贝照片和视频"
        )

        for item in queue {
            item.progress = 0
            item.transferState = .queued
            item.outputFileName = nil
        }

        transferTask = Task { [weak self] in
            await self?.runTransfer(
                queue: queue,
                folder: destinationFolder,
                includeSidecarFiles: self?.includeSidecarFiles ?? false
            )
        }
    }

    func cancelTransfer() {
        guard isTransferring else { return }
        stopRequested = true
        activeProgress?.cancel()
        transferMessage = "正在停止拷贝…"
    }

    func revealDestinationFolder() {
        guard let destinationFolder else { return }
        try? FileManager.default.createDirectory(
            at: destinationFolder,
            withIntermediateDirectories: true
        )
        NSWorkspace.shared.open(destinationFolder)
    }

    private func open(_ device: ICCameraDevice) {
        openedDevice = device
        device.delegate = self
        items = []
        selectedIDs.removeAll()
        catalogProgress = 0
        isCataloging = true
        connectionMessage = "正在连接 \(device.name ?? "iPhone")…"

        if device.hasOpenSession {
            refreshCatalog()
        } else {
            device.requestOpenSession()
        }
    }

    private func closeCurrentDevice() {
        guard let device = openedDevice else { return }
        device.requestCloseSession()
        openedDevice = nil
        items = []
        thumbnails.removeAll()
        selectedIDs.removeAll()
        catalogProgress = 0
        isCataloging = false
    }

    private func refreshCatalog() {
        guard let device = openedDevice else { return }
        catalogProgress = Int(device.contentCatalogPercentCompleted)
        isCataloging = catalogProgress < 100
        connectionMessage = isCataloging
            ? "正在读取媒体列表… \(catalogProgress)%"
            : "已连接 \(device.name ?? "iPhone")"

        guard catalogProgress >= 100 || !isCataloging else { return }

        let deviceID = device.persistentIDString ?? device.uuidString ?? "device"
        let previousSelection = selectedIDs
        let files = (device.mediaFiles ?? [])
            .compactMap { $0 as? ICCameraFile }
            .filter {
                let filename = $0.originalFilename ?? $0.name ?? ""
                let kind = MediaKind.classify(uti: $0.uti, fileName: filename)
                return kind == .image || kind == .video
            }

        items = files.map { file in
            let name = file.originalFilename ?? file.name ?? "unknown"
            let stableID = "\(deviceID)/\(file.ptpObjectHandle)/\(name)"
            return PhoneMediaItem(
                id: stableID,
                sourceDeviceID: deviceID,
                file: file
            )
        }

        selectedIDs = previousSelection.intersection(Set(items.map(\.id)))
        markResumableItems()
        if items.isEmpty {
            connectionMessage = "已连接 \(device.name ?? "iPhone")，但没有可读取的图片或视频"
        }
    }

    private func runTransfer(
        queue: [PhoneMediaItem],
        folder: URL,
        includeSidecarFiles: Bool
    ) async {
        var occupiedNames = Set(
            (try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil
            ).map(\.lastPathComponent)) ?? []
        )
        var interruptions = 0

        for (index, item) in queue.enumerated() {
            if stopRequested {
                break
            }

            item.transferState = .downloading
            item.progress = 0

            do {
                let savedName: String
                let usesFrameworkDownload =
                    includeSidecarFiles || item.fileSize <= 0

                if usesFrameworkDownload {
                    let preferredName = MediaFileName.sanitized(
                        item.file.originalFilename ?? item.fileName
                    )
                    if existingMatchingFile(
                        named: preferredName,
                        expectedBytes: item.fileSize,
                        in: folder
                    ) != nil {
                        markSkipped(item, fileName: preferredName)
                        continue
                    }

                    let outputName = MediaFileName.uniqueName(
                        for: preferredName,
                        occupiedNames: occupiedNames
                    )
                    occupiedNames.insert(outputName)
                    item.outputFileName = outputName
                    transferMessage = "正在拷贝 \(index + 1) / \(queue.count)：\(item.fileName)"

                    let downloadedName = try await downloadWithFramework(
                        item: item,
                        folder: folder,
                        outputName: outputName,
                        includeSidecarFiles: includeSidecarFiles
                    )
                    savedName = downloadedName ?? outputName
                } else {
                    let preparation = try prepareDownload(
                        item: item,
                        folder: folder,
                        occupiedNames: &occupiedNames
                    )
                    guard case let .ready(prepared) = preparation else {
                        if case let .skipped(fileName) = preparation {
                            markSkipped(item, fileName: fileName)
                        }
                        continue
                    }

                    item.outputFileName = prepared.checkpoint.destinationName
                    let resumed = prepared.resumeOffset > 0
                    transferMessage = resumed
                        ? "继续 \(index + 1) / \(queue.count)：\(item.fileName)"
                        : "正在拷贝 \(index + 1) / \(queue.count)：\(item.fileName)"
                    item.progress = fraction(
                        prepared.resumeOffset,
                        total: item.fileSize
                    )
                    transferCurrentBytes = min(
                        transferCompletedBytes + prepared.resumeOffset,
                        transferTotalBytes
                    )

                    let result = try await downloadResumable(
                        item: item,
                        folder: folder,
                        prepared: prepared
                    )
                    savedName = result.savedName
                }

                item.progress = 1
                item.transferState = .completed
                item.outputFileName = savedName
                transferProcessed += 1
                transferCompletedBytes += item.fileSize
                transferCurrentBytes = max(
                    transferCurrentBytes,
                    transferCompletedBytes
                )
            } catch is CancellationError {
                item.transferState = .paused("已停止，可以继续传输")
                transferProcessed += 1
                break
            } catch {
                if includeSidecarFiles || item.fileSize <= 0 {
                    item.transferState = .failed(error.localizedDescription)
                } else {
                    item.transferState = .paused(error.localizedDescription)
                }
                interruptions += 1
                transferProcessed += 1
            }
        }

        if !stopRequested && interruptions == 0 {
            transferCurrentBytes = transferTotalBytes
        }
        isTransferring = false
        activeProgress = nil
        transferStartedAt = nil
        endTransferActivity()

        if stopRequested {
            let remaining = queue.filter { $0.transferState == .queued }.count
            transferMessage = "已停止，\(remaining) 个文件未拷贝；已写入的数据已保留。"
        } else if interruptions > 0 {
            let completed = queue.count(where: { $0.transferState == .completed })
            let skipped = queue.count(where: { $0.transferState == .skipped })
            transferMessage = "完成 \(completed) 个，跳过 \(skipped) 个，\(interruptions) 个已暂停，可重新选择后继续。"
        } else if !queue.isEmpty {
            let completed = queue.count(where: { $0.transferState == .completed })
            let skipped = queue.count(where: { $0.transferState == .skipped })
            transferMessage = "已拷贝 \(completed) 个文件，跳过 \(skipped) 个已存在文件。"
        }
    }

    private func downloadWithFramework(
        item: PhoneMediaItem,
        folder: URL,
        outputName: String,
        includeSidecarFiles: Bool
    ) async throws -> String? {
        try await withCheckedThrowingContinuation { continuation in
            let options: [ICDownloadOption: Any] = [
                .downloadsDirectoryURL: folder,
                .saveAsFilename: outputName,
                .overwrite: false,
                .sidecarFiles: includeSidecarFiles
            ]

            let progress = item.file.requestDownload(options: options) {
                @Sendable [weak self, weak item] savedFilename, error in
                Task { @MainActor [weak self, weak item] in
                    self?.activeProgress = nil
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        if let item {
                            item.progress = 1
                        }
                        continuation.resume(returning: savedFilename)
                    }
                }
            }

            activeProgress = progress
            if let progress {
                Task { @MainActor [weak self, weak item] in
                    while self?.activeProgress === progress && !progress.isFinished {
                        self?.updateTransferProgress(
                            for: item,
                            fraction: progress.fractionCompleted
                        )
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                }
            }
        }
    }

    private func prepareDownload(
        item: PhoneMediaItem,
        folder: URL,
        occupiedNames: inout Set<String>
    ) throws -> DownloadPreparation {
        let fileManager = FileManager.default
        let partialFolder = partialDirectory(for: folder)
        try fileManager.createDirectory(
            at: partialFolder,
            withIntermediateDirectories: true
        )

        var manifest = loadManifest(folder: folder)

        if var checkpoint = manifest.entries[item.resumeKey],
           checkpoint.expectedBytes == item.fileSize,
           checkpoint.sourceName == item.fileName,
           MediaFileName.sanitized(checkpoint.destinationName)
            == checkpoint.destinationName,
           MediaFileName.sanitized(checkpoint.partialName)
            == checkpoint.partialName {
            let destinationURL = folder.appendingPathComponent(
                checkpoint.destinationName
            )

            if fileManager.fileExists(atPath: destinationURL.path) {
                if fileSize(at: destinationURL) == checkpoint.expectedBytes {
                    manifest.entries.removeValue(forKey: item.resumeKey)
                    try saveManifest(manifest, folder: folder)
                    let partialURL = partialFolder.appendingPathComponent(
                        checkpoint.partialName
                    )
                    try? fileManager.removeItem(at: partialURL)
                    return .skipped(checkpoint.destinationName)
                }
            }

            if occupiedNames.map({ $0.lowercased() })
                .contains(checkpoint.destinationName.lowercased()) {
                checkpoint.destinationName = MediaFileName.uniqueName(
                    for: checkpoint.destinationName,
                    occupiedNames: occupiedNames
                )
            }

            let partialURL = partialFolder.appendingPathComponent(
                checkpoint.partialName
            )
            if !fileManager.fileExists(atPath: partialURL.path) {
                try createEmptyFile(at: partialURL)
            }

            let partialBytes = fileSize(at: partialURL)
            if partialBytes > checkpoint.expectedBytes {
                try? fileManager.removeItem(at: partialURL)
                manifest.entries.removeValue(forKey: item.resumeKey)
                try saveManifest(manifest, folder: folder)
            } else {
                checkpoint.receivedBytes = partialBytes
                checkpoint.updatedAt = Date()
                occupiedNames.insert(checkpoint.destinationName)
                manifest.entries[item.resumeKey] = checkpoint
                try saveManifest(manifest, folder: folder)

                if partialBytes == checkpoint.expectedBytes {
                    _ = try finalizeResumableDownload(
                        item: item,
                        folder: folder,
                        checkpoint: checkpoint
                    )
                    item.outputFileName = checkpoint.destinationName
                    return .skipped(checkpoint.destinationName)
                }

                return .ready(
                    PreparedDownload(
                        checkpoint: checkpoint,
                        resumeOffset: partialBytes
                    )
                )
            }
        } else if let stale = manifest.entries.removeValue(
            forKey: item.resumeKey
        ) {
            let stalePartial = partialFolder.appendingPathComponent(
                stale.partialName
            )
            try? fileManager.removeItem(at: stalePartial)
            try saveManifest(manifest, folder: folder)
        }

        let preferredName = MediaFileName.sanitized(
            item.file.originalFilename ?? item.fileName
        )
        if existingMatchingFile(
            named: preferredName,
            expectedBytes: item.fileSize,
            in: folder
        ) != nil {
            return .skipped(preferredName)
        }

        let outputName = MediaFileName.uniqueName(
            for: preferredName,
            occupiedNames: occupiedNames
        )
        let partialName = "\(UUID().uuidString).part"
        let partialURL = partialFolder.appendingPathComponent(partialName)
        try createEmptyFile(at: partialURL)
        occupiedNames.insert(outputName)

        let checkpoint = TransferCheckpoint(
            sourceName: item.fileName,
            expectedBytes: item.fileSize,
            destinationName: outputName,
            partialName: partialName,
            receivedBytes: 0,
            updatedAt: Date()
        )
        manifest.entries[item.resumeKey] = checkpoint
        try saveManifest(manifest, folder: folder)
        return .ready(
            PreparedDownload(checkpoint: checkpoint, resumeOffset: 0)
        )
    }

    private func downloadResumable(
        item: PhoneMediaItem,
        folder: URL,
        prepared: PreparedDownload
    ) async throws -> ResumableDownloadResult {
        var checkpoint = prepared.checkpoint
        var receivedBytes = prepared.resumeOffset
        var manifest = loadManifest(folder: folder)
        let partialURL = partialDirectory(for: folder).appendingPathComponent(
            checkpoint.partialName
        )

        while receivedBytes < checkpoint.expectedBytes {
            if stopRequested {
                throw CancellationError()
            }

            let remaining = checkpoint.expectedBytes - receivedBytes
            let requestLength = min(transferChunkSize, remaining)
            let data = try await readData(
                from: item.file,
                offset: receivedBytes,
                length: requestLength
            )
            guard !data.isEmpty else {
                throw ResumableTransferError.emptyRead
            }
            guard Int64(data.count) <= remaining else {
                throw ResumableTransferError.sizeMismatch(
                    expected: checkpoint.expectedBytes,
                    received: receivedBytes + Int64(data.count)
                )
            }

            let writeOffset = receivedBytes
            try await writeData(data, to: partialURL, offset: writeOffset)
            receivedBytes += Int64(data.count)
            transferSessionBytes += Int64(data.count)

            checkpoint.receivedBytes = receivedBytes
            checkpoint.updatedAt = Date()
            manifest.entries[item.resumeKey] = checkpoint
            try saveManifest(manifest, folder: folder)

            item.progress = fraction(
                receivedBytes,
                total: checkpoint.expectedBytes
            )
            transferCurrentBytes = min(
                transferCompletedBytes + receivedBytes,
                transferTotalBytes
            )
        }

        let savedName = try finalizeResumableDownload(
            item: item,
            folder: folder,
            checkpoint: checkpoint
        )
        return ResumableDownloadResult(
            savedName: savedName,
            resumedBytes: prepared.resumeOffset
        )
    }

    private func finalizeResumableDownload(
        item: PhoneMediaItem,
        folder: URL,
        checkpoint: TransferCheckpoint
    ) throws -> String {
        let fileManager = FileManager.default
        let partialURL = partialDirectory(for: folder).appendingPathComponent(
            checkpoint.partialName
        )
        let destinationURL = folder.appendingPathComponent(
            checkpoint.destinationName
        )

        let receivedBytes = fileSize(at: partialURL)
        guard receivedBytes == checkpoint.expectedBytes else {
            throw ResumableTransferError.sizeMismatch(
                expected: checkpoint.expectedBytes,
                received: receivedBytes
            )
        }
        guard !fileManager.fileExists(atPath: destinationURL.path) else {
            if fileSize(at: destinationURL) == checkpoint.expectedBytes {
                try? fileManager.removeItem(at: partialURL)
                var manifest = loadManifest(folder: folder)
                manifest.entries.removeValue(forKey: item.resumeKey)
                try saveManifest(manifest, folder: folder)
                return checkpoint.destinationName
            }
            throw ResumableTransferError.destinationExists(
                checkpoint.destinationName
            )
        }

        try fileManager.moveItem(at: partialURL, to: destinationURL)

        var manifest = loadManifest(folder: folder)
        manifest.entries.removeValue(forKey: item.resumeKey)
        try saveManifest(manifest, folder: folder)
        return destinationURL.lastPathComponent
    }

    private func readData(
        from file: ICCameraFile,
        offset: Int64,
        length: Int64
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            file.requestReadData(
                atOffset: off_t(offset),
                length: off_t(length)
            ) { @Sendable data, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(
                        throwing: ResumableTransferError.emptyRead
                    )
                }
            }
        }
    }

    private func writeData(
        _ data: Data,
        to url: URL,
        offset: Int64
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
        }.value
    }

    private func markResumableItems() {
        guard !isTransferring else { return }
        guard let destinationFolder else { return }
        let manifest = loadManifest(folder: destinationFolder)
        let partialFolder = partialDirectory(for: destinationFolder)

        for item in items {
            guard let checkpoint = manifest.entries[item.resumeKey],
                  checkpoint.expectedBytes == item.fileSize,
                  checkpoint.sourceName == item.fileName
            else {
                continue
            }

            let partialURL = partialFolder.appendingPathComponent(
                checkpoint.partialName
            )
            let bytes = fileSize(at: partialURL)
            guard bytes > 0, bytes <= checkpoint.expectedBytes else {
                continue
            }

            item.transferState = .paused("检测到未完成传输，可以继续")
            item.progress = fraction(bytes, total: checkpoint.expectedBytes)
            item.outputFileName = checkpoint.destinationName
        }
    }

    private func loadManifest(folder: URL) -> TransferManifest {
        guard let data = try? Data(
            contentsOf: manifestURL(for: folder)
        ) else {
            return TransferManifest()
        }
        return (try? JSONDecoder().decode(TransferManifest.self, from: data))
            ?? TransferManifest()
    }

    private func saveManifest(
        _ manifest: TransferManifest,
        folder: URL
    ) throws {
        let stateFolder = stateDirectory(for: folder)
        try FileManager.default.createDirectory(
            at: stateFolder,
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(manifest)
        try data.write(
            to: manifestURL(for: folder),
            options: .atomic
        )
    }

    private func stateDirectory(for folder: URL) -> URL {
        folder.appendingPathComponent(stateFolderName, isDirectory: true)
    }

    private func partialDirectory(for folder: URL) -> URL {
        stateDirectory(for: folder)
            .appendingPathComponent("partials", isDirectory: true)
    }

    private func manifestURL(for folder: URL) -> URL {
        stateDirectory(for: folder)
            .appendingPathComponent("transfer-state.json")
    }

    private func createEmptyFile(at url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            return
        }
        guard FileManager.default.createFile(
            atPath: url.path,
            contents: Data()
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(
            atPath: url.path
        ), let number = attributes[.size] as? NSNumber else {
            return 0
        }
        return number.int64Value
    }

    private func fraction(_ value: Int64, total: Int64) -> Double {
        guard total > 0 else { return 0 }
        return min(max(Double(value) / Double(total), 0), 1)
    }

    private func existingMatchingFile(
        named fileName: String,
        expectedBytes: Int64,
        in folder: URL
    ) -> URL? {
        let url = folder.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path),
              fileSize(at: url) == expectedBytes
        else {
            return nil
        }

        let values = try? url.resourceValues(
            forKeys: [.isRegularFileKey]
        )
        guard values?.isRegularFile == true else { return nil }
        return url
    }

    private func markSkipped(
        _ item: PhoneMediaItem,
        fileName: String
    ) {
        item.progress = 1
        item.transferState = .skipped
        item.outputFileName = fileName
        transferProcessed += 1
        transferCompletedBytes += item.fileSize
        transferCurrentBytes = max(
            transferCurrentBytes,
            transferCompletedBytes
        )
    }

    private func updateTransferProgress(
        for item: PhoneMediaItem?,
        fraction: Double
    ) {
        guard let item else { return }
        let clampedFraction = min(max(fraction, 0), 1)
        item.progress = clampedFraction

        let activeBytes = Int64(Double(item.fileSize) * clampedFraction)
        let nextBytes = min(
            transferCompletedBytes + activeBytes,
            transferTotalBytes
        )
        transferSessionBytes += max(nextBytes - transferCurrentBytes, 0)
        transferCurrentBytes = nextBytes
    }

    private func endTransferActivity() {
        guard let transferActivityToken else { return }
        ProcessInfo.processInfo.endActivity(transferActivityToken)
        self.transferActivityToken = nil
    }

    private func compare<T: Comparable>(_ lhs: T?, _ rhs: T?) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (lhs?, rhs?):
            if lhs < rhs { return .orderedAscending }
            if lhs > rhs { return .orderedDescending }
            return .orderedSame
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedAscending
        case (_, nil):
            return .orderedDescending
        }
    }

    private static func defaultDestinationFolder() -> URL {
        let pictures = FileManager.default.urls(
            for: .picturesDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return pictures.appendingPathComponent("iPhone 导入", isDirectory: true)
    }

    private static func savedDestinationFolder() -> URL? {
        guard let path = UserDefaults.standard.string(
            forKey: destinationDefaultsKey
        ), !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

struct PhoneDevice: Identifiable {
    let id: String
    let camera: ICCameraDevice

    var name: String {
        camera.name ?? "iPhone"
    }
}

extension MediaLibraryStore: @preconcurrency ICDeviceBrowserDelegate {
    func deviceBrowser(
        _ browser: ICDeviceBrowser,
        didAdd device: ICDevice,
        moreComing: Bool
    ) {
        guard let camera = device as? ICCameraDevice else { return }
        let id = camera.persistentIDString ?? camera.uuidString ?? UUID().uuidString
        guard !devices.contains(where: { $0.camera === camera }) else { return }

        devices.append(PhoneDevice(id: id, camera: camera))
        if selectedDeviceID == nil {
            selectDevice(id)
        }
    }

    func deviceBrowser(
        _ browser: ICDeviceBrowser,
        didRemove device: ICDevice,
        moreGoing: Bool
    ) {
        devices.removeAll { $0.camera === device }
        if let openedDevice, openedDevice === device {
            closeCurrentDevice()
            selectedDeviceID = nil
            connectionMessage = "iPhone 已断开"
        }
    }
}

extension MediaLibraryStore: @preconcurrency ICDeviceDelegate {
    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        guard let camera = device as? ICCameraDevice else { return }
        if let error {
            errorMessage = "无法打开 iPhone 会话：\(error.localizedDescription)"
            connectionMessage = "连接失败"
            isCataloging = false
            return
        }

        camera.mediaPresentation = .originalAssets
        connectionMessage = "已连接，正在读取媒体列表…"
        refreshCatalog()
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        if let error {
            errorMessage = "关闭设备会话时出错：\(error.localizedDescription)"
        }
    }

    func didRemove(_ device: ICDevice) {
        devices.removeAll { $0.camera === device }
    }
}

extension MediaLibraryStore: @preconcurrency ICCameraDeviceDelegate {
    func cameraDevice(
        _ camera: ICCameraDevice,
        didAdd items: [ICCameraItem]
    ) {
        guard camera === openedDevice else { return }
        refreshCatalog()
    }

    func cameraDevice(
        _ camera: ICCameraDevice,
        didRemove items: [ICCameraItem]
    ) {
        guard camera === openedDevice else { return }
        refreshCatalog()
    }

    func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveThumbnail thumbnail: CGImage?,
        for item: ICCameraItem,
        error: Error?
    ) {}

    func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveMetadata metadata: [AnyHashable: Any]?,
        for item: ICCameraItem,
        error: Error?
    ) {}

    func cameraDevice(
        _ camera: ICCameraDevice,
        didRenameItems items: [ICCameraItem]
    ) {
        guard camera === openedDevice else { return }
        refreshCatalog()
    }

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    func cameraDevice(
        _ camera: ICCameraDevice,
        didReceivePTPEvent eventData: Data
    ) {}

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        guard device === openedDevice else { return }
        refreshCatalog()
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice else { return }
        if device === openedDevice {
            refreshCatalog()
        } else {
            open(camera)
        }
    }

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        connectionMessage = "请解锁 iPhone 并允许此电脑访问"
    }
}

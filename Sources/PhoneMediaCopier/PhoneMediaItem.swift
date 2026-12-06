import AppKit
import Foundation
import ImageCaptureCore
import Observation
import PhoneMediaCore

enum TransferState: Equatable {
    case ready
    case queued
    case downloading
    case completed
    case skipped
    case paused(String)
    case failed(String)

    var displayName: String {
        switch self {
        case .ready:
            "未拷贝"
        case .queued:
            "等待中"
        case .downloading:
            "拷贝中"
        case .completed:
            "已完成"
        case .skipped:
            "已存在"
        case .paused:
            "可继续"
        case .failed:
            "失败"
        }
    }
}

@MainActor
@Observable
final class PhoneMediaItem: Identifiable {
    nonisolated let id: String
    let sourceDeviceID: String
    let sourceAssetID: String
    let file: ICCameraFile
    let fileName: String
    let kind: MediaKind
    let fileSize: Int64
    let creationDate: Date?
    let duration: TimeInterval
    let width: Int
    let height: Int

    var thumbnail: NSImage?
    var didRequestThumbnail = false
    var transferState: TransferState = .ready
    var progress: Double = 0
    var outputFileName: String?

    init(id: String, sourceDeviceID: String, file: ICCameraFile) {
        self.id = id
        self.sourceDeviceID = sourceDeviceID
        sourceAssetID = file.originatingAssetID
            ?? file.groupUUID
            ?? file.burstUUID
            ?? ""
        self.file = file

        let filename = file.originalFilename ?? file.name ?? "未命名媒体"
        fileName = MediaFileName.sanitized(filename)
        kind = MediaKind.classify(uti: file.uti, fileName: fileName)
        fileSize = max(Int64(file.fileSize), 0)
        creationDate = file.creationDate ?? file.fileCreationDate ?? file.exifCreationDate
        duration = max(file.duration, 0)
        width = file.width
        height = file.height
    }

    var dimensionsText: String? {
        guard width > 0, height > 0 else { return nil }
        return "\(width) × \(height)"
    }

    var durationText: String? {
        guard kind == .video, duration > 0 else { return nil }
        let totalSeconds = Int(duration.rounded())
        return String(
            format: "%d:%02d",
            totalSeconds / 60,
            totalSeconds % 60
        )
    }

    var resumeKey: String {
        let timestamp = Int64((creationDate?.timeIntervalSince1970 ?? 0).rounded())
        return [
            sourceDeviceID,
            sourceAssetID,
            fileName,
            String(fileSize),
            String(timestamp),
            "\(width)x\(height)"
        ].joined(separator: "|")
    }
}

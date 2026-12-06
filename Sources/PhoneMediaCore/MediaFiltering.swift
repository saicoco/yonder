import Foundation

public enum MediaKind: String, CaseIterable, Identifiable, Sendable {
    case image
    case video
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .image:
            "图片"
        case .video:
            "视频"
        case .other:
            "其他"
        }
    }

    public var systemImage: String {
        switch self {
        case .image:
            "photo"
        case .video:
            "film"
        case .other:
            "doc"
        }
    }

    public static func classify(uti: String?, fileName: String) -> MediaKind {
        let normalizedUTI = uti?.lowercased()

        if normalizedUTI == "public.image" {
            return .image
        }
        if normalizedUTI == "public.movie" || normalizedUTI == "public.video" {
            return .video
        }

        let fileExtension = (fileName as NSString).pathExtension.lowercased()
        if Self.videoExtensions.contains(fileExtension) {
            return .video
        }
        if Self.imageExtensions.contains(fileExtension) {
            return .image
        }
        return .other
    }

    private static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "avi", "mkv", "webm", "3gp", "mts", "m2ts"
    ]

    private static let imageExtensions: Set<String> = [
        "heic", "heif", "jpg", "jpeg", "png", "tif", "tiff", "gif",
        "dng", "raw", "cr2", "cr3", "nef", "arw"
    ]
}

public enum MediaFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case images
    case videos

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all:
            "全部"
        case .images:
            "图片"
        case .videos:
            "视频"
        }
    }

    public func matches(_ kind: MediaKind) -> Bool {
        switch self {
        case .all:
            kind == .image || kind == .video
        case .images:
            kind == .image
        case .videos:
            kind == .video
        }
    }
}

public enum MediaSortKey: String, CaseIterable, Identifiable, Sendable {
    case date
    case size
    case name

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .date:
            "拍摄日期"
        case .size:
            "文件大小"
        case .name:
            "文件名"
        }
    }
}

public enum MediaFileName {
    public static func sanitized(_ preferredName: String) -> String {
        let name = URL(fileURLWithPath: preferredName).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "未命名媒体" : name
    }

    public static func uniqueName(
        for preferredName: String,
        occupiedNames: Set<String>
    ) -> String {
        let name = sanitized(preferredName)
        let comparisonNames = Set(occupiedNames.map { $0.lowercased() })
        guard comparisonNames.contains(name.lowercased()) else {
            return name
        }

        let nsName = name as NSString
        let fileExtension = nsName.pathExtension
        let baseName = nsName.deletingPathExtension
        var suffix = 2

        while true {
            let candidate: String
            if fileExtension.isEmpty {
                candidate = "\(baseName) (\(suffix))"
            } else {
                candidate = "\(baseName) (\(suffix)).\(fileExtension)"
            }

            if !comparisonNames.contains(candidate.lowercased()) {
                return candidate
            }
            suffix += 1
        }
    }
}

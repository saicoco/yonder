import XCTest
@testable import PhoneMediaCore

final class MediaFilteringTests: XCTestCase {
    func testClassifiesAppleMediaUTIs() {
        XCTAssertEqual(
            MediaKind.classify(uti: "public.image", fileName: "IMG_0001.HEIC"),
            .image
        )
        XCTAssertEqual(
            MediaKind.classify(uti: "public.movie", fileName: "IMG_0002.MOV"),
            .video
        )
    }

    func testUsesExtensionWhenUTIIsMissing() {
        XCTAssertEqual(
            MediaKind.classify(uti: nil, fileName: "clip.000.MP4"),
            .video
        )
        XCTAssertEqual(
            MediaKind.classify(uti: nil, fileName: "still.HEIC"),
            .image
        )
        XCTAssertEqual(
            MediaKind.classify(uti: "public.data", fileName: "notes.txt"),
            .other
        )
    }

    func testFiltersOnlyRequestedKind() {
        XCTAssertTrue(MediaFilter.all.matches(.image))
        XCTAssertTrue(MediaFilter.all.matches(.video))
        XCTAssertFalse(MediaFilter.all.matches(.other))
        XCTAssertTrue(MediaFilter.images.matches(.image))
        XCTAssertFalse(MediaFilter.images.matches(.video))
        XCTAssertTrue(MediaFilter.videos.matches(.video))
    }

    func testFilenameIsSanitizedAndCollisionGetsSuffix() {
        XCTAssertEqual(
            MediaFileName.sanitized("../../IMG_0001.MOV"),
            "IMG_0001.MOV"
        )
        XCTAssertEqual(
            MediaFileName.uniqueName(
                for: "IMG_0001.MOV",
                occupiedNames: ["img_0001.mov", "IMG_0001 (2).MOV"]
            ),
            "IMG_0001 (3).MOV"
        )
    }
}

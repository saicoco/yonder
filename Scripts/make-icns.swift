import Foundation

guard CommandLine.arguments.count == 9 else {
    FileHandle.standardError.write(
        Data(
            "用法：make-icns.swift <输出 .icns> <16> <32> <64> <128> <256> <512> <1024>\n"
                .utf8
        )
    )
    exit(64)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let iconTypes = [
    "icp4", "icp5", "icp6", "ic07", "ic08", "ic09", "ic10"
]

var body = Data()
for (index, iconType) in iconTypes.enumerated() {
    let pngURL = URL(fileURLWithPath: CommandLine.arguments[index + 2])
    let png = try Data(contentsOf: pngURL)
    body.append(contentsOf: iconType.utf8)
    body.appendBigEndian(UInt32(png.count + 8))
    body.append(png)
}

var file = Data("icns".utf8)
file.appendBigEndian(UInt32(body.count + 8))
file.append(body)
try file.write(to: outputURL)

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        var bigEndian = value.bigEndian
        Swift.withUnsafeBytes(of: &bigEndian) { bytes in
            append(contentsOf: bytes)
        }
    }
}

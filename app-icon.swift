// 从桌面的图标源文件生成安卓、iOS 和网页版的 App 图标，需要 macOS。
// 用法：swift app-icon.swift ../desktop/build/icon.svg
import AppKit
import ImageIO

let source = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

func matches(_ pattern: String) -> [[String]] {
    try! NSRegularExpression(pattern: pattern).matches(in: source, range: NSRange(source.startIndex..., in: source)).map { match in
        (0..<match.numberOfRanges).map { String(source[Range(match.range(at: $0), in: source)!]) }
    }
}

// 底板在 1024 画布的 100 到 924，图形是两条路径。源文件结构变了就停下，不生成错的图标。
let rects = matches("<rect [^>]*/>").map { $0[0] }
let paths = matches("<path fill=\"([^\"]+)\" d=\"([^\"]+)\" />")
let stops = matches("stop-color=\"(#[0-9a-f]{6})\"")
precondition(rects.count == 2 && paths.count == 2 && stops.count == 2 && rects[0].contains("x=\"100\" y=\"100\" width=\"824\" height=\"824\""), "icon.svg 的结构变了")

/// 以画布中心为准取边长 side 的区域。
func crop(_ svg: String, _ side: Int) -> String {
    let edge = (1024 - side) / 2
    return svg.replacingOccurrences(of: "viewBox=\"0 0 1024 1024\"", with: "viewBox=\"\(edge) \(edge) \(side) \(side)\"")
}

// 铺满的底色，不带圆角和沿圆角的亮边。
let filled = source.replacingOccurrences(of: rects[0], with: "<rect width=\"1024\" height=\"1024\" fill=\"url(#base)\" />")
    .replacingOccurrences(of: rects[1], with: "")

func png(_ svg: String, _ size: Int, _ path: String, opaque: Bool = false) {
    let image = NSImage(data: Data(svg.utf8))!
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue)!
    context.interpolationQuality = .high
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    let file = CGImageDestinationCreateWithURL(root.appendingPathComponent(path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(file), path)
}

func text(_ content: String, _ path: String) throws {
    let file = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try content.write(to: file, atomically: true, encoding: .utf8)
}

// 安卓：旧系统用普通图标，8.0 起用分层图标。
let res = "android/app/src/main/res/"
for (density, size) in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)] {
    png(source, size, res + "mipmap-\(density)/ic_launcher.png")
}
// 分层图标共 108dp，遮罩内可见 72dp。底板对应可见部分，所以画布是 824 * 108 / 72 = 1236。
let shapes = paths.map { "        <path android:fillColor=\"\($0[1])\" android:pathData=\"\($0[2])\" />" }.joined(separator: "\n")
let header = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<!-- 由 app-icon.swift 生成 -->\n"
try text(header + """
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp"
    android:viewportWidth="1236" android:viewportHeight="1236">
    <group android:translateX="106" android:translateY="106">
\(shapes)
    </group>
</vector>

""", res + "drawable/ic_launcher_foreground.xml")
try text(header + """
<shape xmlns:android="http://schemas.android.com/apk/res/android">
    <gradient android:angle="270" android:startColor="\(stops[0][1])" android:endColor="\(stops[1][1])" />
</shape>

""", res + "drawable/ic_launcher_background.xml")
// 单色图层只取形状，由系统上色，和前景共用。
try text(header + """
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>

""", res + "mipmap-anydpi-v26/ic_launcher.xml")

// iOS：尺寸以 Contents.json 为准。
let set = "ios/Runner/Assets.xcassets/AppIcon.appiconset/"
let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(set + "Contents.json"))) as! [String: Any]
for image in contents["images"] as! [[String: String]] {
    let points = Double(image["size"]!.split(separator: "x")[0])!, scale = Double(image["scale"]!.dropLast())!
    png(crop(filled, 824), Int(points * scale), set + image["filename"]!, opaque: true)
}

// 网页版。图标内容变了要换文件名，否则已安装的可能不更新。
for size in [192, 512] {
    png(source, size, "web/icons/tenon-\(size).png")
    // 可遮罩图标只保证中间直径 80% 的圆可见，四周多留一点。
    png(crop(filled, 900), size, "web/icons/tenon-maskable-\(size).png", opaque: true)
}
png(crop(filled, 824), 180, "web/icons/tenon-apple-180.png", opaque: true)
png(crop(source, 824), 32, "web/icons/tenon-favicon-32.png")

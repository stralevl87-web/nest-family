import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Reproduce the approved Brand/NestModern.svg on each Apple platform.
// No downloads or third-party dependencies. Run from any directory.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let brand = root.appendingPathComponent("Brand")
let fm = FileManager.default
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(red: r/255, green: g/255, blue: b/255, alpha: 1)
}
func render(_ size: Int, to url: URL, mac: Bool) throws {
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size * 4, space: space,
        bitmapInfo: mac ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: CGFloat(size)/128, y: -CGFloat(size)/128)
    if mac {
        ctx.clear(CGRect(x: 0, y: 0, width: 128, height: 128))
        ctx.translateBy(x: 7, y: 7)
        ctx.scaleBy(x: 114.0/128.0, y: 114.0/128.0)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 128, height: 128), cornerWidth: 28, cornerHeight: 28, transform: nil))
        ctx.clip()
    }
    let gradient = CGGradient(colorsSpace: space, colors: [rgb(117,149,135),rgb(40,78,64)] as CFArray, locations: [0,1])!
    ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 128,y: 128), options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    ctx.setStrokeColor(rgb(245,244,233)); ctx.setLineWidth(5.5)
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x:31,y:59)); ctx.addLine(to: CGPoint(x:59,y:33))
    ctx.addQuadCurve(to: CGPoint(x:69,y:33),control: CGPoint(x:64,y:29))
    ctx.addLine(to: CGPoint(x:97,y:59))
    ctx.move(to: CGPoint(x:40,y:56)); ctx.addLine(to: CGPoint(x:40,y:86))
    ctx.addQuadCurve(to: CGPoint(x:48,y:94),control: CGPoint(x:40,y:94))
    ctx.addLine(to: CGPoint(x:80,y:94))
    ctx.addQuadCurve(to: CGPoint(x:88,y:86),control: CGPoint(x:88,y:94))
    ctx.addLine(to: CGPoint(x:88,y:56)); ctx.strokePath()
    ctx.setFillColor(rgb(245,244,233))
    ctx.move(to: CGPoint(x:64,y:82))
    ctx.addCurve(to: CGPoint(x:49,y:61),control1: CGPoint(x:59,y:77),control2: CGPoint(x:47,y:70))
    ctx.addCurve(to: CGPoint(x:64,y:60),control1: CGPoint(x:51,y:53),control2: CGPoint(x:61,y:53))
    ctx.addCurve(to: CGPoint(x:79,y:61),control1: CGPoint(x:67,y:53),control2: CGPoint(x:77,y:53))
    ctx.addCurve(to: CGPoint(x:64,y:82),control1: CGPoint(x:81,y:70),control2: CGPoint(x:69,y:77))
    ctx.closePath(); ctx.fillPath()
    guard let image = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}
func json(_ object: [String: Any], at url: URL) throws {
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted,.sortedKeys]).write(to: url, options: .atomic)
}
let info: [String:Any] = ["author":"xcode","version":1]
for platform in ["iOS","watchOS","macOS"] {
    let catalog = brand.appendingPathComponent("\(platform).xcassets")
    let set = catalog.appendingPathComponent("AppIcon.appiconset")
    try fm.createDirectory(at: set, withIntermediateDirectories: true)
    try json(["info":info], at: catalog.appendingPathComponent("Contents.json"))
    var images: [[String:String]] = []
    if platform == "macOS" {
        for pt in [16,32,128,256,512] {
            for scale in [1,2] {
                let filename = "Nest-\(pt)-\(scale)x.png"
                try render(pt*scale, to:set.appendingPathComponent(filename),mac:true)
                images.append(["idiom":"mac","size":"\(pt)x\(pt)","scale":"\(scale)x","filename":filename])
            }
        }
    } else {
        let filename = "Nest-1024.png"
        try render(1024,to:set.appendingPathComponent(filename),mac:false)
        images = [["idiom":"universal","platform":platform.lowercased(),"size":"1024x1024","filename":filename]]
    }
    try json(["info":info,"images":images],at:set.appendingPathComponent("Contents.json"))
}
print("NEST Modern assets generated for iOS, watchOS and macOS")

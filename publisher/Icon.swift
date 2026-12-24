import AppKit
let sizes = [16,32,128,256,512]
for size in sizes {
    for scale in 1...2 {
        let n = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:image)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let base = NSBezierPath(roundedRect:NSRect(x:90,y:90,width:844,height:844), xRadius:198,yRadius:198)
        NSGradient(starting:.init(srgbRed:0.02,green:0.28,blue:0.91,alpha:1), ending:.init(srgbRed:0.10,green:0.84,blue:0.98,alpha:1))!.draw(in:base,angle:68)
        func stroke(_ pts:[NSPoint], _ alpha:CGFloat) {
            let path = NSBezierPath()
            path.move(to:pts[0])
            pts.dropFirst().forEach { path.line(to:$0) }
            path.lineWidth = 67
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.withAlphaComponent(alpha).setStroke()
            path.stroke()
        }
        stroke([.init(x:257,y:390),.init(x:257,y:296),.init(x:767,y:296),.init(x:767,y:390)],0.78)
        stroke([.init(x:512,y:442),.init(x:512,y:750)],1)
        stroke([.init(x:340,y:582),.init(x:512,y:754),.init(x:684,y:582)],1)
        NSGraphicsContext.current = nil
        let file = ".build/AppIcon.iconset/icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:file))
    }
}

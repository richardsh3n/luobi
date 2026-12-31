import AppKit
import Foundation
let dir = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
let cs = CGColorSpace(name:CGColorSpace.sRGB)!
func rgb(_ c:Int, _ a:Double = 1)->CGColor {
    CGColor(colorSpace:cs,components:[Double((c>>16)&255)/255,Double((c>>8)&255)/255,Double(c&255)/255,a])!
}
for size in [16,32,128,256,512] {
    for factor in [1,2] {
        let pixels=size*factor
        let scale=Double(pixels)/1024.0
        let g=CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:0,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.scaleBy(x:scale,y:scale)
        g.translateBy(x:0,y:1024);g.scaleBy(x:1,y:-1)
        let inset:Double=pixels<64 ? 74:101
        let bounds=CGRect(x:inset,y:inset,width:1024-2*inset,height:1024-2*inset)
        let box=CGPath(roundedRect:bounds,cornerWidth:191,cornerHeight:191,transform:nil)
        g.saveGState()
        g.setShadow(offset:CGSize(width:0,height:-12*scale),blur:23*scale,color:rgb(0x132775,0.28))
        g.setFillColor(rgb(0x254AD6));g.addPath(box);g.fillPath()
        g.restoreGState()
        g.saveGState();g.addPath(box);g.clip()
        let stripe=CGGradient(colorsSpace:cs,colors:[rgb(0x7099FF),rgb(0x3C67F4),rgb(0x2549D7),rgb(0x1B32B2)] as CFArray,locations:[0,0.36,0.76,1])!
        g.drawLinearGradient(stripe,start:.init(x:315,y:86),end:.init(x:686,y:936),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        let glow=CGGradient(colorsSpace:cs,colors:[rgb(0x8FDFFF,0.33),rgb(0x89C5FF,0)] as CFArray,locations:[0,1])!
        g.drawRadialGradient(glow,startCenter:.init(x:800,y:175),startRadius:0,endCenter:.init(x:759,y:204),endRadius:560,options:[])
        if pixels>=128 {
            g.setStrokeColor(rgb(0xFFFFFF,0.33));g.setLineWidth(7);g.addPath(box);g.strokePath()
        }
        let path=CGMutablePath()
        path.move(to:.init(x:237,y:602))
        path.addCurve(to:.init(x:645,y:292),control1:.init(x:388,y:534),control2:.init(x:680,y:195))
        path.addCurve(to:.init(x:391,y:735),control1:.init(x:619,y:365),control2:.init(x:261,y:785))
        path.addCurve(to:.init(x:738,y:582),control1:.init(x:474,y:703),control2:.init(x:604,y:538))
        g.setLineCap(.round);g.setLineJoin(.round);g.setLineWidth(pixels<64 ? 82:67)
        g.setShadow(offset:.init(width:0,height:-8*scale),blur:11*scale,color:rgb(0x0A2461,0.24))
        g.addPath(path);g.setStrokeColor(rgb(0xffffff));g.strokePath()
        g.setFillColor(rgb(0x9FF9E8));g.fillEllipse(in:.init(x:740,y:665,width:76,height:76))
        g.restoreGState()
        let b=NSBitmapImageRep(cgImage:g.makeImage()!)
        let data=b.representation(using:.png,properties:[:])!
        try data.write(to:dir.appendingPathComponent("icon_\(size)x\(size)"+(factor==2 ? "@2x":"")+".png"))
    }
}

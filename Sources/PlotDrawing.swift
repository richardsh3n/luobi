import AppKit
import CoreGraphics
import PDFKit
import ImageIO
import UniformTypeIdentifiers

enum PlotDrawing {
    static let cache:NSCache<NSString,AnyObject> = {
        let c=NSCache<NSString,AnyObject>();c.totalCostLimit=110*1024*1024;return c
    }()
    static func background(_ doc:Manuscript)->CGImage? {
        if let data=doc.background {
            let k="data-\(data.hashValue)" as NSString
            if let r=cache.object(forKey:k) as? NSBitmapImageRep {return r.cgImage}
            if let img=PaperScan.from(data) {cache.setObject(NSBitmapImageRep(cgImage:img),forKey:k,cost:img.bytesPerRow*img.height);return img}
            return nil
        }
        guard doc.template == .engine,let n=doc.templatePage,(0..<7).contains(n) else{return nil}
        let k="engine-\(n)" as NSString
        if let r=cache.object(forKey:k) as? NSBitmapImageRep {return r.cgImage}
        let url=Bundle.main.url(forResource:"Engine",withExtension:"pdf") ?? URL(fileURLWithPath:"Resources/Engine.pdf")
        if let img=try? PaperScan.image(url,page:n) {
            cache.setObject(NSBitmapImageRep(cgImage:img),forKey:k,cost:img.bytesPerRow*img.height);return img
        }
        return nil
    }
    static func inkPath(_ glyph:Glyph,lo:Int=0,hi:Int?=nil)->CGPath {
        let path=CGMutablePath(),end=min(hi ?? glyph.count,glyph.count)
        if lo>=end {return path}
        for i in max(lo,0)..<end {
            let s=glyph[i]
            if let p=s.first {path.move(to:p.cg)}
            for v in s.dropFirst(){path.addLine(to:v.cg)}
        }
        return path
    }
    static func stroke(_ paths:Glyph,_ f:Format,context ctx:CGContext,minimum:Double=0) {
        ctx.setLineCap(.round);ctx.setLineJoin(.round)
        ctx.setStrokeColor(red:0.08,green:0.10,blue:0.135,alpha:1)
        ctx.setLineWidth(max(minimum,f.nib))
        for i in stride(from:0,to:paths.count,by:600){
            ctx.addPath(inkPath(paths,lo:i,hi:i+600));ctx.strokePath()
        }
    }
    static func thumb(_ plan:PagePlan, page doc:Manuscript,maxEdge:Int,backdrop:Bool)->CGImage? {
        let f=doc.style,scale=Double(min(4200,max(72,maxEdge)))/max(f.width,f.height)
        let w=Int((f.width*scale).rounded()),h=Int((f.height*scale).rounded())
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        ctx.interpolationQuality = .high
        let r=CGRect(x:0,y:0,width:w,height:h)
        ctx.setFillColor(gray:1,alpha:1);ctx.fill(r)
        if backdrop,let img=background(doc) {ctx.draw(img,in:r)}
        ctx.translateBy(x:0,y:Double(h));ctx.scaleBy(x:Double(w)/f.width,y:-Double(h)/f.height)
        stroke(plan.strokes,f,context:ctx,minimum:0.48/scale)
        ctx.setStrokeColor(red:0.87,green:0.2,blue:0.16,alpha:1)
        for s in plan.missing {ctx.stroke(CGRect(x:s.at.x,y:s.at.y,width:s.width,height:s.size))}
        return ctx.makeImage()
    }
    static func preview(_ plan:PagePlan,page:Manuscript,maxEdge:Int,backdrop:Bool)throws->Data {
        guard let image=thumb(plan,page:page,maxEdge:maxEdge,backdrop:backdrop) else{throw LuobiError("无法生成纸张预览。")}
        let data=NSMutableData()
        guard let target=CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else {throw LuobiError("无法生成 PNG。")}
        CGImageDestinationAddImage(target,image,nil)
        guard CGImageDestinationFinalize(target) else {throw LuobiError("预览 PNG 编码失败。")}
        return data as Data
    }
    static func pdf(_ book:Notebook,backdrop:Bool)throws->Data {
        let buffer=NSMutableData()
        guard let consumer=CGDataConsumer(data:buffer),let ctx=CGContext(consumer:consumer,mediaBox:nil,nil) else{throw LuobiError("PDF 无法创建。")}
        var total=0
        for i in book.pages.indices {
            try autoreleasepool {
                let p=book.resolved(i),result=Typesetter.make(p)
                if let issue=result.issue {throw LuobiError(issue)}
                let underlay=backdrop ? background(p):nil
                if backdrop && (p.background != nil || p.template != .none) && underlay == nil {throw LuobiError("无法读取第 \(i+1) 页底图。")}
                for sheet in result.pages {
                    guard sheet.warnings.isEmpty && sheet.missing.isEmpty else{throw LuobiError("第 \(i+1) 页 · "+(sheet.warnings.first ?? "缺字 \(result.missingList)"))}
                    let unit=72/25.4
                    var box=CGRect(x:0,y:0,width:p.style.width*unit,height:p.style.height*unit)
                    let media=Data(bytes:&box,count:MemoryLayout<CGRect>.size)
                    ctx.beginPDFPage([kCGPDFContextMediaBox as String:media] as CFDictionary)
                    if let underlay {ctx.draw(underlay,in:box)}
                    ctx.translateBy(x:0,y:box.height);ctx.scaleBy(x:unit,y:-unit)
                    stroke(sheet.strokes,p.style,context:ctx)
                    ctx.endPDFPage()
                    total+=sheet.strokes.count
                }
            }
        }
        ctx.closePDF()
        if !backdrop && total==0 {throw LuobiError("整本报告没有笔迹。")}
        return buffer as Data
    }
}

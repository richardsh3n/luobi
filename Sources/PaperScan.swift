import Foundation
import AppKit
import Vision
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers

struct PaperGuide {
    var top:Double
    var bottom:Double
    var left:Double
    var right:Double
    var step:Double
    var lines:Int
    func apply(_ original:Format)->Format {
        var f=original
        f.left=max(0,left*f.width+0.8)
        f.right=max(0,(1-right)*f.width+0.8)
        f.pitch=step*f.height
        f.size=min(f.size,f.pitch*0.84)
        f.top=max(0,top*f.height-(f.pitch+f.size)*0.5)
        f.bottom=max(0,(1-bottom)*f.height-f.pitch*0.48)
        f.paper = .blank
        f.normalize()
        return f
    }
}
struct ScanResult {
    var ruling:PaperGuide?
    var header:ReferencePair?
    var cells:[Area]=[]
    func zones(style:Format)->[Zone] {
        cells.enumerated().compactMap { i,r in
            let w=r.w*style.width-2,h=r.h*style.height-1.6
            guard w>=4,h>=3 else{return nil}
            return .init(name:"填写区 \(i+1)",text:"",area:.init(x:r.x*style.width+1,y:r.y*style.height+0.8,w:w,h:h),center:true)
        }
    }
}
enum PaperScan {
    struct Rule {let index:Int;let a:Int;let b:Int}
    static func image(_ url:URL,page:Int=0)throws->CGImage {
        if url.pathExtension.lowercased()=="pdf" {
            guard let pdf=PDFDocument(url:url),let p=pdf.page(at:page) else{throw LuobiError("无法读取 PDF 中选定的纸张。")}
            return try render(p)
        }
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:3000] as CFDictionary)
        else {throw LuobiError("无法解码图片，请换用清晰的 JPEG、HEIC 或 PNG。")}
        return image
    }
    static func render(_ p:PDFPage)throws->CGImage {
        let box=p.bounds(for:.cropBox),swapped=abs(p.rotation/90)%2==1
        let scale=2550/max(1,max(box.width,box.height))
        let dim=CGSize(width:(swapped ? box.height:box.width)*scale,height:(swapped ? box.width:box.height)*scale)
        guard let context=CGContext(data:nil,width:max(1,Int(dim.width)),height:max(1,Int(dim.height)),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
              let page=p.pageRef else{throw LuobiError("无法生成 PDF 底图。")}
        context.setFillColor(gray:1,alpha:1);context.fill(CGRect(origin:.zero,size:dim))
        context.scaleBy(x:scale,y:scale)
        let actual=CGSize(width:dim.width/scale,height:dim.height/scale)
        context.concatenate(page.getDrawingTransform(.cropBox,rect:CGRect(origin:.zero,size:actual),rotate:0,preserveAspectRatio:true))
        context.drawPDFPage(page)
        guard let out=context.makeImage() else{throw LuobiError("PDF 底图渲染失败。")}
        return out
    }
    static func jpeg(_ image:CGImage)->Data? {
        let decoded=NSBitmapImageRep(cgImage:image)
        return decoded.representation(using:.jpeg,properties:[.compressionFactor:0.92])
    }
    static func from(_ data:Data?)->CGImage? {
        guard let data,let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
        return CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:3200] as CFDictionary)
    }
    static func straighten(_ image:CGImage) throws->CGImage {
        let r=VNDetectRectanglesRequest()
        r.maximumObservations=5;r.minimumSize=0.40;r.minimumConfidence=0.6
        r.minimumAspectRatio=0.3;r.maximumAspectRatio=1;r.quadratureTolerance=35
        try VNImageRequestHandler(cgImage:image).perform([r])
        guard let rect=r.results?.max(by:{$0.boundingBox.width*$0.boundingBox.height < $1.boundingBox.width*$1.boundingBox.height}),
              rect.boundingBox.width*rect.boundingBox.height>0.32 else {
            throw LuobiError("没有找到清晰的纸边。请让纸张四角都入镜，或直接使用原图。")
        }
        let base=CIImage(cgImage:image)
        func point(_ v:CGPoint)->CIVector {CIVector(x:v.x*base.extent.width,y:v.y*base.extent.height)}
        let output=base.applyingFilter("CIPerspectiveCorrection",parameters:[
            "inputTopLeft":point(rect.topLeft),"inputTopRight":point(rect.topRight),
            "inputBottomLeft":point(rect.bottomLeft),"inputBottomRight":point(rect.bottomRight)])
        guard output.extent.width>80,output.extent.height>80,max(output.extent.width,output.extent.height)<6000,
              let result=CIContext().createCGImage(output,from:output.extent) else {throw LuobiError("无法校正这张照片。")}
        return result
    }
    static func recognize(_ image:CGImage)throws->String {
        let r=VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.recognitionLanguages=["zh-Hans","en-US","zh-Hant"]
        r.usesLanguageCorrection=true
        try VNImageRequestHandler(cgImage:image).perform([r])
        return (r.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
    }
    // Local contrast projections find long horizontal and vertical rules. Only
    // cells with all four borders and a nearly blank interior are suggested.
    static func analyze(_ image:CGImage)->ScanResult {
        let ratio=1600.0/Double(max(image.width,image.height))
        let w=max(2,Int(Double(image.width)*ratio)),h=max(2,Int(Double(image.height)*ratio))
        guard w>120,h>120 else{return ScanResult()}
        var pixels=Array<UInt8>(repeating:255,count:w*h)
        let ok=pixels.withUnsafeMutableBytes{raw -> Bool in
            guard let ctx=CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else {return false}
            ctx.setFillColor(gray:1,alpha:1);ctx.fill(.init(x:0,y:0,width:w,height:h))
            ctx.interpolationQuality = .high
            ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h));return true
        }
        if !ok {return ScanResult()}
        func detect(_ vertical:Bool)->[Rule] {
            let rows=vertical ? w:h,cols=vertical ? h:w
            let rowStride=vertical ? 1:w,colStride=vertical ? w:1
            var result=[Rule](),peak=0,last = -100
            let d=rowStride*5
            for i in 5..<(rows-5) {
                var first=cols,end=0,count=0
                for j in stride(from:1,to:cols-1,by:2) {
                    let k=i*rowStride+j*colStride
                    let mid=Int(pixels[k])
                    let bg=(Int(pixels[k-d])+Int(pixels[k+d]))/2
                    if mid<232 && mid+16<bg {count+=2;first=min(first,j);end=j}
                }
                if Double(count)<Double(cols)*(vertical ? 0.115:0.24){continue}
                if i-last>5 {peak=0}
                if count>peak {
                    if peak>0 {result.removeLast()}
                    result.append(Rule(index:i,a:first,b:end));peak=count
                }
                last=i
            }
            return result
        }
        let rows=detect(false),cols=detect(true)
        var result=ScanResult()
        if let first=rows.first(where:{$0.index>Int(Double(h)*0.015) && $0.index<Int(Double(h)*0.17) && $0.b-$0.a>Int(Double(w)*0.48)}) {
            let y=Double(first.index)/Double(h)
            result.header=ReferencePair(name:"页眉线左端",a:Pt(Double(first.a)/Double(w),y),b:Pt(Double(first.b)/Double(w),y))
        }
        if rows.count>=3 {
            let gaps=zip(rows.dropFirst(),rows).map{$0.0.index-$0.1.index}.filter{$0>=12 && $0<h/4}
            let best=gaps.max{a,b in gaps.filter{abs($0-a)<=2}.count < gaps.filter{abs($0-b)<=2}.count} ?? 0
            if best>0 {
                var longest=[Rule](),series=[Rule]()
                for row in rows {
                    if let prev=series.last,abs(row.index-prev.index-best)>max(3,best/9) {series=[]}
                    series.append(row);if series.count>longest.count {longest=series}
                }
                if longest.count>=3,let a=longest.first,let b=longest.last {
                    let left=longest.map(\.a).sorted()[longest.count/2]
                    let right=longest.map(\.b).sorted()[longest.count/2]
                    result.ruling = PaperGuide(top:Double(a.index)/Double(h),bottom:Double(b.index)/Double(h),left:Double(left)/Double(w),right:Double(right)/Double(w),step:Double(b.index-a.index)/Double((longest.count-1)*h),lines:longest.count)
                }
            }
        }
        guard rows.count>1,cols.count>1 else{return result}
        for (a,b) in zip(rows,rows.dropFirst()) {
            if b.index-a.index<24 {continue}
            let eligible=cols.filter{ c in c.a<=a.index+6 && c.b>=b.index-6 && c.index>=max(a.a,b.a)-6 && c.index<=min(a.b,b.b)+6 }
            for (l,r) in zip(eligible,eligible.dropFirst()) {
                guard r.index-l.index>=32 else{continue}
                var dark=0,total=0
                for y in (a.index+5)..<(b.index-5) {
                    for x in (l.index+5)..<(r.index-5) {
                        if pixels[y*w+x]<156 {dark+=1};total+=1
                    }
                }
                if dark < max(8,total/1200) && result.cells.count<100 {
                    result.cells.append(.init(x:Double(l.index)/Double(w),y:Double(a.index)/Double(h),
                            w:Double(r.index-l.index)/Double(w),h:Double(b.index-a.index)/Double(h)))
                }
            }
        }
        return result
    }
}

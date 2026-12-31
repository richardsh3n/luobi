import Foundation
import CoreGraphics
import CoreText
import AppKit

@main struct HandSampleChecks {
    static var failures=0
    static func verify(_ condition:Bool,_ label:String) {
        if !condition {failures+=1}
        print(condition ? "PASS":"FAIL",label)
    }
    static func write(_ image:CGImage,_ name:String)throws {
        let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
        try png.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+"/\(name).png"))
    }
    struct Fixture {
        var image:CGImage
        var original:String
        var boxes:[CGRect]
    }
    static func sheet(_ lines:[String],rules:Bool=false,angle:Int=0,uneven:Bool=false,connected:Bool=false,noise:Bool=false,font:String="PingFangSC-Regular",dense:Bool=false)->Fixture {
        let w=920,h=lines.count*104+70
        let g=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        g.setFillColor(gray:1,alpha:1);g.fill(CGRect(x:0,y:0,width:w,height:h))
        if rules {
            g.setFillColor(gray:0.58,alpha:1)
            for r in 0...lines.count {
                g.fill(CGRect(x:19,y:h-(31+104*r),width:w-38,height:2))
            }
        }
        let face=CTFontCreateWithName(font as CFString,60,nil)
        var boxes=[CGRect]()
        var j=0
        for (r,line) in lines.enumerated() {
            var x=42+(r%2)*13
            let y=53+r*104
            for ch in line where !ch.isWhitespace {
                let attr=NSAttributedString(string:String(ch),attributes:[NSAttributedString.Key(kCTFontAttributeName as String):face,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:0.12,alpha:1)])
                let line=CTLineCreateWithAttributedString(attr)
                let posY=y+(j*7%11)-5
                let bounds=CTLineGetImageBounds(line,nil)
                let rect=CGRect(x:Double(x)+bounds.minX,y:Double(posY+52)-bounds.maxY,width:bounds.width,height:bounds.height)
                g.textPosition=CGPoint(x:x,y:h-posY-52);CTLineDraw(line,g)
                let dy=Double(angle)*rect.midX/Double(w)
                boxes.append(CGRect(x:rect.minX/Double(w),y:(rect.minY+dy)/Double(h),width:rect.width/Double(w),height:rect.height/Double(h)))
                x+=Int(CTLineGetTypographicBounds(line,nil,nil,nil).rounded())+(dense ? -1:10+(j*3)%8)
                j+=1
            }
        }
        if connected {
            g.setFillColor(gray:0.10,alpha:1)
            g.fill(CGRect(x:80,y:h-84,width:64,height:3))
        }
        let pixels=g.data!.assumingMemoryBound(to:UInt8.self)
        var raw=[UInt8](repeating:255,count:w*h)
        for y in 0..<h {
            for x in 0..<w {
                let old=y-Int((Double(angle*x)/Double(w)).rounded())
                let gray=old>=0 && old<h ? Int(pixels[old*w+x]):255
                var value=uneven ? (gray*(130+x*123/w))/255:gray
                if noise && ((y*911+x*389)%503==0) {value=0}
                raw[y*w+x]=UInt8(value)
            }
        }
        let data=CGDataProvider(data:Data(raw) as CFData)!
        let output=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.none.rawValue),provider:data,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
        return Fixture(image:output,original:lines.joined(separator:"\n"),boxes:boxes)
    }
    static func run(_ fixture:Fixture,name:String,minimum:Double=0.98)throws->[HandCut] {
        try write(fixture.image,name)
        let start=Date()
        let cuts:[HandCut]
        do {cuts=try HandSample.analyze(fixture.image,text:fixture.original)}
        catch {verify(false,name+" "+error.localizedDescription);return []}
        let letters=Array(fixture.original.filter{!$0.isWhitespace})
        verify(cuts.map(\.char)==letters && cuts.map(\.id)==Array(letters.indices),name+" transcription and IDs")
        var aligned=0,valid=true,binary=true,reviewed=true
        for (cut,expected) in zip(cuts,fixture.boxes) {
            if !CGRect(x:0,y:0,width:1,height:1).contains(cut.box) || !(0.0...1.0).contains(cut.confidence) {valid=false}
            let dx=abs(cut.box.midX-expected.midX)*Double(fixture.image.width)
            let dy=abs(cut.box.midY-expected.midY)*Double(fixture.image.height)
            if dx<=12 && dy<=12 {aligned+=1}
            else {print("  misplaced",cut.id,cut.char,cut.confidence,Int(dx),Int(dy),cut.box,expected)}
            if cut.char.isPunctuation && cut.confidence>=0.65 {reviewed=false}
            let data=cut.bitmap.dataProvider!.data! as Data
            if !data.allSatisfy({$0==0 || $0==255}) || !data.contains(0) || !data.contains(255) {binary=false}
            if name=="mixed" {try write(cut.bitmap,"cut-\(cut.id)")}
        }
        verify(Double(aligned)/Double(letters.count)>=minimum,name+" \(aligned)/\(letters.count) expected glyph locations")
        verify(binary && valid,name+" black and white bitmaps and normalized bounds")
        verify(reviewed,name+" punctuation flagged")
        print("  clear",cuts.filter{$0.confidence>=0.65}.count,"time",Date().timeIntervalSince(start))
        return cuts
    }
    static func bigSheet(_ fixture:Fixture)->Fixture {
        let width=2900,height=Int(Double(width)*Double(fixture.image.height)/Double(fixture.image.width))
        let g=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        g.interpolationQuality = .high
        g.draw(fixture.image,in:CGRect(x:0,y:0,width:width,height:height))
        return Fixture(image:g.makeImage()!,original:fixture.original,boxes:fixture.boxes)
    }
    static func main()throws {
        let lines=["实验报告与数据","温度 23.5 ℃","电流 0.36 A","速度和时间变化"]
        let mixed=sheet(lines,rules:true,angle:24,uneven:true,noise:true)
        let a=try run(mixed,name:"mixed")
        _=try run(sheet(lines),name:"plain")
        _=try run(bigSheet(sheet(lines,rules:true,angle:31,uneven:true)),name:"camera")
        _=try run(sheet(["测得温度上升，","结果为 12.35。"],rules:true,angle:16,uneven:true,font:"STKaiti"),name:"punctuation")
        _=try run(sheet(["十字笔画一二三","上下左右结构字"],rules:true,angle:-15),name:"components")
        _=try run(sheet(["3.14159","0.00100"],rules:true,angle:11),name:"decimals")
        _=try run(sheet(["记录数值与变化","实验条件及结果","图像曲线和温度"],rules:true,angle:-36,uneven:true,font:"STKaiti"),name:"kaiti")
        _=try run(sheet(["实验报告原始数据"],rules:true,dense:true),name:"dense",minimum:0.85)
        let joined=try run(sheet(["实验报告"],connected:true),name:"joined",minimum:0.75)
        verify(joined.prefix(2).contains(where:{$0.confidence<0.65}),"connected seam marked for review")
        if let cut=a.first {
            let manual=try HandSample.crop(mixed.image,box:cut.box)
            try write(manual,"manual")
            verify(abs(cut.bitmap.width-manual.width)<6 && abs(cut.bitmap.height-manual.height)<6,"original top-left box round trip")
        }
        let blank=sheet([""],rules:false)
        let emptyRuled=sheet(["",""],rules:true,angle:18,uneven:true)
        verify((try? HandSample.analyze(emptyRuled.image,text:"实验"))==nil,"rules alone rejected")
        let gap=sheet(["实验报告"])
        if let wrong=try? HandSample.analyze(gap.image,text:"试报告") {
            verify(wrong.contains(where:{$0.confidence<0.65}),"missing character in transcript flagged")
        } else {verify(true,"missing character in transcript rejected")}
        verify((try? HandSample.analyze(blank.image,text:"实验"))==nil,"blank page rejected")
        verify((try? HandSample.analyze(mixed.image,text:" \t \n "))==nil,"missing transcript rejected")
        verify((try? HandSample.analyze(mixed.image,text:"一行"))==nil,"line count mismatch rejected")
        verify((try? HandSample.analyze(mixed.image,text:"测试\n测试\n测试\n测试\n测试\n测试"))==nil,"extra rows rejected")
        verify((try? HandSample.crop(mixed.image,box:.zero))==nil,"zero rectangle rejected")
        verify((try? HandSample.crop(mixed.image,box:CGRect(x:0.85,y:0.2,width:0.08,height:0.03)))==nil,"blank crop rejected")
        verify((try? HandSample.crop(mixed.image,box:CGRect(x:Double.nan,y:0,width:1,height:1)))==nil,"nonfinite rectangle rejected")
        verify((try? HandSample.analyze(mixed.image,text:String(repeating:"字",count:601)))==nil,"transcript limit")
        if failures>0 {exit(1)}
    }
}

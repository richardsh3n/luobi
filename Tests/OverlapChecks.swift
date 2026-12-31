import Foundation
import CoreGraphics

@main struct OverlapChecks {
    static func expect(_ valid:Bool,_ message:String) {
        if !valid {print("FAIL",message);exit(1)}
        print("PASS",message)
    }
    static func page(_ strokes:Glyph)->PagePlan {
        var plan=PagePlan()
        for stroke in strokes {plan.append(stroke)}
        return plan
    }

    // The ramp is darker than many scanned rules. A global cutoff must fail
    // this check. Include both gradual and hard-edged shadows, and one speck.
    static func shaded(_ rules:[Double],width:Int=1680,height:Int=2376)->CGImage {
        var pixels=Array(repeating:UInt8(0),count:width*height)
        for y in 0..<height {
            for x in 0..<width {
                let light=105+Int(80.0*Double(x)/Double(width))+Int(54.0*Double(y)/Double(height))
                pixels[y*width+x]=UInt8(light-(x<width/2 ? 35:0))
            }
        }
        pixels[height/2*width+width/4]=0
        for pos in rules {
            let center=Int(pos/297*Double(height))
            for y in (center-1)...center {
                for x in width/10..<(width-width/10) {pixels[y*width+x]=18}
            }
        }
        let data=CGDataProvider(data:Data(pixels) as CFData)!
        return CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:width,
                       space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:0),provider:data,
                       decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
    }
    static func main()throws {
        let sample=try Templates.engine(sample:true).checked()
        var total=0.0
        for i in sample.pages.indices {
            try autoreleasepool {
                let doc=sample.resolved(i)
                guard let bg=PlotDrawing.background(doc) else{throw LuobiError("No PDF background")}
                let plan=Typesetter.make(doc).pages[0]
                let start=ProcessInfo.processInfo.systemUptime
                let result=PrintedOverlap.check(plan,paper:doc,background:bg)
                let ms=1000*(ProcessInfo.processInfo.systemUptime-start)
                total+=ms
                expect(result.isEmpty,"engine \(i+1), \(plan.strokes.count) strokes, \(decimal(ms)) ms, unexpected hits \(result)")
                if i==1 {
                    let cross=page([[Pt(75,17),Pt(75,23)]])
                    let hits=PrintedOverlap.check(cross,paper:doc,background:bg)
                    expect(hits.contains{$0.dist(Pt(75,19.177))<0.45},"crossing actual header at top-left mm coordinate \(hits)")
                    let overlay=page(Array(repeating:[Pt(28,19.177),Pt(182,19.177)],count:8))
                    let single=PrintedOverlap.check(overlay,paper:doc,background:bg)
                    expect(single.count==1,"one warning for repeatedly tracing a rule \(single)")
                }
                if i==2 || i==5 {
                    let shifted=page(plan.strokes.map{$0.map{Pt($0.x+3.1,$0.y+3.8)}})
                    let hits=PrintedOverlap.check(shifted,paper:doc,background:bg)
                    expect(!hits.isEmpty && hits.count<=40,"deliberately shifted measurements, \(hits.count) hits")
                    var count=0
                    let aborted=PrintedOverlap.check(shifted,paper:doc,background:bg,cancelled:{count+=1;return count>=5})
                    expect(aborted.isEmpty && count==5,"cooperative cancellation before publishing results")
                }
            }
        }
        print("Total clean-sheet overlap time",decimal(total),"ms")
        var paper=Manuscript();paper.style.choose(.a4)
        let shadow=shaded([])
        let along=page([[Pt(15,148.5),Pt(190,148.5)],[Pt(105,12),Pt(105,249)]])
        expect(PrintedOverlap.check(along,paper:paper,background:shadow).isEmpty,"gradients, shadows and isolated specks are ignored")
        let line=shaded([80])
        let crossing=page([[Pt(64,74),Pt(64,84)]])
        let results=PrintedOverlap.check(crossing,paper:paper,background:line)
        expect(results.count==1 && results[0].dist(Pt(64,80))<0.35,"dark printed line on shaded stock \(results)")
        let compressed=PaperScan.from(PaperScan.jpeg(line))!
        let photo=PrintedOverlap.check(crossing,paper:paper,background:compressed)
        expect(photo.count==1 && photo[0].dist(Pt(64,80))<0.35,"JPEG scan survives compression")
        let close=page([[Pt(40,80.43),Pt(160,80.43)]])
        paper.style.nib=0.18
        expect(PrintedOverlap.check(close,paper:paper,background:line).isEmpty,"fine nib misses nearby rule")
        paper.style.nib=1.1
        expect(PrintedOverlap.check(close,paper:paper,background:line).count==1,"wide nib touches nearby rule")
        paper.style.nib=0.38
        let many=shaded((0..<10).map{Double($0*20+30)})
        let grid=page((0..<8).map{i -> Stroke in
            let x=Double(i*20+35)
            return [Pt(x,20),Pt(x,224)]
        })
        let capped=PrintedOverlap.check(grid,paper:paper,background:many)
        expect(capped.count==40,"80 distinct crossings capped at 40")
        expect(capped.indices.allSatisfy {i in capped.prefix(i).allSatisfy{$0.dist(capped[i])>=3.5}},"representative locations are separated")
        expect(PrintedOverlap.check(grid,paper:paper,background:many,cancelled:{true}).isEmpty,"cancelled work returns no partial warning")
        print("Overlap checks complete.")
    }
}

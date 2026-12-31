import Foundation
import CoreGraphics

// A compact on-device fit. Real scanned forms remain in the editable
// dictionary. Unseen ideographs are based on a reference face plus measured
// geometry. Neither the source photo nor Vision's transcript is stored.
enum Study {
    private struct Feature {
        var w:Double,h:Double
        var slope:Double?,lean:Double?
        var cells:[Double]
    }
    private static func median(_ list:[Double],_ fallback:Double=0)->Double {
        guard !list.isEmpty else{return fallback}
        let s=list.sorted()
        return (s[(s.count-1)/2]+s[s.count/2])/2
    }
    private static func direction(_ list:[(Double,Double)])->Double? {
        let sorted=list.sorted{$0.0<$1.0}
        var to=sorted.reduce(0.0){$0+$1.1}/2
        for (angle,weight) in sorted {to-=weight;if to<=0{return angle}}
        return nil
    }
    private static func describe(_ glyph:Glyph)->Feature? {
        let pts=glyph.flatMap{$0}
        guard let left=pts.map(\.x).min(),let right=pts.map(\.x).max(),let top=pts.map(\.y).min(),let bottom=pts.map(\.y).max() else{return nil}
        let w=right-left,h=bottom-top
        guard w>0.14,h>0.14 else{return nil}
        let n=22
        var cells=[Double](repeating:0,count:n*n)
        let ratio=18.0/max(w,h),x0=Double(n-1)*0.5-(left+right)*ratio/2,y0=Double(n-1)*0.5-(top+bottom)*ratio/2
        var slopes=[(Double,Double)](),leans=[(Double,Double)]()
        for line in glyph where line.count>1 {
            for (a,b) in zip(line,line.dropFirst()) {
                let dx=b.x-a.x,dy=b.y-a.y,d=a.dist(b)
                if abs(dx)>0.04 && abs(dy)<abs(dx)*0.40 {slopes.append((dy/dx,d))}
                if abs(dy)>0.04 && abs(dx)<abs(dy)*0.42 {leans.append((-dx/dy,d))}
                let count=max(1,Int((d*ratio*1.5).rounded(.up)))
                for i in 0...count {
                    let t=Double(i)/Double(count),x=(a.x+dx*t)*ratio+x0,y=(a.y+dy*t)*ratio+y0
                    let u=Int(x.rounded()),v=Int(y.rounded())
                    for yy in max(0,v-1)...min(n-1,v+1) {
                        for xx in max(0,u-1)...min(n-1,u+1) {
                            let px=x-Double(xx),py=y-Double(yy)
                            cells[yy*n+xx]=max(cells[yy*n+xx],1-0.39*(px*px+py*py))
                        }
                    }
                }
            }
        }
        let norm=sqrt(cells.reduce(0){$0+$1*$1})
        guard norm>0.001 else{return nil}
        return Feature(w:w,h:h,slope:direction(slopes),lean:direction(leans),cells:cells.map{$0/norm})
    }
    static func fit(_ source:Personal)->HandTraits? {
        let keys=source.keys.sorted().filter{ ($0.unicodeScalars.first?.value).map{(0x3400...0x9fff).contains($0)}==true }
        guard keys.count>=6 else{return nil}
        var handwriting=[(Character,Feature)]()
        for key in keys.prefix(72) {
            guard let char=key.first,let glyph=source[key]?.last,let feature=describe(glyph) else{continue}
            handwriting.append((char,feature))
        }
        guard handwriting.count>=6 else{return nil}
        var best=Double.leastNonzeroMagnitude,match=PenFace.kai
        var aligned=[(Feature,Feature)]()
        for f in PenFace.allCases {
            var scores=[Double](),values=[(Feature,Feature)]()
            for (char,sample) in handwriting {
                guard let base=PenLibrary.face(f).glyph(char),let test=describe(base) else{continue}
                var dot=0.0
                for i in sample.cells.indices {dot += sample.cells[i]*test.cells[i]}
                scores.append(dot);values.append((sample,test))
            }
            guard scores.count>=4 else{continue}
            let score=median(scores)-0.19*(1-Double(scores.count)/Double(handwriting.count))
            if score>best {best=score;match=f;aligned=values}
        }
        guard !aligned.isEmpty else{return nil}
        var leans=[Double](),slopes=[Double](),widths=[Double](),heights=[Double]()
        for (s,t) in aligned {
            if let a=s.slope,let b=t.slope{slopes.append(a-b)}
            if let a=s.lean,let b=t.lean{leans.append(a-b)}
            widths.append(s.w/t.w);heights.append(s.h/t.h)
        }
        let w=median(widths,1),h=median(heights,1)
        let spread=median(widths.map{abs($0-w)})+median(heights.map{abs($0-h)})
        var model=HandTraits(count:keys.count,width:1+(w-1)*0.84,height:1+(h-1)*0.84,
                              lean:median(leans),slope:median(slopes),variation:0.14+2.05*spread,base:match)
        model.normalize()
        return model
    }
    static func apply(to s:Studio,cuts:[HandCut],strokes:[Int:Glyph])throws->String {
        guard s.canEdit else{throw LuobiError("请等待当前操作完成。")}
        var document=s.book,added=0,kept=0
        var taken=[String:Int]()
        for c in cuts {
            guard !c.char.isWhitespace,let input=strokes[c.id] else{continue}
            var shape=input.filter{line in line.count>=2 && line.contains(where:{$0.dist(line[0])>0.0001})}
            guard !shape.isEmpty,shape.count<=100,shape.reduce(0,{$0+$1.count})<=4000 else{continue}
            let key=String(c.char)
            // Keep punctuation in its natural part of the cell. A cropped
            // decimal point should not expand into an ideograph-sized blob.
            if !c.char.isLetter && !c.char.isNumber,let builtin=PenLibrary.shared.glyph(c.char) {
                let reference=builtin.flatMap{$0},xx=reference.map(\.x),yy=reference.map(\.y)
                if let l=xx.min(),let r=xx.max(),let t=yy.min(),let b=yy.max() {
                    let scale=max(0.055,max(r-l,b-t))
                    shape=shape.map{line in line.map{p in
                        Pt(((l+r)/2+(p.x-0.5)*scale).clamped(0,1),((t+b)/2+(p.y-0.5)*scale).clamped(0,1))
                    }}
                }
            }
            var versions=document.custom[key] ?? []
            guard !versions.contains(shape),versions.count<20,taken[key,default:0]<5 else{kept+=1;continue}
            versions.append(shape);document.custom[key]=versions;added+=1;taken[key,default:0]+=1
        }
        guard added>0 else {throw LuobiError(kept>0 ? "所选笔迹已收录或达到变体上限。":"请至少保留一个有效字形，可重新框选。")}
        _=try document.checked()
        // Collecting a single extra glyph must not discard a separately
        // trained warp. Refit is explicitly previewed in the writing panel.
        let prior=s.doc.style.hand
        let learned=prior?.adjustment == nil ? fit(document.custom):prior
        // Estimate horizontal spacing as a fraction of the writing size.
        // Distances are taken within rows only. Use a conservative range so
        // that a gap between words cannot change the page into a sparse grid.
        let cjk=cuts.filter{$0.char.unicodeScalars.first.map{(0x3400...0x9fff).contains($0.value)}==true}.sorted{$0.id<$1.id}
        var spacings=[Double]()
        for (a,b) in zip(cjk,cjk.dropFirst()) {
            let x=b.box.midX-a.box.midX,mean=(a.box.width+b.box.width)/2
            if b.id==a.id+1,x>0,mean>0,abs(b.box.midY-a.box.midY)<max(a.box.height,b.box.height)*0.5 {
                spacings.append(Double(x/mean)*0.84-1)
            }
        }
        let fittedGap=median(spacings,0.05).clamped(0.015,0.16)
        for i in document.pages.indices {
            document.pages[i].style.usePersonal=true
            if let learned {
                if document.pages[i].style.hand?.adjustment != nil {continue}
                if spacings.count>=5 {let size=document.pages[i].style.size;document.pages[i].style.gap=(size*fittedGap*100).rounded()/100}
                document.pages[i].style.variation=learned.variation
                document.pages[i].style.hand=learned;document.pages[i].style.useTraits=true
                document.pages[i].style.face=learned.base
            }
        }
        s.thumbnails.removeAll()
        s.mutate(refreshNow:true){$0=document}
        let suffix=learned.map{"未收录汉字按\($0.base.title)和你的字形特征匹配。"} ?? "收录六个不同的常用汉字后可匹配其他字。"
        return "本册新增 \(taken.count) 字、\(added) 种写法。"+suffix
    }
}

import Foundation
import CoreGraphics
struct HandCut:Identifiable {
    var id:Int
    var char:Character
    /// Normalized coordinates in the original photo, with a top-left origin.
    var box:CGRect
    var bitmap:CGImage
    /// Geometric quality for review, not a recognition probability.
    var confidence:Double
}
enum HandSample {
    static func analyze(_ image:CGImage,text:String)throws->[HandCut] {
        guard text.utf8.count<32768 else {throw LuobiError("原文太长，请每次选一小段手写样本。")}
        let rows=text.split(whereSeparator:{$0.isNewline}).map{Array($0.filter{!$0.isWhitespace && $0 != "\u{feff}" && $0 != "\u{200b}"})}.filter{!$0.isEmpty}
        guard !rows.isEmpty else {throw LuobiError("请按照片中的换行输入手写原文，包括标点。")}
        guard rows.count<=40,rows.allSatisfy({$0.count<=100}),rows.reduce(0,{$0+$1.count})<=600 else {
            throw LuobiError("每次可分析 40 行以内的样本，每行最多 100 字，共不超过 600 字。")
        }
        let page=try Raster(image),bands=try page.bands(rows)
        var result=[HandCut]()
        for (r,letters) in rows.enumerated() {
            let cuts=try page.cut(letters,in:bands[r],number:r+1,offset:result.count)
            result.append(contentsOf:cuts)
        }
        return result
    }
    static func crop(_ image:CGImage,box:CGRect)throws->CGImage {
        guard [box.origin.x,box.origin.y,box.width,box.height].allSatisfy(\.isFinite),box.width>0,box.height>0 else {throw LuobiError("请框出完整的单个字。")}
        let b=box.intersection(CGRect(x:0,y:0,width:1,height:1))
        guard !b.isNull,!b.isEmpty,b.width*Double(image.width)>=3,b.height*Double(image.height)>=3 else {throw LuobiError("选框过小或在照片之外，请重新框选。")}
        let page=try Raster(image)
        let x0=max(0,Int(floor(b.minX*Double(page.w)))),x1=min(page.w,Int(ceil(b.maxX*Double(page.w))))
        let y0=max(0,Int(floor(b.minY*Double(page.originalHeight)))),y1=min(page.originalHeight,Int(ceil(b.maxY*Double(page.originalHeight))))
        let piece=try page.piece(x0..<x1,y0..<y1,original:true)
        guard piece.mass>=3 else {throw LuobiError("框内没有清晰笔迹，请扩大选框或换清晰的照片。")}
        return piece.bitmap
    }
    private static func weight(_ c:Character)->Double {
        if ".,·:;!、。，；：'’‘".contains(c) {return 0.4}
        if "ijlItf1[]()".contains(c) {return 0.52}
        return c.isASCII || c.isNumber || c.isPunctuation ? 0.68:1
    }

    private struct Raster {
        let w:Int,h:Int,originalHeight:Int
        let shifts:[Int] // y on working sheet = y in source + shifts[x]
        let ink:[UInt8]
        init(_ image:CGImage)throws {
            let k=min(1,2600.0/Double(max(1,image.width,image.height)))
            let a=Int((Double(image.width)*k).rounded()),b=Int((Double(image.height)*k).rounded())
            guard a>=12,b>=12 else {throw LuobiError("照片尺寸太小或过窄，请选择清晰的原图。")}
            var gray=[UInt8](repeating:255,count:a*b)
            let ok=gray.withUnsafeMutableBytes {data -> Bool in
                guard let g=CGContext(data:data.baseAddress,width:a,height:b,bitsPerComponent:8,bytesPerRow:a,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else{return false}
                g.setFillColor(gray:1,alpha:1);g.fill(CGRect(x:0,y:0,width:a,height:b))
                g.interpolationQuality = .high;g.draw(image,in:CGRect(x:0,y:0,width:a,height:b))
                return true
            }
            guard ok else {throw LuobiError("无法读取样本图片。")}
            let raw=Self.threshold(gray,a,b),shift=Self.deskew(raw,a,b)
            let hh=b+(shift.max() ?? 0)
            var mask=[UInt8](repeating:0,count:a*hh)
            for i in raw.indices where raw[i] != 0 {mask[i+shift[i%a]*a]=1}
            Self.clearRules(&mask,a,hh)
            Self.clearDust(&mask,a,hh)
            w=a;h=hh;originalHeight=b;shifts=shift;ink=mask
        }

        // Integral image of paper luminance to accommodate gradual shadows.
        private static func threshold(_ gray:[UInt8],_ w:Int,_ h:Int)->[UInt8] {
            let s=w+1,r=max(7,min(56,max(w,h)/46))
            var sum=[UInt32](repeating:0,count:s*(h+1))
            for y in 0..<h {
                var row:UInt32=0
                for x in 0..<w {row+=UInt32(gray[y*w+x]);sum[(y+1)*s+x+1]=sum[y*s+x+1]+row}
            }
            var mask=[UInt8](repeating:0,count:w*h)
            for y in 0..<h {
                let a=max(0,y-r),b=min(h,y+r+1)
                for x in 0..<w {
                    let i=y*w+x,v=Int(gray[i])
                    if v>239 {continue}
                    let l=max(0,x-r),q=min(w,x+r+1)
                    let total=(sum[b*s+q]-sum[b*s+l])-(sum[a*s+q]-sum[a*s+l])
                    let paper=Int(total)/((b-a)*(q-l))
                    if paper-v>=max(13,paper/11) {mask[i]=1}
                }
            }
            return mask
        }
        // Maximize horizontal projection concentration on a bounded sample.
        // Integer per-column offsets preserve exact inverse pixel mapping.
        private static func deskew(_ mask:[UInt8],_ w:Int,_ h:Int)->[Int] {
            let flat=[Int](repeating:0,count:w),limit=min(w/13,h/4,165)
            guard limit>=3,w>120 else{return flat}
            var points=[(Int,Int)]()
            for x in stride(from:0,to:w,by:max(1,w/470)) {
                for y in 0..<h where mask[y*w+x] != 0 {points.append((x,y))}
                if points.count>100000 {return flat}
            }
            guard points.count>=max(60,w/6) else{return flat}
            func shift(_ d:Int)->[Int] {(0..<w).map{Int((Double(d)*Double($0)/Double(w-1)).rounded())+max(0,-d)}}
            func score(_ d:Int)->Int {
                let delta=shift(d)
                var rows=[Int](repeating:0,count:h+abs(d)+1),cost=0
                for (x,y) in points {let k=y+delta[x];cost+=2*rows[k]+1;rows[k]+=1}
                return cost
            }
            let initial=score(0),step=max(1,limit/16)
            var best=0,quality=initial
            for d in stride(from:-limit,through:limit,by:step) {
                let v=score(d)
                if v>quality {best=d;quality=v}
            }
            let left=max(-limit,best-step),right=min(limit,best+step)
            for d in left...right {
                let v=score(d)
                if v>quality {best=d;quality=v}
            }
            return quality*100>initial*107 ? shift(best):flat
        }

        // Remove long continuous rules, retaining crossing pen strokes.
        private static func clearRules(_ mask:inout [UInt8],_ w:Int,_ h:Int) {
            guard w>=70 else{return}
            var runs=[(Int,Int)](repeating:(0,0),count:h)
            var count=0,active=0
            for y in 0..<h {
                var begin=0,last = -10,best=0
                for x in 0..<w where mask[y*w+x] != 0 {
                    count+=1
                    if x-last>max(3,w/300) {begin=x}
                    last=x
                    if x-begin+1>best {best=x-begin+1;runs[y]=(begin,x+1)}
                }
                if best<w*48/100 {runs[y]=(0,0)} else {active+=1}
            }
            if active==0 {return}
            var y=0
            while y<h {
                if runs[y].1==0 {y+=1;continue}
                let top=y
                var l=w,r=0
                while y<h && runs[y].1>0 {l=min(l,runs[y].0);r=max(r,runs[y].1);y+=1}
                guard y-top<=max(3,min(16,w/60,h/17)) else{continue}
                if count<=(r-l)*(y-top)*2 && r-l<w*9/10 {continue}
                // Scaled or slightly tilted rules have a fragmented fringe.
                // Check continuity beyond it, and erase only ink connected
                // to the core so nearby dots and punctuation survive.
                let halo=max(2,w/380),a=max(0,top-halo),b=min(h,y+halo)
                for x in max(0,l-2)..<min(w,r+2) {
                    var above=false,below=false
                    if a>0 && b<h {
                        for j in max(0,x-1)...min(w-1,x+1) {
                            if mask[(a-1)*w+j] != 0 {above=true}
                            if mask[b*w+j] != 0 {below=true}
                        }
                    }
                    if above && below {continue}
                    var t=top,u=y
                    while t>a && mask[(t-1)*w+x] != 0 {t-=1}
                    while u<b && mask[u*w+x] != 0 {u+=1}
                    for row in t..<u {mask[row*w+x]=0}
                }
            }
        }
        // Remove only tiny isolated components. Preserve disconnected strokes.
        private static func clearDust(_ mask:inout [UInt8],_ w:Int,_ h:Int) {
            let minimum=max(2,min(8,w*h/550000))
            var queue=[Int]()
            for p in mask.indices where mask[p]==1 {
                queue.removeAll(keepingCapacity:true);queue.append(p);mask[p]=2
                var index=0
                while index<queue.count {
                    let cur=queue[index],x=cur%w,y=cur/w
                    index+=1
                    for yy in max(0,y-1)...min(h-1,y+1) {
                        for xx in max(0,x-1)...min(w-1,x+1) {
                            let k=yy*w+xx
                            if mask[k]==1 {mask[k]=2;queue.append(k)}
                        }
                    }
                }
                if queue.count<minimum {for q in queue {mask[q]=0}}
            }
            for i in mask.indices where mask[i] != 0 {mask[i]=1}
        }

        func bands(_ rows:[[Character]])throws->[Range<Int>] {
            var profile=[Int](repeating:0,count:h),l=w,r=0
            for i in ink.indices where ink[i] != 0 {profile[i/w]+=1;l=min(l,i%w);r=max(r,i%w)}
            let total=profile.reduce(0,+)
            guard total>=max(6,rows.count*4),r>=l else {throw LuobiError("未找到清晰笔迹。请拍清手写内容，避免纸面过亮或反光。")}
            guard total<w*h*55/100 else {throw LuobiError("暗色区域过多，请裁到白纸上的深色笔迹。")}
            let units=rows.map{$0.reduce(0.0){$0+HandSample.weight($1)}}.max() ?? 1
            let em=max(8,min(h/rows.count,Int(Double(r-l+1)/max(1,units))))
            let gap=max(2,min(em/6,h/28)),gate=max(1,min(w/130,(profile.max() ?? 0)/28))
            var runs=[Range<Int>]()
            for i in 0..<h where profile[i]>=gate {
                if let last=runs.last,i-last.upperBound<=gap {runs[runs.count-1]=last.lowerBound..<(i+1)}
                else {runs.append(i..<(i+1))}
            }
            let minMass=max(3,total/max(100,rows.reduce(0){$0+$1.count}*28))
            runs=runs.filter{profile[$0].reduce(0,+)>=minMass}
            while runs.count>rows.count {
                var best=0,value=Int.max
                for i in 1..<runs.count {
                    let a=runs[i-1],b=runs[i],cost=b.lowerBound-a.upperBound+min(a.count,b.count)/2
                    if cost<value {value=cost;best=i}
                }
                let a=runs[best-1],b=runs[best]
                let smaller=min(a.count,b.count),larger=max(a.count,b.count)
                let distinct=smaller>max(8,min(em*2/5,h/16)) && larger<3*smaller
                if distinct && b.lowerBound-a.upperBound>max(2,min(em/5,smaller/3)) {break}
                runs[best-1]=a.lowerBound..<b.upperBound;runs.remove(at:best)
            }
            guard runs.count==rows.count else {
                throw LuobiError("照片中检测到约 \(runs.count) 行笔迹，原文有 \(rows.count) 行。请核对换行，或只截取一行重试。")
            }
            return runs.enumerated().map {i,run in
                let margin=max(2,em/8)
                let top=i==0 ? 0:(runs[i-1].upperBound+run.lowerBound)/2
                let bottom=i==runs.count-1 ? h:(run.upperBound+runs[i+1].lowerBound)/2
                return max(top,run.lowerBound-margin)..<min(bottom,run.upperBound+margin)
            }
        }
        struct Piece {
            let bitmap:CGImage
            let box:CGRect
            let mass:Int
            let width:Int,height:Int
        }
        func piece(_ xs:Range<Int>,_ ys:Range<Int>,original:Bool=false)throws->Piece {
            var left=w,right=0,top=h,bottom=0,mass=0
            var originalTop=originalHeight,originalBottom=0
            for x in xs {
                let d=original ? shifts[x]:0
                for y in (ys.lowerBound+d)..<(ys.upperBound+d) where ink[y*w+x] != 0 {
                    left=min(left,x);right=max(right,x+1)
                    top=min(top,y);bottom=max(bottom,y+1)
                    let old=y-shifts[x]
                    originalTop=min(originalTop,old);originalBottom=max(originalBottom,old+1)
                    mass+=1
                }
            }
            if mass==0 {
                left=xs.lowerBound;right=xs.upperBound;top=ys.lowerBound;bottom=ys.upperBound
                let d=original ? 0:shifts[min(w-1,(left+right)/2)]
                originalTop=max(0,min(originalHeight-1,top-d));originalBottom=min(originalHeight,max(originalTop+1,bottom-d))
            }
            let width=right-left,height=bottom-top,pad=max(2,min(12,max(width,height)/22))
            let a=width+2*pad,b=height+2*pad
            var data=[UInt8](repeating:255,count:a*b)
            if mass>0 {
                for x in left..<right {
                    for y in top..<bottom where ink[y*w+x] != 0 {
                        if original && !ys.contains(y-shifts[x]) {continue}
                        data[(y-top+pad)*a+x-left+pad]=0
                    }
                }
            }
            guard let source=CGDataProvider(data:Data(data) as CFData),
                  let bitmap=CGImage(width:a,height:b,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:a,space:CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.none.rawValue),provider:source,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else {
                throw LuobiError("无法生成单字图像。")
            }
            let l=max(xs.lowerBound,left-pad),r=min(xs.upperBound,right+pad)
            let t=max(0,originalTop-pad),u=min(originalHeight,originalBottom+pad)
            let box=CGRect(x:Double(l)/Double(w),y:Double(t)/Double(originalHeight),
                           width:Double(r-l)/Double(w),height:Double(u-t)/Double(originalHeight))
            return Piece(bitmap:bitmap,box:box,mass:mass,width:width,height:height)
        }

        func cut(_ letters:[Character],in band:Range<Int>,number:Int,offset:Int)throws->[HandCut] {
            var counts=[Int](repeating:0,count:w),top=h,bottom=0
            for y in band {
                for x in 0..<w where ink[y*w+x] != 0 {
                    counts[x]+=1;top=min(top,y);bottom=max(bottom,y+1)
                }
            }
            let n=letters.count
            guard let first=counts.firstIndex(where:{$0>0}),let last=counts.lastIndex(where:{$0>0}),last-first+1>=n*2 else {
                throw LuobiError("第 \(number) 行笔迹过少，无法与 \(n) 个字对齐，请检查原文或放大拍摄。")
            }
            let tall=max(2,bottom-top),padding=max(1,min(tall/10,(last-first)/n/10))
            let left=max(0,first-padding),right=min(w,last+1+padding)
            let boundaries=Self.partition(Array(counts[left..<right]),letters,tall).map{$0+left}
            guard boundaries.count==n+1 else {throw LuobiError("第 \(number) 行的字距不清楚，请单独截取这一行。")}
            let ratio=Double(right-left)/(Double(tall)*letters.reduce(0.0){$0+HandSample.weight($1)})
            var result=[HandCut]()
            for j in letters.indices {
                let a=boundaries[j],b=boundaries[j+1],ch=letters[j]
                let p=try piece(a..<b,band)
                let fraction=Double(p.mass)/Double(max(1,p.width*p.height))
                var quality=0.96
                if j>0 && counts[a-1]>0 && counts[a]>0 {quality=min(quality,0.48)}
                if j<n-1 && counts[b-1]>0 && counts[b]>0 {quality=min(quality,0.48)}
                if ch.isPunctuation || "·。．±+−-=/：".contains(ch) {quality=min(quality,0.50)}
                if p.width<4 || p.height<7 || p.mass<12 || fraction>0.68 || fraction<0.025 {quality=min(quality,0.45)}
                if p.height<tall/3 || (HandSample.weight(ch)>0.9 && p.width<tall/4) {quality=min(quality,0.52)}
                if ratio<0.6 || (ratio>1.97 && n>1) || p.width>tall*3/2 {quality=min(quality,0.56)}
                if min(p.width,p.height)<12 {quality=min(quality,0.58)}
                if p.mass==0 {quality=0}
                result.append(HandCut(id:offset+j,char:ch,box:p.box,bitmap:p.bitmap,confidence:quality))
            }
            return result
        }

        // Globally assign column valleys to the known transcript. A wide gap
        // is preferable to a stroke, but tiny internal gaps in a Chinese
        // radical need not become cuts. Include low-ink seams for joined ink.
        static func partition(_ counts:[Int],_ letters:[Character],_ tall:Int)->[Int] {
            let w=counts.count,n=letters.count
            guard n>1 else{return [0,w]}
            var gaps=[(x:Int,width:Int)](),i=0
            while i<w {
                if counts[i]>0 {i+=1;continue}
                let start=i
                while i<w && counts[i]==0 {i+=1}
                if start>0 && i<w {gaps.append(((i+start)/2,i-start))}
            }
            let strong=gaps.filter{$0.width>=max(2,tall/13)}
            if strong.count==n-1 {
                let cuts=[0]+strong.map(\.x)+[w]
                if (0..<n).allSatisfy({cuts[$0+1]-cuts[$0]>=max(2,tall/7)}) {return cuts}
            }
            var prefix=[Int](repeating:0,count:w+1),atGap=[Int](repeating:0,count:w+1)
            for k in counts.indices {prefix[k+1]=prefix[k]+counts[k]}
            for g in gaps {atGap[g.x]=g.width}
            let weights=letters.map{HandSample.weight($0)}
            let em=Double(w)/weights.reduce(0,+)
            let step=max(1,Int(em/16)),window=max(5,Int(em*1.18))
            var candidates=[[0]],target=[0.0]
            for j in 1..<n {
                let pos=target[j-1]+weights[j-1]*em
                target.append(pos)
                let lo=max(j,Int(pos)-window),hi=min(w-(n-j),Int(pos)+window)
                guard hi>=lo else{return []}
                var choices=Set<Int>()
                for g in gaps where g.x>=lo && g.x<=hi {choices.insert(g.x)}
                for x in stride(from:lo,through:hi,by:step) {
                    var best=x
                    for k in x...min(hi,x+step-1) where counts[k]<counts[best] {best=k}
                    choices.insert(best)
                }
                choices.insert(min(hi,max(lo,Int(pos.rounded()))))
                candidates.append(choices.sorted())
            }
            candidates.append([w]);target.append(Double(w))
            var prior=[0.0],back=[[Int]]()
            for j in 1...n {
                let prev=candidates[j-1],now=candidates[j]
                let expect=weights[j-1]*em
                var costs=[Double](repeating:.infinity,count:now.count),trace=[Int](repeating:-1,count:now.count)
                for (q,x) in now.enumerated() {
                    var seam=0.0
                    if x<w {
                        let crossing=min(counts[x-1],counts[x])
                        if crossing>0 {seam=1.4+min(4,Double(crossing)*9/Double(tall))}
                        else {seam = -min(1.6,Double(atGap[x])*8/Double(tall))}
                        let shift=(Double(x)-target[j])/em
                        seam+=0.36*shift*shift
                    }
                    for (idx,y) in prev.enumerated() where y<x && prior[idx].isFinite {
                        let width=Double(x-y)
                        let error=(width-expect)/max(0.6*em,expect)
                        let mass=prefix[x]-prefix[y]
                        var cost=prior[idx]+3.7*error*error+seam
                        if mass==0 {cost+=4.5}
                        if weights[j-1]<=0.41 && mass>tall*tall/10 {cost+=2.8}
                        if weights[j-1]>0.89 && mass<tall*tall/65 {cost+=2}
                        if cost<costs[q] {costs[q]=cost;trace[q]=idx}
                    }
                }
                prior=costs;back.append(trace)
            }
            var index=0,answer=[w]
            for j in stride(from:n-1,through:0,by:-1) {
                index=back[j][index]
                guard index>=0 else{return []}
                answer.append(candidates[j][index])
            }
            return answer.reversed()
        }
    }
}

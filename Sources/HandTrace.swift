import CoreGraphics
import Foundation

// Centre lines for both a high contrast sample and the bundled type specimens.
// Preserve loops and crossing strokes. Do not run the pen around the contour.
enum HandTrace {
    private static let n=196
    private static let moves=[-n,-n+1,1,n+1,n,n-1,-1,-n-1]
    private static let masks:[[Bool]]=(0..<2).map { pass in
        (0..<256).map { code in
            let t=(0..<8).map{(code>>$0)&1==1}
            var changes=0,s1=0,s2=0
            for i in stride(from:0,to:8,by:2) {
                if !t[i] && (t[(i+1)%8] || t[(i+2)%8]) {changes+=1}
                if t[(i+7)%8] || t[i] {s1+=1}
                if t[i] || t[i+1] {s2+=1}
            }
            let protect=pass==0 ? (t[4] || t[5] || !t[7]) && t[6] : (t[0] || t[1] || !t[3]) && t[2]
            return changes==1 && (2...3).contains(min(s1,s2)) && !protect
        }
    }
    static func glyph(_ image:CGImage)->Glyph? {
        guard image.width>1,image.height>1 else{return nil}
        let a=Double(n),w=Double(image.width),h=Double(image.height)
        let k=(a-12)/max(w,h), box=CGRect(x:(a-w*k)/2,y:(a-h*k)/2,width:w*k,height:h*k)
        guard let context=makeCanvas() else{return nil}
        context.interpolationQuality = .high;context.draw(image,in:box)
        return trace(context,em:Double(n),recenter:true)
    }
    static func makeCanvas()->CGContext? {
        guard let g=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else{return nil}
        g.setFillColor(gray:1,alpha:1);g.fill(CGRect(x:0,y:0,width:n,height:n));g.setFillColor(gray:0,alpha:1)
        return g
    }
    static func glyph(path:CGPath,em:Double,centerY:Double)->Glyph? {
        let box=path.boundingBoxOfPath
        guard box.width>0,box.height>0,let g=makeCanvas() else{return nil}
        let k=min(1,Double(n-8)/max(box.width,box.height))
        let mid=Double(n)/2
        g.translateBy(x:mid-k*box.midX,y:mid-k*box.midY)
        g.scaleBy(x:k,y:k)
        g.addPath(path);g.fillPath()
        let offset=((box.midY-centerY)/em).clamped(-0.07,0.07)
        return trace(g,em:em*k,recenter:false,yOffset:-offset*0.42)
    }
    private static func trace(_ ctx:CGContext,em:Double,recenter:Bool,yOffset:Double=0)->Glyph? {
        guard let storage=ctx.data else{return nil}
        let bytes=storage.assumingMemoryBound(to:UInt8.self)
        var mask=[UInt8](repeating:0,count:n*n)
        var ink=[Int]()
        var minX=n,maxX=0,minY=n,maxY=0
        for i in n..<(n*(n-1)) where bytes[i]<148 && i%n>0 && i%n<n-1 {
            ink.append(i);mask[i]=1
            minX=min(minX,i%n);maxX=max(maxX,i%n);minY=min(minY,i/n);maxY=max(maxY,i/n)
        }
        guard ink.count>=5,ink.count<n*n/2 else{return nil}
        let centerX=Double(minX+maxX)/2,centerY=Double(minY+maxY)/2
        // Two alternating, topology-preserving thinning passes.
        var removed=[Int]()
        var live=ink
        for cycle in 0..<64 {
            var change=false
            for pass in 0..<2 {
                let decisions=masks[pass]
                removed.removeAll(keepingCapacity:true)
                for p in live where mask[p]==1 {
                    let a=mask[p-n] | (mask[p-n+1]<<1) | (mask[p+1]<<2) | (mask[p+n+1]<<3)
                    let b=(mask[p+n]<<4) | (mask[p+n-1]<<5) | (mask[p-1]<<6) | (mask[p-n-1]<<7)
                    if decisions[Int(a | b)] {removed.append(p)}
                }
                if !removed.isEmpty {
                    change=true
                    for p in removed {mask[p]=0}
                }
            }
            if !change {break}
            if cycle%3==1 {live.removeAll{mask[$0]==0}}
        }
        live.removeAll{mask[$0]==0}
        guard live.count>0,live.count<8500 else{return nil}
        var edges=[UInt8](repeating:0,count:n*n)
        var degree=[UInt8](repeating:0,count:n*n)
        func pt(_ i:Int)->Pt {Pt(Double(i%n),Double(i/n))}
        for p in live {
            var b:UInt8=0
            for d in 0..<8 where mask[p+moves[d]] != 0 {
                if d&1==1 && (mask[p+moves[d-1]] != 0 || mask[p+moves[(d+1)%8]] != 0){continue}
                b |= 1<<d
            }
            edges[p]=b;degree[p]=UInt8(b.nonzeroBitCount)
        }
        // Trace each undirected edge once, starting with chain endpoints.
        var parts=[Stroke](),heads=[Int](),tails=[Int](),dots=[Pt]()
        let radius=min(9.0,max(1.75,Double(ink.count)/Double(max(1,live.count))*0.5))
        for p in live where degree[p]==0 {
            let hits=(-2...2).reduce(0){sum,d in sum+((-2...2).filter{let q=p+d*n+$0;return q>=0 && q<n*n && bytes[q]<140}.count)}
            if hits>=9{dots.append(pt(p))}
        }
        for pass in 0..<2 {
            for p in live where edges[p] != 0 && (pass==1 || degree[p] != 2) {
                while edges[p] != 0 {
                    var a=p,path=[pt(p)],length=0.0
                    repeat {
                        let step=edges[a].trailingZeroBitCount
                        let b=a+moves[step]
                        edges[a] &= ~(1<<step);edges[b] &= ~(1<<((step+4)%8))
                        length += (step&1==1 ? 1.414:1)
                        a=b;path.append(pt(a))
                    } while degree[a]==2 && edges[a] != 0 && a != p
                    if degree[p]==1 && degree[a]>=3 || degree[a]==1 && degree[p]>=3 {
                        if length<max(3.9,radius*1.65){continue}
                    }
                    if length<1.1 && degree[p]<=1 && degree[a]<=1 && radius<2.2 {continue}
                    parts.append(path);heads.append(p);tails.append(a)
                }
            }
        }
        guard parts.count<=960,dots.count<60 else{return nil}
        // Tiny junctions become a single vertex. Continued strokes traverse
        // the most collinear pair of arms instead of accumulating ink here.
        var parent=[Int:Int](),drop=Set<Int>()
        func root(_ id:Int)->Int {var cur=id;while let other=parent[cur],cur != other{cur=other};return cur}
        for i in parts.indices where degree[heads[i]]>=3 && degree[tails[i]]>=3 && parts[i].count<=5 && heads[i] != tails[i] {
            let a=root(heads[i]),b=root(tails[i])
            if a != b {parent[b]=a}
            drop.insert(i)
        }
        var ends=[Int:[Int]](),center=[Int:Pt]()
        for i in parts.indices where !drop.contains(i) {
            ends[root(heads[i]),default:[]].append(2*i)
            ends[root(tails[i]),default:[]].append(2*i+1)
        }
        func entry(_ x:Int)->Pt {x%2==0 ? parts[x/2].first! : parts[x/2].last!}
        func tangent(_ x:Int)->Pt {
            let path=parts[x/2],start=entry(x),rev=x%2==1
            let d=min(path.count-1,8)
            let v=path[rev ? path.count-1-d:d]-start
            return v*(1/max(0.1,v.dist(.zero)))
        }
        var next=[Int:Int]()
        for (key,list) in ends {
            center[key]=list.map(entry).reduce(.zero,+)*(1/Double(list.count))
            var pool=list
            if pool.count>32{return nil}
            while pool.count>1 {
                var best=pool.count==2 && list.count==2 ? 2.0:-0.19
                var i1:Int?,i2:Int?
                for (i,a) in pool.enumerated() {
                    let u=tangent(a)
                    for b in pool.dropFirst(i+1) where a/2 != b/2 {
                        let v=tangent(b),score=u.x*v.x+u.y*v.y
                        if score<best {best=score;i1=a;i2=b}
                    }
                }
                guard let a=i1,let b=i2 else{break}
                next[a]=b;next[b]=a;pool.removeAll{$0==a || $0==b}
            }
        }
        var visited=drop
        var lines=[Stroke]()
        for pass in 0..<2 {
            for start in 0..<(parts.count*2) where !visited.contains(start/2) && (pass==1 || next[start]==nil) {
                var chain=Stroke(),m=start
                while !visited.contains(m/2) {
                    let i=m/2
                    visited.insert(i)
                    var path=parts[i]
                    path[0]=center[root(heads[i])] ?? path[0]
                    path[path.count-1]=center[root(tails[i])] ?? path[path.count-1]
                    if m%2==1{path.reverse()}
                    if !chain.isEmpty {path.removeFirst()}
                    chain.append(contentsOf:path)
                    guard let other=next[m ^ 1] else{break}
                    m=other
                }
                if chain.count<2 {continue}
                if chain.count>3 {
                    for _ in 0..<3 {
                        let old=chain
                        for j in 1..<(old.count-1) {chain[j]=(old[j-1]+old[j]*2+old[j+1])*0.25}
                    }
                }
                chain=reduceStroke(chain,tolerance:0.96)
                if let a=chain.first,let b=chain.last, (b.x-a.x)+1.35*(b.y-a.y)<0 {chain.reverse()}
                if chain.count>=2{lines.append(chain)}
            }
        }
        for d in dots {lines.append([d-Pt(1.0,0.7),d+Pt(1.0,0.7)])}
        guard !lines.isEmpty,lines.count<=100 else{return nil}
        let span=Double(max(maxX-minX,maxY-minY))
        let width=min(0.92/max(1,span),1/em)
        let k=recenter ? 0.84/max(2,span):width
        lines.sort{$0[0].x+1.65*$0[0].y < $1[0].x+1.65*$1[0].y}
        return lines.map{line in line.map{p in Pt((0.5+(p.x-centerX)*k).clamped(0.02,0.98),(0.5+yOffset+(p.y-centerY)*k).clamped(0.02,0.98))}}
    }
}

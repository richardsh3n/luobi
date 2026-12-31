import Foundation

/// Use only handwritten Chinese text from enabled fields. Numeric cells,
/// graph labels, printed forms and formulas have a separate drawing style.
struct WritingCoverage {
    var total=0
    var matched=0
    var frequency=[Character:Int]()
    var proposed=[Character]()
    var extra:Int { proposed.reduce(0){$0+(frequency[$1] ?? 0)} }
    var transcript:String {
        stride(from:0,to:proposed.count,by:8).map{String(proposed[$0..<min($0+8,proposed.count)])}.joined(separator:"\n")
    }
    init(_ b:Notebook) {
        var order=[Character:Int]()
        for p in b.pages {
            let words = p.zones.isEmpty ? [p.text]:p.zones.filter{$0.enabled && $0.kind == .text}.map(\.text)
            for s in words {
                for ch in s where Self.chinese(ch) {
                    total+=1
                    let key=String(ch)
                    if b.custom[key]?.isEmpty==false || p.personal[key]?.isEmpty==false {matched+=1;continue}
                    if order[ch]==nil {order[ch]=total}
                    frequency[ch,default:0]+=1
                }
            }
        }
        proposed=Array(frequency.keys.sorted{ x,y in
            if frequency[x] == frequency[y] {return (order[x] ?? 0)<(order[y] ?? 0)}
            return (frequency[x] ?? 0)>(frequency[y] ?? 0)
        }.prefix(24))
    }
    static func chinese(_ c:Character)->Bool {
        guard c.unicodeScalars.count==1,let n=c.unicodeScalars.first?.value else{return false}
        return (0x3400...0x9fff).contains(n) || (0x20000...0x323af).contains(n)
    }
}

/// Native, local refit for additional examples. Each minibatch chooses
/// characters uniformly before choosing variants, so repeated particles
/// cannot dominate the style. Backpropagate robust two-way Chamfer distance
/// into the same 32-coefficient displacement field used at render time.
enum WriterFit {
    typealias Vector=SIMD16<Double>
    static let resolution=64
    struct Pair {
        let source:[Pt]
        let features:[Vector]
        let targets:[[Pt]]
    }
    static func resample(_ glyph:Glyph)->[Pt]? {
        var starts=[Pt](),ends=[Pt](),lengths=[Double](),total=0.0
        for line in glyph {
            for (a,b) in zip(line,line.dropFirst()) {
                let l=a.dist(b)
                guard l>0.00000001 && l.isFinite else{continue}
                starts.append(a);ends.append(b);total+=l;lengths.append(total)
            }
        }
        guard total>0.015 else{return nil}
        var j=0,out=[Pt]()
        out.reserveCapacity(resolution)
        for i in 0..<resolution {
            let at=(Double(i)+0.5)*total/Double(resolution)
            while j<lengths.count-1 && lengths[j]<at {j+=1}
            let lo=j==0 ? 0:lengths[j-1]
            out.append(starts[j]+(ends[j]-starts[j])*((at-lo)/(lengths[j]-lo)))
        }
        return out
    }
    static func corpus(_ source:Personal,base:PenFace)throws->[Pair] {
        var keys=source.keys.sorted().filter{$0.count==1 && WritingCoverage.chinese($0.first!)}
        // A cap bounds memory even when importing very large dictionaries.
        if keys.count>1600 {
            let count=keys.count
            keys=(0..<1600).map{keys[$0*count/1600]}
        }
        var items=[Pair]()
        for key in keys {
            try Task.checkCancellation()
            guard let c=key.first,let raw=PenLibrary.resolve(c,base),let basePts=resample(raw),
                  let list=source[key] else{continue}
            let variants=list.suffix(5).compactMap(resample)
            guard !variants.isEmpty else{continue}
            let box=PenAdjustment.Box(raw)
            items.append(Pair(source:basePts,features:basePts.map(box.features),targets:variants))
        }
        return items
    }
    private static func gradient(_ item:Pair,_ target:[Pt],_ wx:Vector,_ wy:Vector)->(Vector,Vector) {
        var mapped=[Pt](),factors=[Pt]()
        let n=resolution
        mapped.reserveCapacity(n);factors.reserveCapacity(n)
        for i in 0..<n {
            let f=item.features[i],x=tanh((f*wx).sum()),y=tanh((f*wy).sum())
            mapped.append(item.source[i]+Pt(0.14*x,0.14*y))
            factors.append(Pt(0.14*(1-x*x),0.14*(1-y*y)))
        }
        // The nearest matches in each direction can be found in one pass.
        var right=Array(repeating:Double.infinity,count:n),idx=Array(repeating:0,count:n)
        var delta=[Pt](repeating:.zero,count:n)
        for i in 0..<n {
            var best=Double.infinity,k=0
            let a=mapped[i]
            for j in 0..<n {
                let b=target[j],x=a.x-b.x,y=a.y-b.y,d=x*x+y*y
                if d<best{best=d;k=j}
                if d<right[j]{right[j]=d;idx[j]=i}
            }
            delta[i]=(a-target[k])*(0.5/sqrt(0.00009+best))+(a-item.source[i])*0.86
        }
        for j in 0..<n {
            let i=idx[j]
            delta[i]=delta[i]+(mapped[i]-target[j])*(0.5/sqrt(0.00009+right[j]))
        }
        var gx=Vector(repeating:0),gy=gx
        for i in 0..<n {
            gx+=item.features[i]*(factors[i].x*delta[i].x)
            gy+=item.features[i]*(factors[i].y*delta[i].y)
        }
        return (gx,gy)
    }
    private struct Optimizer {
        var w=Vector(repeating:0),m=Vector(repeating:0),v=Vector(repeating:0)
        mutating func step(_ g:Vector,_ rate:Double,_ t:Int) {
            m=m*0.9+g*0.1
            v=v*0.999+g*g*0.001
            let m1=m/(1-pow(0.9,Double(t))),v1=v/(1-pow(0.999,Double(t)))
            for j in 0..<16 {
                w[j]=(w[j]*(1-0.008*rate)-rate*m1[j]/(sqrt(v1[j])+1e-8)).clamped(-1.8,1.8)
            }
        }
    }
    static func train(_ source:Personal,base:PenFace,prior:HandTraits?)throws->HandTraits {
        let pairs=try corpus(source,base:base)
        guard pairs.count>=24 else{throw LuobiError("至少需要 24 个能和基础字体配对的不同汉字。当前有 \(pairs.count) 个。")}
        var x=Optimizer(),y=Optimizer()
        let steps=200,batch=24
        var rng=Noise(state:9081)
        func pick(_ count:Int)->Int {Int((rng.next()+1)*0.5*Double(count)).clamped(0,count-1)}
        for i in 1...steps {
            try Task.checkCancellation()
            var dx=Vector(repeating:0),dy=dx
            for _ in 0..<batch {
                let item=pairs[pick(pairs.count)]
                let (a,b)=gradient(item,item.targets[pick(item.targets.count)],x.w,y.w)
                dx+=a;dy+=b
            }
            let rate=0.001+0.020*(1+cos(Double.pi*Double(i)/Double(steps)))
            x.step(dx/Double(batch*resolution),rate,i);y.step(dy/Double(batch*resolution),rate,i)
        }
        let warp=PenAdjustment(output:(0..<16).map{x.w[$0]}+(0..<16).map{y.w[$0]})
        guard warp.valid else{throw LuobiError("样本分布不稳定，已保留原模型。")}
        return HandTraits(count:pairs.count,width:1,height:1,lean:0,slope:0,variation:prior?.variation ?? 0.28,base:base,adjustment:warp,alternatives:prior?.alternatives)
    }
}

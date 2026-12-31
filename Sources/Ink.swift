import Foundation

// Coordinates here are in a top-left unit square. Each | means a real lift.
// The Latin and symbol strokes were drawn for this app, independently of PenKai.
private let penSymbols:[Character:String] = [
    "0":"31 61 82 87 69 39 17 13 31","1":"23 51 59|29 89","2":"12 31 61 82 83 74 19 89",
    "3":"12 31 61 82 83 64 45 65 86 87 69 39 18","4":"69 61 16 86","5":"81 21 24 54 75 86 88 69 39 18",
    "6":"72 51 31 13 17 39 69 87 86 65 35 16","7":"11 81 45 29",
    "8":"44 23 22 41 61 82 83 64 25 16 18 39 69 88 86 75 44",
    "9":"28 49 69 87 83 61 31 13 14 35 65 84",
    "A":"09 41 51 99|26 76","B":"19 11 61 82 83 64 15 65 86 88 69 19",
    "C":"82 61 41 22 14 16 28 49 69 88","D":"19 11 51 72 84 86 78 59 19",
    "E":"81 11 19 89|15 65","F":"81 11 19|15 65","G":"82 61 31 13 17 39 69 88 85 55",
    "H":"11 19|81 89|15 85","I":"21 81|51 59|29 89","J":"31 81 87 69 39 17",
    "K":"11 19|81 16|44 89","L":"11 19 89","M":"19 11 55 91 99","N":"19 11 89 81",
    "O":"31 61 82 94 96 88 69 39 18 06 04 12 31","P":"19 11 61 82 84 65 15",
    "Q":"31 61 82 94 96 88 69 39 18 06 04 12 31|56 99",
    "R":"19 11 61 82 84 65 15|45 89","S":"82 61 31 12 13 24 75 86 88 69 39 18",
    "T":"01 91|51 59","U":"11 17 39 69 87 81","V":"11 49 59 91","W":"01 29 45 69 91",
    "X":"11 89|81 19","Y":"11 55 91|55 59","Z":"11 81 19 89",
    "a":"84 89|85 64 34 16 18 39 69 88","b":"11 19|15 34 64 86 87 69 39 18",
    "c":"85 64 34 15 17 39 69 88","d":"81 89|85 64 34 16 17 39 69 88",
    "e":"16 86 75 64 34 15 17 39 69 88","f":"82 71 51 33 39|14 74",
    "g":"75 63 33 14 16 37 57 76|73 79 5B 2B 1A","h":"11 19|16 34 64 85 89",
    "i":"52 53|55 59","j":"62 63|65 6A 5B 2B","k":"11 19|84 17|46 89","l":"41 48 59 69",
    "m":"04 09|05 24 34 45 49|45 64 84 95 99","n":"14 19|15 34 64 85 89",
    "o":"34 64 85 87 69 39 17 15 34","p":"13 1B|14 33 63 85 86 68 38 17",
    "q":"83 8B|84 63 33 15 16 38 68 87","r":"14 19|16 34 64 75",
    "s":"85 64 34 15 26 77 88 69 39 18","t":"32 38 49 69 88|14 74",
    "u":"14 18 39 69 88|84 89","v":"14 49 59 94","w":"04 29 46 69 94",
    "x":"14 89|84 19","y":"13 47 53|83 4A 3B 1B","z":"14 84 19 89",
    "。":"18 37 58 59 3A 19 18","，":"28 39 1A","、":"17 39","；":"24 34|27 38 1A",
    "：":"24 34|28 38","！":"41 46|48 49","？":"12 31 61 72 73 44 46|48 49",
    "（":"71 43 35 47 79","）":"21 53 65 57 29","《":"51 25 59|91 65 99","》":"01 35 09|41 75 49",
    "【":"81 31 39 89","】":"11 61 69 19","「":"81 31 35","」":"65 69 19",
    "『":"81 21 25|83 43 45","』":"75 79 19|55 57 17","〈":"71 35 79","〉":"21 65 29",
    "“":"31 12 13 23|71 52 53 63","”":"21 31 32 13|61 71 72 53","‘":"51 32 33 43","’":"41 51 52 33",
    ".":"49 59",",":"48 59 3A",":":"44 54|48 58",";":"44 54|48 59 3A","?":"12 31 61 82 83 54 55 56|58 59",
    "!":"51 56|58 59","'":"51 43","\"":"31 23|71 63","-":"15 85","—":"05 95","–":"05 95","_":"09 99",
    "(":"71 43 35 47 79",")":"21 53 65 57 29","[":"71 31 39 79","]":"21 61 69 29",
    "{":"71 51 33 34 15 36 37 59 79","}":"21 41 63 64 85 66 67 49 29",
    "<":"82 15 88",">":"12 85 18","/":"81 19","\\":"11 89","|":"51 59",
    "=":"14 84|17 87","+":"15 85|51 59","±":"14 84|51 57|19 89","×":"22 88|82 28",
    "÷":"15 85|52 53|57 58","*":"24 76|74 26|52 58","%":"81 19|21 32 23 12 21|77 88 79 68 77",
    "&":"88 69 49 28 27 33 51 62 63 45 19 18 36 89|86 68",
    "@":"86 67 66 64 44 35 36 47 66|86 83 61 31 13 06 18 39 79",
    "#":"31 19|71 59|14 94|07 87","$":"82 31 13 24 75 86 68 18|50 59",
    "^":"23 51 83","~":"16 34 55 66 84","\u{60}":"32 53","·":"45 55","…":"15 25|45 55|75 85",
    "→":"05 95|62 95 68","←":"95 05|32 05 38","↑":"59 51|24 51 84","↓":"51 59|26 59 86",
    "≤":"81 14 87|19 89","≥":"11 84 17|19 89","≠":"14 84|17 87|71 29","≈":"14 32 64 83|18 36 68 87",
    "√":"16 27 39 71 91","∞":"15 24 34 66 76 85 74 64 36 26 15",
    "°":"31 52 43 23 12 31","℃":"21 32 23 12 21|94 73 55 58 79 99",
    "π":"14 94|34 29|74 78 89","α":"84 68 49 29 17 15 34 54 89","β":"1A 22 41 61 82 73 44 75 86 78 49 28",
    "γ":"14 34 55 69 64 84","δ":"64 32 31 61|55 34 16 18 39 69 87 75 55",
    "θ":"61 41 23 17 39 59 77 83 61|25 75","λ":"21 41 89|55 19",
    "μ":"23 1B|24 27 38 58 74 79","σ":"94 44 25 17 39 69 87 64","τ":"14 94|54 48 59 79",
    "φ":"34 64 85 87 68 38 16 15 34|61 4A","ω":"34 16 18 29 48 55 58 69 88 86 74",
    "Δ":"09 51 99 09","Ω":"19 39 17 13 31 61 83 87 69 89","Σ":"81 11 55 19 89",
    "∑":"81 11 55 19 89","△":"09 51 99 09","○":"32 62 84 86 68 38 16 14 32",
    "□":"11 81 89 19 11","✓":"16 39 82","¥":"11 55 91|25 85|27 87|55 59",
    "＋":"15 85|51 59","－":"15 85","％":"81 19|21 32 23 12 21|77 88 79 68 77"
]
private let aliases: [Character:Character] = ["−":"-","～":"~","￥":"¥","•":"·","µ":"μ","Ω":"Ω","✕":"×","／":"/","‧":"·","﹣":"-","‐":"-","　":" "]
private let smallScripts = Array("⁰¹²³⁴⁵⁶⁷⁸⁹₀₁₂₃₄₅₆₇₈₉")
func canonical(_ c:Character)->Character {
    if let v=aliases[c] {return v}
    if penSymbols[c]==nil, c.unicodeScalars.count==1,let code=c.unicodeScalars.first?.value, code>=0xff01,code<=0xff5e,let u=Unicode.Scalar(code-0xfee0) {return Character(u)}
    return c
}
func relativeWidth(_ char:Character)->Double {
    if char==" " {return 0.43}
    if char=="　" {return 1}
    let c=canonical(char)
    if "ilI.,!;:'|".contains(c) {return 0.32}
    if "fjt()[]{}？：。！、；，".contains(c) {return 0.51}
    if "wmWM@%".contains(c) {return 0.86}
    if smallScripts.contains(c) {return 0.45}
    if c.isASCII {return c.isUppercase ? 0.69:0.61}
    return 1
}

// Width in em for handwritten prose. Formulae, plots and tables retain
// their technical lettering and their existing layout.
func proseWidth(_ c:Character,_ natural:Bool)->Double {
    guard natural else{return relativeWidth(c)}
    if c==" " {return 0.27}
    if c=="±" {return 0.71}
    if c=="/" {return 0.38}
    if c=="1" {return 0.43}
    if c=="i" || c=="l" {return 0.29}
    if c=="r" {return 0.425}
    if c=="m" {return 0.74}
    if c=="，" || c=="。" || c=="、" {return 0.48}
    if c.isASCII && (c.isLetter || c.isNumber) {return relativeWidth(c)*0.89}
    return relativeWidth(c)
}

final class PenLibrary: @unchecked Sendable {
    static let shared = PenLibrary()
    private var raw=[Character:Substring]()
    private var cache=[Character:Glyph]()
    private let lock=NSLock()
    var chineseCount:Int { raw.count }
    init(source:URL?=nil) {
        let url=source ?? Bundle.main.url(forResource:"PenKai",withExtension:"tsv") ?? URL(fileURLWithPath:"Resources/PenKai.tsv")
        if let data=try? String(contentsOf:url,encoding:.utf8) {
            for line in data.split(separator:"\n") where line.first != "#" {
                if let c=line.first,let tab=line.firstIndex(of:"\t"){raw[c]=line[line.index(after:tab)...]}
            }
        }
    }
    private func readGlyph(_ c:Character) -> Glyph? {
        if let index=smallScripts.firstIndex(of:c) {
            let digits=Array("0123456789")
            return readGlyph(digits[index%10])?.map{$0.map{Pt($0.x,$0.y*0.60+(index>=10 ? 0.45:0))}}
        }
        if let plan=penSymbols[c] {
            return plan.split(separator:"|").map { piece -> Stroke in
                piece.split(separator:" ").map { code -> Pt in
                    let a=Array(code.utf8)
                    return Pt(Double(Int(a[0])-48)/10.0+0.035,Double(a[1] == 65 ? 10 : a[1] == 66 ? 11 : Int(a[1])-48)/12.0+0.06)
                }
            }
        }
        guard let string=raw[c] else {return nil}
        return string.split(separator:"|").map { piece -> Stroke in
            piece.split(separator:" ").compactMap { pair -> Pt? in
                let v=pair.split(separator:",")
                guard v.count==2,let x=Double(v[0]),let y=Double(v[1]) else{return nil}
                return Pt(x/1024,(900-y)/1024)
            }
        }
    }
    private static func load(_ name:String)->PenLibrary {
        let url=Bundle.main.url(forResource:name,withExtension:"tsv") ?? URL(fileURLWithPath:"Resources/"+name+".tsv")
        return PenLibrary(source:url)
    }
    static let longCang = load("LuobiDaily")
    static let qingSong = load("LuobiBallpoint")
    static let zhiMang = load("LuobiRunning")
    static func face(_ type:PenFace)->PenLibrary {
        switch type {
        case .kai:return shared
        case .line:return longCang
        case .pen:return qingSong
        case .cursive:return zhiMang
        }
    }
    static func resolve(_ char:Character,_ face:PenFace?)->Glyph? {
        if let face,face != .kai, let code=char.unicodeScalars.first?.value,(0x3400...0x9fff).contains(code),
           let g=Self.face(face).glyph(char), !g.isEmpty{return g}
        return shared.glyph(char)
    }
    func glyph(_ char:Character)-> Glyph? {
        let c=canonical(char)
        lock.lock()
        defer{lock.unlock()}
        if let glyph=cache[c] {return glyph}
        guard let lines=readGlyph(c) else { return nil }
        let shape=lines.map{curve($0)}
        cache[c]=shape
        return shape
    }
}

// Round bends locally. Protect acute hooks; simplify in millimetres afterwards.
func curve(_ points: Stroke) -> Stroke {
    guard points.count>2 else {return points}
    var out=[points[0]]
    for i in 1..<(points.count-1) {
        let a=points[i-1],b=points[i],c=points[i+1]
        let u=a-b,v=c-b,d=a.dist(b),e=b.dist(c)
        if d<0.0001 || e<0.0001 {continue}
        let dot=(u.x*v.x+u.y*v.y)/(d*e)
        if dot>0.20 || dot < -0.995 {out.append(b);continue}
        let t=min(0.094,min(d,e)*(dot > -0.35 ? 0.15:0.42))
        let start=b+u*(t/d),end=b+v*(t/e)
        out.append(start)
        out.append(start*0.25+b*0.5+end*0.25)
        out.append(end)
    }
    out.append(points[points.count-1])
    return out
}
func reduceStroke(_ line:Stroke,tolerance:Double) -> Stroke {
    if line.count<3 {return line}
    var needed=Array(repeating:false,count:line.count)
    needed[0]=true;needed[line.count-1]=true
    var intervals=[(0,line.count-1)]
    while let (lo,hi)=intervals.popLast(), hi>lo {
        if hi==lo+1 {continue}
        let a=line[lo],ab=line[hi]-a, d=max(ab.x*ab.x+ab.y*ab.y,1e-12)
        var far=tolerance,index=lo
        for i in (lo+1)..<hi {
            let v=line[i]-a
            let t=((v.x*ab.x+v.y*ab.y)/d).clamped(0,1)
            let dist=(a+ab*t).dist(line[i])
            if dist>far {far=dist;index=i}
        }
        if index != lo {needed[index]=true;intervals.append((lo,index));intervals.append((index,hi))}
    }
    return line.enumerated().compactMap{needed[$0.offset] ? $0.element : nil}
}
struct Noise {
    var state: UInt64
    mutating func next() -> Double {
        state &+= 0x9e3779b97f4a7c15
        var x=state
        x=(x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
        x=(x ^ (x >> 27)) &* 0x94d049bb133111eb
        return Double((x ^ (x >> 31)) >> 11)/4503599627370496.0 - 1
    }
}
func renderSlot(_ slot:GlyphSlot,style f:Format,personal:Personal,variantIndex:Int?=nil)-> Glyph? {
    var rng=Noise(state:f.seed &+ (UInt64(slot.index+1) &* 106_721))
    let shape:Glyph
    var special=false
    if f.usePersonal != false,let variants=personal[String(slot.char)], !variants.isEmpty {
        special=true
        shape=variants[((variantIndex ?? slot.index)+Int(f.seed%65535))%variants.count]
    } else if f.usePersonal != false, f.useTraits != false, let hand=f.hand,
              hand.base == (f.face ?? .kai), let chosen=hand.alternatives?.chosen(slot.char) {
        // These are already final single-line paths. Do not deform them twice.
        special=true
        shape=chosen
    } else if f.penRhythm == true,let pen=NoteForms.base[slot.char] {shape=pen}
    else if let builtIn=PenLibrary.resolve(slot.char,f.face) {shape=builtIn}
    else {return nil}
    let ideograph=(0x3400...0x9fff).contains(slot.char.unicodeScalars.first?.value ?? 0)
    let selected=(f.useTraits != false && f.usePersonal != false && !special && ideograph) ? f.hand:nil
    let learned=selected?.base == (f.face ?? .kai) ? selected?.adjustment:nil
    let model=learned == nil ? selected:nil
    let adapted=learned?.transform(shape) ?? shape
    let rhythm=f.penRhythm == true
    let v=special ? min(f.variation,rhythm ? 0.32:0.20) : f.variation
    // One smooth baseline per line, anchored to physical paper coordinates.
    // The low-frequency motion is shared by adjacent letters, not point jitter.
    let phase=Double(f.seed % 6283)*0.001 + floor(slot.at.y*10)*0.0448
    let along=slot.at.x/max(slot.size,1)
    let wave=sin(phase+along*0.39)*0.043+sin(phase*1.32+along*0.16)*0.040
    let rise=rhythm && f.pitch>slot.size*1.05 ? wave*min(1,f.variation*2):0
    let pace=rhythm ? cos(phase+along*0.72)*0.043*min(1,f.variation*2) : 0
    let isLatin=slot.char.isASCII && (slot.char.isLetter || slot.char.isNumber)
    let noteLean = rhythm && isLatin ? 0.052:0.0
    let scale=1+rng.next()*0.085*v, sx=scale*(1+0.065*v*rng.next())
    let defaultLean=(special || selected != nil) ? 0.0:(f.script == .flowing ? 0.14 : f.script == .natural ? 0.046 : 0)
    let lean=defaultLean + (model?.lean ?? 0)+rng.next()*0.092*v+noteLean
    let tilt=rng.next()*0.097*v + (model?.slope ?? (!special && f.script == .flowing ? -0.038:0))
    let offset=Pt(rng.next()*0.038*v+pace,rng.next()*0.069*v+rise)
    let center=slot.at+Pt(slot.width*0.5,slot.size*0.5)
    let pad=min(slot.size*0.1,f.nib*0.55)
    var lines=Glyph()
    for raw in adapted {
        let nudge=Pt(rng.next()*0.011*v,rng.next()*0.013*v)
        var stroke=Stroke()
        for p in (rhythm && special ? NoteForms.soften(raw) : raw) {
            let dx=p.x-0.5,dy=p.y-0.5
            let xx=dx*sx*(model?.width ?? 1)-dy*lean+offset.x+nudge.x
            let yy=dy*scale*(model?.height ?? 1)+dx*tilt+offset.y+nudge.y
            let x=(center.x+xx*slot.width).clamped(slot.box.x+pad,slot.box.right-pad)
            let y=(center.y+yy*slot.size).clamped(slot.box.y+pad,slot.box.bottom-pad)
            let pt=Pt(x,y)
            if (stroke.last?.dist(pt) ?? 1)>0.021 {stroke.append(pt)}
        }
        if stroke.count==1 {let p=stroke[0];stroke.append(Pt(p.x+(p.x<center.x ? 0.08 : -0.08),p.y))}
        let simple=reduceStroke(stroke,tolerance:min(0.045,slot.size*0.006))
        if !special,f.script == .flowing,let last=lines.last?.last,let first=simple.first,
           last.dist(first)<min(0.52,slot.size*0.075) {
            lines[lines.count-1].append(contentsOf:simple)
        } else if simple.count>=2 {lines.append(simple)}
    }
    return lines.isEmpty ? nil : lines
}

// Hand-drawn centre lines for prose, in a 100 x 100 writing cell. Personal
// tracings are looked up first. The engine, exporter and plotter use the
// same polylines. None of these constructed forms is an extra training label.
private enum NoteForms {
    // Round small camera/skeleton corners without flattening pointed turns.
    static func soften(_ s:Stroke)->Stroke {
        guard s.count>2 else{return s}
        var o:Stroke=[s[0]]
        for i in 1..<s.count-1 {
            let a=s[i-1],b=s[i],c=s[i+1],u=a-b,v=c-b
            let l=a.dist(b),r=c.dist(b)
            guard min(l,r)>0.001 else{continue}
            let cosA=(u.x*v.x+u.y*v.y)/(l*r)
            if cosA>0.18 || cosA < -0.992 {o.append(b);continue}
            let d=min(0.042,min(l,r)*(cosA > -0.23 ? 0.17:0.34))
            let p=b+u*(d/l),q=b+v*(d/r)
            o.append(p);o.append(p*0.25+b*0.5+q*0.25);o.append(q)
        }
        o.append(s[s.count-1]);return o
    }
    static let base:[Character:Glyph] = {
        // Each path consists of an initial point and one or more cubic
        // segments. Sharp corners can be made with collinear handles.
        var out=[Character:Glyph]()
        func add(_ c:Character,_ paths:[[Double]]) {
            out[c]=paths.map { values in
                precondition(values.count>=8 && (values.count-2)%6==0)
                func p(_ i:Int)->Pt{Pt(values[i]*0.01,values[i+1]*0.01)}
                var a=p(0),s:Stroke=[a]
                for i in stride(from:2,to:values.count,by:6) {
                    let b=p(i),c=p(i+2),d=p(i+4)
                    let n=Int(ceil((a.dist(b)+b.dist(c)+c.dist(d))*17)).clamped(3,24)
                    for j in 1...n {
                        let t=Double(j)/Double(n),u=1-t
                        let left=a*(u*u*u)+b*(3*u*u*t)
                        let right=c*(3*u*t*t)+d*(t*t*t)
                        s.append(left+right)
                    }
                    a=d
                }
                return s
            }
        }
        add("0",[[57,18,27,14,11,42,12,62,12,89,48,92,71,74,94,56,88,15,61,17,54,17,52,18,47,19]])
        add("1",[[14,33,34,29,53,22,63,17,60,34,55,60,49,83]])
        add("2",[[9,33,26,14,68,11,76,25,84,38,50,61,11,79,32,77,64,78,90,75]])
        add("3",[[9,29,26,19,76,12,76,23,75,32,52,41,34,47,98,32,100,72,45,81,26,84,14,80,9,76]])
        add("4",[[58,16,44,31,22,44,7,58,34,57,62,55,91,54],[70,28,65,46,62,63,60,85]])
        add("5",[[86,17,65,19,41,21,27,20,24,29,21,38,18,49,57,35,90,45,80,64,72,80,30,87,10,74]])
        add("6",[[73,16,37,26,6,55,17,73,29,91,75,84,82,61,87,45,57,36,21,55]])
        add("7",[[10,22,39,21,62,20,87,17,65,40,46,62,36,84]])
        add("8",[[61,18,38,11,10,24,23,39,35,51,91,58,77,73,62,89,8,85,13,68,18,52,87,41,81,25,79,20,70,17,60,18]])
        add("9",[[80,26,77,12,30,15,16,37,3,56,34,63,58,50,74,41,79,28,80,22,77,41,69,67,56,83]])
        add("r",[[14,43,12,55,13,67,14,81,24,60,51,37,82,44]])
        add("m",[[7,43,6,54,8,68,7,80,28,35,48,30,42,79,53,56,78,30,81,48,83,61,77,85,95,76]])
        add("i",[[44,25,46,27,50,28,54,28],[47,44,46,54,33,82,60,78]])
        add("n",[[13,43,13,55,14,68,14,81,28,53,75,22,75,53,75,68,67,82,90,77]])
        add("N",[[9,82,13,63,14,34,19,18,40,40,49,60,75,80,79,63,82,33,86,15]])
        add("L",[[27,15,22,42,17,60,16,81,34,78,65,79,91,74]])
        add("C",[[88,26,70,6,20,26,14,56,8,85,54,88,86,72]])
        add("℃",[[20,15,8,16,8,32,20,31,32,30,32,15,20,15],[91,26,77,8,40,28,36,55,33,81,65,87,89,70]])
        add("°",[[24,15,12,16,11,31,24,30,37,29,36,14,24,15]])
        add("/",[[92,17,68,33,33,64,8,86]])
        add("±",[[13,39,36,37,64,39,86,35],[51,17,50,32,48,44,47,60],[13,76,37,74,62,76,86,73]])
        add("。",[[30,69,15,66,11,83,29,83,50,83,52,69,30,69]])
        add("，",[[29,70,43,75,29,83,16,89]])
        add("、",[[14,61,22,66,31,71,46,75]])
        add("：",[[30,36,33,36,36,37,38,39],[27,71,31,71,35,72,37,74]])
        return out
    }()
}

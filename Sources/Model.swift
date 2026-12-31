import Foundation
import CoreGraphics

extension Comparable {
    func clamped(_ lower: Self, _ upper: Self) -> Self { min(max(self, lower), max(lower, upper)) }
}
func decimal(_ n: Double, _ digits: Int = 1) -> String {
    if n == n.rounded() && abs(n) < 1e9 { return String(Int(n)) }
    return String(format: "%.\(digits)f", locale: Locale(identifier:"en_US_POSIX"), n)
}
func clockTime(_ t: Double) -> String {
    let n = Int(t.clamped(0, 99_999_999).rounded(.up))
    return n >= 3600 ? String(format:"%d:%02d:%02d",n/3600,n/60%60,n%60) : String(format:"%02d:%02d",n/60,n%60)
}
struct LuobiError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
struct Pt: Codable, Hashable {
    var x,y: Double
    init(_ x:Double, _ y:Double) { self.x=x; self.y=y }
    static let zero = Pt(0,0)
    static func +(a:Self,b:Self) -> Self { .init(a.x+b.x, a.y+b.y) }
    static func -(a:Self,b:Self) -> Self { .init(a.x-b.x, a.y-b.y) }
    static func *(a:Self,b:Double) -> Self { .init(a.x*b, a.y*b) }
    func dist(_ p:Self) -> Double { hypot(x-p.x, y-p.y) }
    var cg: CGPoint { .init(x:x,y:y) }
}
typealias Stroke = [Pt]
typealias Glyph = [Stroke]
typealias Personal = [String: [Glyph]]
struct Area: Codable, Equatable {
    var x,y,w,h: Double
    var right:Double { x+w }
    var bottom:Double { y+h }
    var rect: CGRect { CGRect(x:x,y:y,width:w,height:h) }
    func contains(_ p:Pt, slop:Double=0.001)-> Bool {
        p.x >= x-slop && p.y >= y-slop && p.x <= right+slop && p.y <= bottom+slop
    }
}
struct Zone: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var text: String
    var area: Area
    var fit = true
    var center = false
    var kind:FieldKind = .text
    var table:TableSpec?
    var graph:GraphSpec?
    var paths:Glyph?
    var size:Double?
    var pitch:Double?
    var enabled=true
    var isLegend=false
}
enum GuidePaper: String, Codable, CaseIterable {
    case blank="空白", ruled="横线", grid="方格"
}
enum PenFace:String,Codable,CaseIterable {
    case kai,line,pen,cursive
    var title:String {switch self {case .kai:return "落笔楷体";case .line:return "龙藏手写";case .pen:return "清松行楷";case .cursive:return "志莽行书"}}
    var detail:String {switch self {case .kai:return "逐笔楷书，适合小字与表格";case .line:return "松弛的日常笔迹，适合实验正文";case .pen:return "硬笔行楷，适合摘要与笔记";case .cursive:return "行笔连贯，适合短标题"}}
}
enum ScriptStyle:String, Codable, CaseIterable {
    case formal="工整", natural="自然", flowing="流畅"
    var spread:Double { switch self {case .formal:return 0;case .natural:return 0.52;case .flowing:return 0.76} }
}
enum SheetKind: String, CaseIterable, Codable {
    case a4="A4", a5="A5", b5="B5", card="明信片", custom="自定义"
    var size:Pt {
        switch self {
        case .a4:return Pt(210,297)
        case .a5:return Pt(148,210)
        case .b5:return Pt(176,250)
        case .card:return Pt(148,100)
        case .custom:return Pt(210,297)
        }
    }
}
// Optional local regression model. Compact polynomial features and a bounded
// displacement leave the list of pen lifts, dots and stroke endpoints intact.
// Version 1 is interoperable with Tools/HandFit/train.py. Other versions must
// fail closed without ever indexing untrusted coefficients.
struct PenAdjustment: Codable, Equatable {
    var version=1
    var hidden=0
    var inner=[Double]()
    var output=[Double]()
    var valid:Bool {
        version==1 && (hidden==0 || hidden==16) && inner.count==16*hidden && output.count==32 &&
        inner.allSatisfy{$0.isFinite && abs($0)<=6} && output.allSatisfy{$0.isFinite && abs($0)<=6}
    }
    struct Box {
        var w,h,cx,cy:Double
        init(_ glyph:Glyph) {
            var l=Double.infinity,r = -Double.infinity,t=Double.infinity,b = -Double.infinity
            for line in glyph {for p in line {l=min(p.x,l);r=max(p.x,r);t=min(p.y,t);b=max(p.y,b)}}
            if !l.isFinite {l=0;r=1;t=0;b=1}
            w=((r-l-0.74)*3).clamped(-1,1);h=((b-t-0.74)*3).clamped(-1,1)
            cx=((r+l-1)*5).clamped(-1,1);cy=((t+b-1)*5).clamped(-1,1)
        }
        func features(_ p:Pt)->SIMD16<Double> {
            let x=2*p.x-1,y=2*p.y-1
            return SIMD16<Double>(1,x,y,x*y,x*x,y*y,cx,cy,w,h,x*w,y*h,x*h,y*w,x*x*x,y*y*y)
        }
    }
    func transform(_ glyph:Glyph)->Glyph {
        guard valid else{return glyph}
        let box=Box(glyph)
        return glyph.map {line in line.map {p in
            var f=box.features(p)
            if hidden==16 {
                var t=SIMD16<Double>(repeating:0)
                for row in 0..<16 {
                    var z=0.0
                    for j in 0..<16 {z+=inner[row*16+j]*f[j]}
                    t[row]=tanh(z)
                }
                f=t
            }
            var dx=0.0,dy=0.0
            for j in 0..<16 {dx+=output[j]*f[j];dy+=output[j+16]*f[j]}
            return Pt((p.x+0.14*tanh(dx)).clamped(0.015,0.985),(p.y+0.14*tanh(dy)).clamped(0.015,0.985))
        }}
    }
}

/// Optional precomputed candidates from the owner's own style references.
/// The two generated forms are kept out of the personal sample dictionary.
/// Nothing is used until the user explicitly selects a form for that character.
struct PenAlternatives: Codable,Equatable {
    var forms:Personal
    var picks:[String:Int]
    var valid:Bool {
        guard !forms.isEmpty,forms.count<=512,picks.count<=forms.count else{return false}
        for (key,i) in picks {
            guard (0...1).contains(i),forms[key]?.indices.contains(i)==true else{return false}
        }
        for (key,options) in forms {
            guard key.unicodeScalars.count==1,let code=key.unicodeScalars.first?.value,
                  (0x3400...0x9fff).contains(code),options.count==2 else{return false}
            for glyph in options {
                guard (1...64).contains(glyph.count),glyph.reduce(0,{$0+$1.count})<=256 else{return false}
                for line in glyph {
                    guard line.count>=2,let first=line.first,
                          line.contains(where:{$0 != first}),
                          line.allSatisfy({$0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y)}) else{return false}
                }
            }
        }
        return true
    }
    func chosen(_ ch:Character)->Glyph? {
        let key=String(ch)
        guard let i=picks[key],(0...1).contains(i),let options=forms[key],options.indices.contains(i) else{return nil}
        return options[i]
    }
}

struct HandTraits: Codable,Equatable {
    var count:Int
    var width:Double
    var height:Double
    var lean:Double
    var slope:Double
    var variation:Double
    var base:PenFace
    var adjustment:PenAdjustment?
    var alternatives:PenAlternatives?
    mutating func normalize() {
        width=width.clamped(0.78,1.13);height=height.clamped(0.82,1.10)
        lean=lean.clamped(-0.23,0.23);slope=slope.clamped(-0.18,0.18)
        variation=variation.clamped(0.1,0.8);count=count.clamped(0,12000)
    }
}
struct Format: Codable, Equatable {
    var width=148.0, height=210.0
    var left=14.0, right=14.0, top=16.0, bottom=16.0
    var size=6.0, pitch=9.0, gap=0.35
    var nib=0.38
    var paper = GuidePaper.ruled
    var script = ScriptStyle.natural
    var face:PenFace?
    var hand:HandTraits?
    var usePersonal:Bool?
    var useTraits:Bool?
    // Optional to preserve the exact paths of saved 0.9 manuscripts.
    var penRhythm:Bool?
    var variation=0.52
    var seed: UInt64=642
    var indent=0
    var isLandscape:Bool { width>height }
    var kind: SheetKind { SheetKind.allCases.first(where: {
        $0 != .custom && min($0.size.x,$0.size.y) == min(width,height) && max($0.size.x,$0.size.y) == max(width,height)
    }) ?? .custom }
    var body: Area { Area(x:left,y:top,w:width-left-right,h:height-top-bottom) }
    var sheet: Area { Area(x:0,y:0,w:width,h:height) }
    mutating func choose(_ preset:SheetKind) {
        guard preset != .custom else {return}
        width=preset.size.x; height=preset.size.y
        if min(width,height) < 110 {
            left=min(10,left);right=min(10,right);top=min(10,top);bottom=min(10,bottom)
        }
        normalize()
    }
    static func handwrittenA4() -> Format {
        var f = Format()
        f.choose(.a4)
        f.paper = .blank
        f.face = .pen
        f.script = .natural
        f.penRhythm = true
        f.variation = 0.56
        f.size = 4.8
        f.pitch = 7.6
        f.normalize()
        return f
    }
    mutating func normalize() {
        width=width.clamped(40,600);height=height.clamped(40,600)
        size=size.clamped(2.5,min(22,min(width,height)*0.42))
        pitch=pitch.clamped(size,40);gap=gap.clamped(0,8);nib=nib.clamped(0.15,1.5)
        variation=variation.clamped(0,1);indent=indent.clamped(0,4);hand?.normalize()
        left=left.clamped(0,width-size-3);right=right.clamped(0,width-left-size-1)
        top=top.clamped(0,height-size-3);bottom=bottom.clamped(0,height-top-size-1)
    }
}
struct Manuscript: Codable, Equatable {
    var version = 1
    var title = "未命名手稿"
    var text = ""
    var style = Format()
    var zones = [Zone]()
    var template:ReferenceType = .none
    var templatePage:Int?
    var reference:ReferencePair?
    var paperSize:Pt {Pt(style.width,style.height)}
    var defaultRef:ReferencePair {reference ?? .corner(style.width)}
    var background:Data?
    var backgroundName:String?
    var personal=Personal()
    var allText:String { zones.isEmpty ? text : zones.map(\.text).joined(separator:"\n") }
    static var example:Self {
        .init(title:"山路手记",text:"""
        山路手记

        清晨六点，我带了一卷胶片出门。
        城里还没有车，沿江的路被薄雾
        遮去一半。过了桥，天才慢慢亮。

        山路的第三个弯，有一小片空地。
        我把车停在树下，等第一束光从
        对面山头落下来。

        等了很久，风把雾吹散了一点。
        光穿过枝叶，沿着车身走到后轮。
        我只按了一次快门。

        回程的时候，江面已经亮得晃眼。
        那一卷胶片，还剩三十五张。
        """)
    }
    func checked() throws -> Self {
        var d=self
        guard (version==1 || version==2), text.count<=50000, allText.count<=50000, title.count<512,
              zones.count<=100, Set(zones.map(\.id)).count==zones.count, personal.count<=12000 else {
            throw LuobiError("无法打开这个版本的手稿，或内容超出单份手稿的限制。")
        }
        guard style.hand?.adjustment?.valid != false,style.hand?.alternatives?.valid != false else{throw LuobiError("个人笔迹参数无效。请重新导入笔迹档案。")}
        // A pre-1.1.1 reader must reject a page with a registered plot,
        // rather than silently add margins and ink over a printed scale.
        d.version=zones.contains{$0.kind == .plot && $0.graph?.printedAxes == true} ? 2:1
        d.style.normalize()
        if let ref=reference,!ref.checked(d.paperSize) {throw LuobiError("对纸点无效。")}
        for z in zones {
            guard z.area.w>=3, z.area.h>=3,z.area.x>=0,z.area.y>=0,
                  z.area.right<=d.style.width+0.001,z.area.bottom<=d.style.height+0.001 else {
                throw LuobiError("填写区超出纸张，请检查文件。")
            }
        }
        for (key,list) in personal {
            guard key.count==1, list.count<=20, !list.isEmpty else {throw LuobiError("个人字形格式不正确。")}
            for variant in list {
                guard !variant.isEmpty,variant.count<=100,variant.reduce(0,{$0+$1.count})<=4000,
                   variant.allSatisfy({$0.count>=2 && $0.allSatisfy{ (0...1).contains($0.x) && (0...1).contains($0.y) }})
                else {throw LuobiError("个人笔画数据不完整。")}
            }
        }
        return d
    }
    mutating func resize(_ f:Format) {
        let sx=f.width/style.width, sy=f.height/style.height
        if sx != 1 || sy != 1 {
            if let r=reference {
                reference=ReferencePair(name:r.name,a:Pt(r.a.x*sx,r.a.y*sy),b:Pt(r.b.x*sx,r.b.y*sy))
                if reference?.checked(Pt(f.width,f.height)) != true {reference=nil}
            }
            for i in zones.indices {
                let a=zones[i].area
                let w=max(3,a.w*sx),h=max(3,a.h*sy)
                zones[i].area=Area(x:min(a.x*sx,f.width-w),y:min(a.y*sy,f.height-h),w:w,h:h)
            }
        }
        style=f
    }
}
struct GlyphSlot {
    let char:Character
    let at:Pt
    let width:Double
    let size:Double
    let index:Int
    let box:Area
}
struct PagePlan {
    var slots=[GlyphSlot]()
    var strokes=Glyph()
    var missing=[GlyphSlot]()
    var ranges=[UUID:Range<Int>]()
    var fitSizes=[UUID:Double]()
    var warnings=[String]()
    var ink=0.0, travel=0.0
    var count:Int { slots.count }
    var valid:Bool { !strokes.isEmpty && missing.isEmpty && warnings.isEmpty }
    var bounds:Area? {
        guard let p=strokes.first?.first else {return nil}
        var x=p.x,y=p.y,r=x,b=y
        for stroke in strokes {for pt in stroke { x=min(x,pt.x);y=min(y,pt.y);r=max(r,pt.x);b=max(b,pt.y) }}
        return Area(x:x,y:y,w:r-x,h:b-y)
    }
    /// 2D convex hull (Andrew's monotone chain) of actual ink points.
    /// Every vertex is a real stroke point, so tracing it never enters empty
    /// bounding-box corners where paper clamps typically sit.
    var inkHull:[Pt] {
        var pts=[Pt]()
        for stroke in strokes { pts.append(contentsOf:stroke) }
        guard !pts.isEmpty else {return []}
        pts.sort { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        var unique=[Pt]()
        for p in pts {
            if let last=unique.last, abs(last.x-p.x)<1e-4 && abs(last.y-p.y)<1e-4 {continue}
            unique.append(p)
        }
        guard unique.count > 2 else {return unique}
        func cross(_ o:Pt,_ a:Pt,_ b:Pt)->Double {
            (a.x-o.x)*(b.y-o.y)-(a.y-o.y)*(b.x-o.x)
        }
        var lower=[Pt]()
        for p in unique {
            while lower.count>=2 && cross(lower[lower.count-2],lower[lower.count-1],p)<=0 {lower.removeLast()}
            lower.append(p)
        }
        var upper=[Pt]()
        for p in unique.reversed() {
            while upper.count>=2 && cross(upper[upper.count-2],upper[upper.count-1],p)<=0 {upper.removeLast()}
            upper.append(p)
        }
        return Array(lower.dropLast())+Array(upper.dropLast())
    }
    mutating func append(_ stroke:Stroke) {
        guard stroke.count>1,let a=stroke.first else {return}
        let prev=strokes.last?.last ?? .zero
        travel += prev.dist(a)
        for i in 1..<stroke.count { ink += stroke[i-1].dist(stroke[i]) }
        strokes.append(stroke)
    }
}
struct LayoutResult {
    var pages:[PagePlan] = [.init()]
    var issue:String?
    var missingList:String {
        var seen=Set<Character>()
        return String(pages.flatMap(\.missing).map(\.char).filter{seen.insert($0).inserted})
    }
}

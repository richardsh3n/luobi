import Foundation
import CoreGraphics

enum FieldKind:String,Codable,CaseIterable {
    case text="文字",table="数据表",plot="曲线图",formula="公式",drawing="线稿"
    var symbol:String {
        switch self {case .text:return "text.alignleft";case .table:return "tablecells";case .plot:return "chart.xyaxis.line";case .formula:return "function";case .drawing:return "scribble.variable"}
    }
}
enum SeriesStyle:String,Codable,CaseIterable {case line="折线",smooth="平滑曲线",scatter="散点"}
enum ReferenceType:String,Codable {case none,engine}
struct TableSpec:Codable,Equatable {
    var rows:Int=0
    var columns:Int=0
    var widths:[Double]=[]
    var labels:[String]=[]
    var rules=true
    var headings=true
}
struct GraphSpec:Codable,Equatable {
    var caption="实验曲线"
    var xlabel="x",ylabel="y"
    var lowerX:Double?,upperX:Double?,lowerY:Double?,upperY:Double?
    var style=SeriesStyle.smooth
    var showPoints=true
    var axes=true
    // Opt-in only. Old charts treat the zone as the full layout box, even
    // when the axes are hidden. Here the zone is the printed data rectangle.
    var printedAxes:Bool?
    var hasFixedRanges:Bool {
        guard let x0=lowerX,let x1=upperX,let y0=lowerY,let y1=upperY else{return false}
        return [x0,x1,y0,y1].allSatisfy{$0.isFinite && abs($0)<1e12} &&
               x1-x0>1e-10 && y1-y0>1e-10
    }
    var source:UUID?
    var xColumn=0,yColumn=1
    var ticksX=3,ticksY=3
}
struct Notebook:Codable,Equatable {
    var version=2
    var name="未命名报告"
    var pages=[Manuscript()]
    var sample=false
    var templateKey="plain"
    var preferred=0
    var custom=Personal()
    func checked()throws->Self {
        var book=self
        guard version==2, !pages.isEmpty,pages.count<=100,name.count<501,
              pages.reduce(0,{$0+$1.allText.utf8.count})<=1_000_000,
              pages.flatMap(\.zones).count<=1000 else {throw LuobiError("报告版本不兼容、为空或内容过大。")}
        var personalTest=Manuscript();personalTest.personal=custom;_=try personalTest.checked()
        var ids=Set<UUID>()
        for (j,p) in pages.enumerated() {
            book.pages[j]=try p.checked()
            for z in p.zones {
                guard ids.insert(z.id).inserted,z.name.count<200,z.text.utf8.count<250000 else{throw LuobiError("填写区名称或编号无效。")}
                if let t=z.table {
                    guard (0...100).contains(t.rows),(0...40).contains(t.columns),t.labels.count<=40,t.widths.count<=40,
                          t.widths.allSatisfy({$0.isFinite && $0>0 && $0<1000}) else{throw LuobiError("表格最多为 100 行、40 列。")}
                }
                if let g=z.graph {
                    guard (0...39).contains(g.xColumn),(0...39).contains(g.yColumn),(2...12).contains(g.ticksX),(2...12).contains(g.ticksY),
                          [g.lowerX,g.lowerY,g.upperX,g.upperY].compactMap({$0}).allSatisfy({abs($0)<1e12}),
                          [g.caption,g.xlabel,g.ylabel].allSatisfy({$0.count<=100}) else {throw LuobiError("曲线图的坐标或标签超出范围。")}
                }
                if let lines=z.paths {
                    guard lines.count<=4000,lines.reduce(0,{$0+$1.count})<=50000,
                          lines.allSatisfy({$0.count>=2 && $0.allSatisfy{(0...1).contains($0.x) && (0...1).contains($0.y)}}) else {throw LuobiError("线稿需要使用 0 到 1 之间的相对坐标，每条线至少含两点。")}
                }
            }
        }
        book.preferred=preferred.clamped(0,pages.count-1)
        return book
    }
    func resolved(_ i:Int)->Manuscript {
        var p=pages[i];p.personal=custom.merging(p.personal){_,b in b}
        for j in p.zones.indices {
            if let id=p.zones[j].graph?.source {
                if let table=pages.lazy.flatMap(\.zones).first(where:{$0.id==id && $0.kind == .table}) {
                    p.zones[j].text=table.text
                } else {p.zones[j].text="!missing_source!"}
            }
        }
        return p
    }
    func clearEntries()->Self {
        var d=self;d.sample=false;d.preferred=0
        d.name=d.name.replacingOccurrences(of:" · 示例",with:"")+" · 待填"
        for i in d.pages.indices {
            d.pages[i].text=""
            for j in d.pages[i].zones.indices {
                if d.pages[i].zones[j].kind != .drawing {d.pages[i].zones[j].text=""}
            }
        }
        return d
    }
    // Keep the paper, the alignment points, the handwriting and added text
    // boxes when clearing a demo. Never carry its artificial numeric ranges.
    func blankVersion()->Self {
        var b=clearEntries()
        for i in b.pages.indices {
            for j in b.pages[i].zones.indices {
                if b.pages[i].zones[j].kind == .plot && b.pages[i].zones[j].graph?.printedAxes != true {
                    b.pages[i].zones[j].graph?.lowerX=nil;b.pages[i].zones[j].graph?.upperX=nil
                    b.pages[i].zones[j].graph?.lowerY=nil;b.pages[i].zones[j].graph?.upperY=nil
                }
                if b.pages[i].zones[j].kind == .drawing {b.pages[i].zones[j].paths=nil}
            }
        }
        return b
    }
    static func plain(_ text:String="",name:String="未命名手稿")->Self {
        Notebook(name:name,pages:[.init(title:"正文",text:text)])
    }
    func save(to url:URL)throws {
        let data=try JSONEncoder().encode(checked())
        guard data.count<=125*1024*1024 else{throw LuobiError("报告文件过大，请压缩底图。")}
        try data.write(to:url,options:.atomic)
        if !custom.isEmpty || pages.contains(where:{ !$0.personal.isEmpty || $0.style.hand != nil }) {
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        }
    }
    static func read(_ url:URL)throws->Self {
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=125*1024*1024 else {throw LuobiError("报告文件过大。")}
        let doc=try JSONDecoder().decode(Self.self,from:Data(contentsOf:url)).checked()
        for p in doc.pages where p.background != nil {
            if PaperScan.from(p.background)==nil {throw LuobiError("「\(p.title)」底图无法读取，请检查原文件。")}
        }
        return doc
    }
}

enum LabData {
    // TSV, CSV and Markdown tables. Preserve signs, trailing zeros, and empty cells.
    static func parse(_ input:String)->[[String]] {
        let rows=input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").components(separatedBy:"\n")
        var result=[[String]]()
        for raw in rows {
            var line=raw.trimmingCharacters(in:CharacterSet(charactersIn:" \u{feff}"))
            if line.isEmpty {if !result.isEmpty{result.append([])};continue}
            var cells=[String]()
            if line.contains("\t") {cells=line.components(separatedBy:"\t")}
            else if line.contains("|") {
                if line.hasPrefix("|"){line.removeFirst()};if line.hasSuffix("|"){line.removeLast()}
                cells=line.components(separatedBy:"|")
            } else if line.contains(",") || line.contains("，") {
                var cell="",quotes=false
                for c in line {
                    if c=="\"" {quotes.toggle()}
                    else if (c=="," || c=="，") && !quotes {cells.append(cell);cell=""}
                    else {cell.append(c)}
                }
                cells.append(cell)
            } else {cells=line.split(whereSeparator:{$0.isWhitespace}).map(String.init)}
            cells=cells.map{$0.trimmingCharacters(in:.whitespaces)}
            if cells.allSatisfy({$0.contains("-") && $0.allSatisfy{"- :".contains($0)}}){continue}
            result.append(cells)
        }
        while !result.isEmpty && result.last?.isEmpty==true {result.removeLast()}
        return result
    }
    static func serialize(_ data:[[String]])->String {data.map{$0.joined(separator:"\t")}.joined(separator:"\n")}
    static func points(_ input:String,_ graph:GraphSpec)throws->[Pt] {
        if input=="!missing_source!" {throw LuobiError("找不到关联表格。")}
        var xy=[Pt]()
        for (i,row) in parse(input).enumerated() {
            if row.isEmpty {continue}
            let a=row.indices.contains(graph.xColumn) ? row[graph.xColumn]:""
            let b=row.indices.contains(graph.yColumn) ? row[graph.yColumn]:""
            if a.isEmpty && b.isEmpty {continue}
            func number(_ s:String)->Double?{Double(s.replacingOccurrences(of:"−",with:"-"))}
            if i==0 && number(a)==nil && number(b)==nil && !a.isEmpty && !b.isEmpty &&
               a.contains(where:{$0.isLetter}) && b.contains(where:{$0.isLetter}) {continue}
            guard let x=number(a),let y=number(b),x.isFinite,y.isFinite,abs(x)<1e12,abs(y)<1e12
            else {throw LuobiError("第 \(i+1) 行的 X 或 Y 不是有效数值。")}
            xy.append(Pt(x,y))
        }
        if xy.isEmpty {return []}
        if xy.count>500 {throw LuobiError("曲线最多 500 个数据点。")}
        xy.sort{$0.x<$1.x}
        if graph.style != .scatter && xy.count<2 {throw LuobiError("至少需两个测点。")}
        if graph.style != .scatter && Set(xy.map(\.x)).count != xy.count {throw LuobiError("X 值重复，请核对测点或改用散点图。")}
        return xy
    }
    static func limits(_ data:[Double],low:Double?,high:Double?,ticks:Int)throws->ClosedRange<Double> {
        guard let l=data.min(),let h=data.max() else {throw LuobiError("没有测点。")}
        let diff=h-l
        let spread=diff>1e-10 ? diff*1.04 : max(1,abs(h)*0.10)
        let step=spread/Double(max(1,ticks-1)),p=pow(10.0,floor(log10(step)))
        let unit=([1,1.5,2,2.5,3,4,5,6,8,10].first(where:{$0>=step/p}) ?? 10)*p
        let autoMin=floor((l-(diff>0 ? 0:spread/2))/unit)*unit
        let autoMax=ceil((h+(diff>0 ? 0:spread/2))/unit)*unit
        let a=low ?? autoMin,b=high ?? autoMax
        guard b-a>1e-10, a<=l+1e-10,b>=h-1e-10 else {throw LuobiError("坐标轴范围未包含所有测点。")}
        return a...b
    }
    // Monotone piecewise cubic Hermite interpolation. Passes through each point;
    // flat or sign-changing sequences receive a zero tangent at the extremum.
    static func curve(_ p:[Pt])->[Pt] {
        guard p.count>2 else{return p}
        let widths=zip(p,p.dropFirst()).map{$0.1.x-$0.0.x}
        guard widths.allSatisfy({$0>0.000001}) else{return p}
        let slopes=widths.indices.map{(p[$0+1].y-p[$0].y)/widths[$0]}
        var tangent=[slopes[0]]
        for i in 1..<slopes.count {
            let a=slopes[i-1],b=slopes[i]
            let u=2*widths[i]+widths[i-1],v=widths[i]+2*widths[i-1]
            tangent.append(a*b>0 ? (u+v)/(u/a+v/b):0)
        }
        tangent.append(slopes.last!)
        var out=[p[0]]
        for i in widths.indices {
            let a=p[i],b=p[i+1],w=widths[i]
            let n=Int(ceil(a.dist(b)/0.5)).clamped(3,120)
            var seg=[a]
            for j in 1..<n {
                let t=Double(j)/Double(n),u=1-t
                let y=a.y+(b.y-a.y)*t*t*(3-2*t)+w*t*u*(u*tangent[i]-t*tangent[i+1])
                seg.append(Pt(a.x+t*w,y))
            }
            seg.append(b)
            out.append(contentsOf:reduceStroke(seg,tolerance:0.024).dropFirst())
        }
        return out
    }
}

import Foundation

// Every authored element, including labels and table numbers, ends up in
// the same list of single-pen strokes used by the canvas, PDF, SVG and sender.
struct FieldRenderer {
    let doc:Manuscript
    var page=PagePlan()
    var serial=0
    private var points=0
    private var variants=[Character:Int]()
    init(_ doc:Manuscript){self.doc=doc}
    mutating func render(cancelled:()->Bool)->LayoutResult {
        var occupied=[Zone]()
        for z in doc.zones where z.enabled {
            if cancelled(){return .init()}
            let start=page.strokes.count
            do {
                guard z.area.x>=0,z.area.y>=0,z.area.w>=3,z.area.h>=3,z.area.right<=doc.style.width+0.001,z.area.bottom<=doc.style.height+0.001 else{throw LuobiError("超出纸张边界。")}
                var style=doc.style
                if let size=z.size {style.size=size.clamped(2.5,22)}
                if let gap=z.pitch {style.pitch=gap.clamped(style.size,40)}
                style.indent=0
                switch z.kind {
                case .text:try paragraph(z,style)
                case .table:try table(z,style)
                case .plot:try graph(z,style)
                case .formula:style.variation=min(style.variation,0.42);try formula(z,style)
                case .drawing:
                    for line in z.paths ?? [] {
                        let a=z.area
                        try append(line.map{Pt(a.x+$0.x*a.w,a.y+$0.y*a.h)})
                    }
                }
                if page.strokes.count>start {
                    for other in occupied {
                        let r=z.area.rect.intersection(other.area.rect)
                        if !r.isNull && r.width>0.18 && r.height>0.18 {throw LuobiError("与「\(other.name)」重叠。")}
                    }
                    occupied.append(z)
                }
            }catch {page.warnings.append("「\(z.name)」"+error.localizedDescription)}
            if points>2_000_000 {return .init(issue:"本页内容过多，请分成多页。")}
            page.ranges[z.id] = start..<page.strokes.count
        }
        return .init(pages:[page])
    }
    mutating func append(_ line:Stroke)throws {
        guard line.count>=2 else{return}
        points+=line.count
        guard points<=2_000_000 else{throw LuobiError("内容过多。")}
        guard line.allSatisfy({doc.style.sheet.contains($0)}) else{throw LuobiError("轨迹超出纸面。")}
        page.append(line)
    }
    mutating func glyph(_ c:Character,_ at:Pt,_ width:Double,_ sz:Double,_ a:Area,_ f:Format)throws {
        guard !c.isWhitespace else{return}
        let s=GlyphSlot(char:c,at:at,width:width,size:sz,index:serial,box:a)
        page.slots.append(s);serial+=1
        let index=variants[c,default:0];variants[c]=index+1
        guard let shape=renderSlot(s,style:f,personal:doc.personal,variantIndex:index) else{page.missing.append(s);return}
        for l in shape {try append(l)}
    }
    mutating func label(_ text:String,in box:Area,size:Double,_ f:Format,align:Double=0.5)throws {
        if text.isEmpty {return}
        let chars=Array(text)
        let units=chars.reduce(0.0){$0+relativeWidth($1)}+Double(max(0,chars.count-1))*0.045
        let sz=min(size,box.h,box.w/max(units,0.1))
        guard sz>=1.7 && box.x>=0 && box.y>=0 && box.right<=f.width+0.001 && box.bottom<=f.height+0.001 else{throw LuobiError("数字或标签太长，请放大区域、缩短标签。")}
        var sf=f;sf.variation=min(0.42,f.variation)
        var x=box.x+(box.w-units*sz)*align
        for c in chars {
            let w=relativeWidth(c)*sz
            try glyph(c,Pt(x,box.y+(box.h-sz)/2),w,sz,box,sf)
            x+=w+sz*0.045
        }
    }
    mutating func paragraph(_ z:Zone,_ f:Format)throws {
        if z.text.isEmpty {return}
        var s=f
        if z.fit {
            guard let fitted=Typesetter.fit(z.text,z.area,f) else{throw LuobiError("文字放不下，请扩大区域或删减内容。")}
            s=fitted
        }
        let a=z.area
        let wrap=Typesetter.wrap(z.text,width:a.w,size:s.size,gap:s.gap,indent:0,rhythm:s.penRhythm == true)
        let h=Double(wrap.rows.count-1)*s.pitch+s.size
        guard !wrap.tooWide,h<=a.h+0.001 else{throw LuobiError("文字超出区域，可开启自动缩小。")}
        page.fitSizes[z.id]=s.size
        var y=a.y+(z.center ? (a.h-h)/2 : min((a.h-h)/2,0.4))
        for row in wrap.rows {
            var x=a.x+row.start+(z.center ? (a.w-row.total)/2:0)
            for c in row.chars {
                let w=proseWidth(c,s.penRhythm == true)*s.size
                try glyph(c,Pt(x,y),w,s.size,a,s)
                x+=w+s.gap
            }
            y+=s.pitch
        }
    }
    mutating func table(_ z:Zone,_ f:Format)throws {
        let a=z.area
        var table=z.table ?? .init()
        // In the original preprinted forms, column names and grid lines
        // are on the stock, even if an old project has stale table options.
        if doc.template == .engine && !table.widths.isEmpty {
            table.rules=false;table.headings=false
        }
        var cells=LabData.parse(z.text)
        if table.headings && !table.labels.isEmpty {cells.insert(table.labels,at:0)}
        let n=table.rows==0 ? cells.count:table.rows
        let count=cells.map(\.count).max() ?? 0
        let m=table.columns==0 ? count:table.columns
        if n==0 || m==0 {return}
        guard n<=100,m<=40, n>=cells.count,m>=count else{throw LuobiError("数据行列多于表格，所有内容均已保留，请核对列数。")}
        let widths=table.widths.count==m ? table.widths:Array(repeating:1.0,count:m)
        let total=widths.reduce(0,+)
        guard total>0 && widths.allSatisfy({$0>0 && $0.isFinite}) else{throw LuobiError("列宽异常。")}
        let step=a.h/Double(n)
        var columns=[a.x]
        for t in widths {columns.append(columns.last!+a.w*t/total)}
        if table.rules {
            for i in 0...n {
                let y=a.y+Double(i)*step
                let line=[Pt(a.x,y),Pt(a.right,y)]
                try append(i%2==0 ? line:line.reversed())
            }
            for (i,x) in columns.enumerated() {
                let line=[Pt(x,a.y),Pt(x,a.bottom)]
                try append(i%2==0 ? line:line.reversed())
            }
        }
        if cells.isEmpty{return}
        for (r,row) in cells.enumerated() {
            for (c,cell) in row.enumerated() where !cell.isEmpty {
                let b=Area(x:columns[c]+0.75,y:a.y+Double(r)*step+0.55,w:columns[c+1]-columns[c]-1.5,h:step-1.1)
                try label(cell,in:b,size:min(f.size,step*0.64),f)
            }
        }
    }
    mutating func graph(_ z:Zone,_ f:Format)throws {
        let a=z.area,g=z.graph ?? .init()
        let points=try LabData.points(z.text,g)
        if points.isEmpty{return}
        if g.printedAxes == true {
            // Do not reserve space for titles or for the old box margins.
            // The user has located the actual data rectangle on the paper.
            for line in try PrintedPlot.ink(points,in:a,graph:g) {try append(line)}
            return
        }
        let xs=try LabData.limits(points.map(\.x),low:g.lowerX,high:g.upperX,ticks:g.ticksX)
        let ys=try LabData.limits(points.map(\.y),low:g.lowerY,high:g.upperY,ticks:g.ticksY)
        guard a.w>=32,a.h>=24 else{throw LuobiError("图框太小，至少需要 32 × 24 mm。")}
        let heading=(g.caption.isEmpty && g.ylabel.isEmpty) ? 1.0:min(6.0,a.h*0.17)
        let foot=g.axes ? (g.xlabel.isEmpty ? 5.4:10.0):0.75
        let left=g.axes ? min(a.w*0.21,13):0.9
        let area=Area(x:a.x+left,y:a.y+heading+1,w:a.w-left-(g.axes ? 4.8:1),h:a.h-heading-foot-1.3)
        guard area.h>=7 && area.w>10 else{throw LuobiError("图框过小，坐标轴没有足够空间。")}
        func xy(_ p:Pt)->Pt {
            Pt(area.x+area.w*(p.x-xs.lowerBound)/(xs.upperBound-xs.lowerBound),
               area.bottom-area.h*(p.y-ys.lowerBound)/(ys.upperBound-ys.lowerBound))
        }
        func number(_ v:Double)->String {
            if abs(v)<1e-11{return "0"}
            if abs(v)>=1000000 || abs(v)<0.0001 {return String(format:"%.2g",locale:Locale(identifier:"en_US_POSIX"),v)}
            return String(format:"%.5g",locale:Locale(identifier:"en_US_POSIX"),v)
        }
        let title=[g.caption,g.ylabel].filter{!$0.isEmpty}.joined(separator:"  ")
        try label(title,in:Area(x:a.x,y:a.y,w:a.w,h:heading),size:min(4.3,f.size),f)
        if g.axes {
            try append([Pt(area.x,area.y),Pt(area.x,area.bottom),Pt(area.right,area.bottom)])
            for i in 0..<g.ticksY {
                let t=Double(i)/Double(g.ticksY-1),y=area.bottom-t*area.h
                let v=ys.lowerBound+t*(ys.upperBound-ys.lowerBound)
                try append([Pt(area.x,y),Pt(area.x+1.35,y)])
                try label(number(v),in:Area(x:a.x,y:max(a.y,y-1.8),w:left-1.3,h:3.6),size:3.1,f,align:1)
            }
            let width=min(9.3,area.w/Double(g.ticksX-1)-0.45)
            for i in 0..<g.ticksX {
                let t=Double(i)/Double(g.ticksX-1),x=area.x+t*area.w
                let v=xs.lowerBound+t*(xs.upperBound-xs.lowerBound)
                try append([Pt(x,area.bottom),Pt(x,area.bottom-1.4)])
                try label(number(v),in:Area(x:x-width/2,y:area.bottom+0.72,w:width,h:3.8),size:2.95,f)
            }
            try label(g.xlabel,in:Area(x:area.x,y:a.bottom-4.4,w:area.w,h:4.0),size:3.2,f)
        }
        let positions=points.map(xy)
        if g.style != .scatter {try append(g.style == .smooth ? LabData.curve(positions):positions)}
        if g.showPoints || g.style == .scatter {
            for q in positions {
                let r=min(0.88,max(0.56,f.nib*1.75))
                var ring=Stroke()
                for j in 0...14 {
                    let theta=Double(j)*Double.pi/7
                    ring.append(q+Pt(cos(theta)*r,sin(theta)*r))
                }
                try append(ring)
            }
        }
    }
    mutating func formula(_ z:Zone,_ f:Format)throws {
        if z.text.isEmpty {return}
        var str=z.text
        let conversions=["\\cdot":"·","\\times":"×","\\div":"÷","\\pm":"±","\\pi":"π","\\theta":"θ","\\alpha":"α","\\beta":"β","\\Delta":"Δ","\\mu":"μ","\\leq":"≤","\\geq":"≥","\\omega":"ω","\\sum":"Σ","\\sigma":"σ","\\sqrt":"√"]
        for (from,to) in conversions {str=str.replacingOccurrences(of:from,with:to)}
        for (i,c) in "⁰¹²³⁴⁵⁶⁷⁸⁹".enumerated() {str=str.replacingOccurrences(of:"^\(i)",with:String(c))}
        for (i,c) in "₀₁₂₃₄₅₆₇₈₉".enumerated() {str=str.replacingOccurrences(of:"_\(i)",with:String(c))}
        let a=z.area
        if let exp=try? NSRegularExpression(pattern:#"^(.*?)\\frac\{([^{}]+)\}\{([^{}]+)\}(.*?)$"#),
           let match=exp.firstMatch(in:str,range:NSRange(str.startIndex...,in:str)) {
            func part(_ i:Int)->String {String(str[Range(match.range(at:i),in:str)!])}
            let parts=[part(1),part(2),part(3),part(4)]
            let widths=parts.map{$0.reduce(0.0){$0+relativeWidth($1)+0.045}}
            let frac=max(widths[1],widths[2])+0.8
            let sz=min(f.size,a.h/2.45,a.w/(widths[0]+widths[3]+frac+0.6))
            let left=a.x+widths[0]*sz+0.3*sz,mid=a.y+a.h/2
            try label(parts[0],in:.init(x:a.x,y:a.y,w:widths[0]*sz,h:a.h),size:sz,f)
            try label(parts[1],in:.init(x:left,y:mid-sz*1.16,w:frac*sz,h:sz),size:sz,f)
            try append([Pt(left,mid),Pt(left+frac*sz,mid)])
            try label(parts[2],in:.init(x:left,y:mid+sz*0.16,w:frac*sz,h:sz),size:sz,f)
            try label(parts[3],in:.init(x:left+(frac+0.3)*sz,y:a.y,w:widths[3]*sz,h:a.h),size:sz,f)
        } else {
            if str.contains("\\") {throw LuobiError("暂不支持该公式命令，请用 Unicode 数学符号或单个分式。")}
            try label(str,in:a,size:f.size,f,align:z.center ? 0.5:0)
        }
    }
}

// Ink for a plot whose scale and labels already exist on the page. Keep
// this branch independent from automatic chart layout and from the device.
enum PrintedPlot {
    private static let radius=1.0
    private static let eps=1e-8

    static func ink(_ data:[Pt],in box:Area,graph g:GraphSpec)throws->Glyph {
        guard !data.isEmpty else{return []}
        guard g.hasFixedRanges,let x0=g.lowerX,let x1=g.upperX,
              let y0=g.lowerY,let y1=g.upperY else {
            throw LuobiError("请按原纸填写 X、Y 的最小值与最大值，最大值须大于最小值。")
        }
        guard box.w>=3,box.h>=3,data.allSatisfy({(x0...x1).contains($0.x) && (y0...y1).contains($0.y)}) else {
            throw LuobiError("测点超出原纸刻度，请核对 X、Y 范围和原始数据。")
        }
        let pts=data.map { p in
            Pt(box.x+box.w*((p.x-x0)/(x1-x0)),box.bottom-box.h*((p.y-y0)/(y1-y0)))
        }
        let markers=g.showPoints || g.style == .scatter
        var ink=Glyph()
        if g.style != .scatter {
            let line=g.style == .smooth ? LabData.curve(pts):pts
            if markers {
                ink=bridges(line,centers:pts)
                guard !ink.isEmpty else {
                    throw LuobiError("测点圆遮住了整条曲线。请取消「标出实测点」或放大图框。")
                }
            } else {ink.append(line)}
        }
        if markers {
            var seen=Set<Pt>()
            for p in pts where seen.insert(p).inserted {
                ink.append(contentsOf:circle(p,in:box))
            }
        }
        guard ink.allSatisfy({line in line.count>1 && line.allSatisfy{box.contains($0,slop:eps)}}) else {
            throw LuobiError("曲线超出原纸坐标框，请核对数据。")
        }
        return ink
    }

    // The interpolated path is monotone in x. Remove the union of the
    // interiors of the measurement circles, so the pen leaves them hollow.
    private static func bridges(_ line:Stroke,centers:[Pt])->Glyph {
        var out=Glyph(),run=Stroke(),first=0
        func finish() {
            if run.count>1 {out.append(run)}
            run=[]
        }
        func add(_ a:Pt,_ b:Pt) {
            guard a.dist(b)>eps else{return}
            if let p=run.last,p.dist(a)>eps {finish()}
            if run.isEmpty {run.append(a)}
            run.append(b)
        }
        for (a,b) in zip(line,line.dropFirst()) {
            let length=b.dist(a)
            if length<=eps {continue}
            let unit=(b-a)*(1/length)
            while first<centers.count && centers[first].x<a.x-radius {first+=1}
            var i=first,gaps=[(Double,Double)]()
            while i<centers.count && centers[i].x<=b.x+radius {
                let v=centers[i]-a
                i+=1
                let perp=unit.x*v.y-unit.y*v.x
                let square=radius*radius-perp*perp
                if square<=0 {continue}
                let t=unit.x*v.x+unit.y*v.y,h=sqrt(square)
                let start=max(0,t-h),end=min(length,t+h)
                if end>start+eps {gaps.append((start,end))}
            }
            var reached=0.0
            for (lo,hi) in gaps.sorted(by:{$0.0<$1.0}) {
                if lo>reached+eps {add(a+unit*reached,a+unit*lo)}
                reached=max(reached,hi)
            }
            if reached<length-eps {add(a+unit*reached,b)}
        }
        finish()
        return out
    }

    // Insert exact intersections before discarding any portion outside the
    // printed frame. Never close a clipped marker by drawing a chord.
    private static func circle(_ center:Pt,in b:Area)->Glyph {
        let tau=2*Double.pi
        var angles=(0..<24).map{Double($0)*tau/24}
        for x in [b.x,b.right] {
            let q=(x-center.x)/radius
            if abs(q)<1 {let a=acos(q);angles += [a,tau-a]}
        }
        for y in [b.y,b.bottom] {
            let q=(y-center.y)/radius
            if abs(q)<1 {let a=asin(q);angles += [a<0 ? a+tau:a,Double.pi-a]}
        }
        var points=Stroke()
        for angle in angles.sorted() {
            let p=center+Pt(cos(angle),sin(angle))*radius
            if let prev=points.last,prev.dist(p)<eps {continue}
            points.append(p)
        }
        guard let start=points.first else{return []}
        if let p=points.last,p.dist(start)<eps {points.removeLast()}
        if let i=points.firstIndex(where:{!b.contains($0,slop:eps)}) {
            var runs=Glyph(),run=Stroke()
            for n in 1...points.count {
                let p=points[(i+n)%points.count]
                if b.contains(p,slop:eps){run.append(p)}
                else if !run.isEmpty {if run.count>1 {runs.append(run)};run=[]}
            }
            return runs
        }
        return [points+[start]]
    }
}

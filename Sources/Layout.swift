import Foundation

enum Typesetter {
    private static let closing=Set("，。！？、：；”’）」』》】〉〕％,.!?:;)]}%")
    private static let opening=Set("“‘（「『《【〈〔([{")
    static func text(_ input:String)->String {
        input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .replacingOccurrences(of:"\t",with:"    ").replacingOccurrences(of:"\u{00A0}",with:" ")
            .replacingOccurrences(of:"\u{200B}",with:"").replacingOccurrences(of:"\u{feff}",with:"")
    }
    static func cleanPDF(_ string:String)->String {
        let rows=text(string).components(separatedBy:"\n")
        var out="",previous=""
        for item in rows {
            let line=item.trimmingCharacters(in:.whitespaces)
            defer { previous=line }
            if !out.isEmpty {
                let end=previous.last ?? "\n"
                if line.isEmpty || previous.count<12 || "。！？；：.!?:;”".contains(end) || item.hasPrefix("　") || item.hasPrefix("  ") {
                    out.append("\n")
                } else if end.isASCII,line.first?.isASCII==true && !end.isWhitespace {
                    if end=="-" {out.removeLast()} else {out.append(" ")}
                }
            }
            out+=line
        }
        return out
    }
    private static let measured=try! NSRegularExpression(pattern:#"[+\-−]?[0-9]+(?:\.[0-9]+)?(?:[ ]*±[ ]*[0-9]+(?:\.[0-9]+)?)?[ ]*(?:r/min|km/h|N·m|kg/h|g/kWh|mL|ml|kW|kPa|MPa|m/s[²2]?|mm|cm|°C|℃|%|％|N|V|A|s|m)(?![A-Za-z])"#)
    struct Wrap { var rows=[Row]();var tooWide=false }
    struct Row {
        let chars:[Character]
        let start:Double
        let total:Double
    }
    static func wrap(_ str:String,width:Double,size:Double,gap:Double,indent:Int,rhythm:Bool=false)->Wrap {
        var result=Wrap()
        let paras=text(str).components(separatedBy:"\n")
        for para in paras {
            let chars=Array(para)
            if chars.isEmpty {result.rows.append(Row(chars:[],start:0,total:0));continue}
            let widths=chars.map{ proseWidth($0,rhythm)*size }
            // Keep "2000 ± 50 r/min" and "80 ± 5 ℃" together when a full
            // measurement fits the next line. Positions are grapheme indices.
            var inside=[Int:Int]()
            if rhythm && chars.contains(where:{$0.isNumber}) {
                var offsets=[String.Index:Int]()
                for (i,k) in para.indices.enumerated(){offsets[k]=i}
                offsets[para.endIndex]=chars.count
                for m in measured.matches(in:para,range:NSRange(para.startIndex...,in:para)){
                    guard let q=Range(m.range,in:para),let a=offsets[q.lowerBound],let b=offsets[q.upperBound],b>a+1 else {continue}
                    let span=widths[a..<b].reduce(0,+)+Double(b-a-1)*gap
                    if span<=width+1e-7 {for t in (a+1)..<b{inside[t]=a}}
                }
            }
            // In handwritten numbered notes, align continuation lines with
            // the first word rather than with the numeral in the margin.
            let marker=chars.prefix(2).prefix(while:{$0.isNumber}).count
            let numbered=rhythm && marker>0 && chars.count>marker && "、.)）".contains(chars[marker])
            let inset=numbered && width>size*12 ? widths.prefix(marker+1).reduce(0,+)+gap*Double(marker+1):0.0
            var cursor=0
            while cursor<chars.count {
                let padding = cursor==0 && !chars[cursor].isWhitespace && width>=size*Double(indent+1)+Double(indent)*gap ? Double(indent)*(size+gap) : (cursor>0 ? inset:0.0)
                var end=cursor,x=padding
                while end<chars.count {
                    let extra=widths[end]+(end>cursor ? gap:0)
                    if x+extra>width+1e-7 {break}
                    x+=extra;end+=1
                }
                if end==cursor {end+=1;result.tooWide=true}
                if end<chars.count {
                    if chars[end].isASCII && (chars[end].isLetter || chars[end].isNumber) {
                        var wordStart=end
                        while wordStart>cursor && chars[wordStart-1].isASCII && (chars[wordStart-1].isLetter || chars[wordStart-1].isNumber) {wordStart-=1}
                        if wordStart>cursor && wordStart<end {end=wordStart}
                    }
                    while end>cursor+1 {
                        if let start=inside[end],start>cursor {end=start}
                        else if opening.contains(chars[end-1]) || closing.contains(chars[end]) {end-=1}
                        else {break}
                    }
                    // Move a short final fragment to the last good clause
                    // boundary if the next line has room. O(n) for long text.
                    if rhythm && end-cursor>=8 && chars.count-end<end-cursor {
                        var rest=inset+widths[end...].reduce(0,+)+Double(chars.count-end-1)*gap
                        if rest<width*0.975 {
                            let minEnd=cursor+Int(ceil(Double(end-cursor)*0.58))
                            for v in stride(from:end-1,through:minEnd,by:-1) {
                                rest+=widths[v]+gap
                                if rest>width {break}
                                if "，。；！？：、".contains(chars[v-1]) && !closing.contains(chars[v]) && inside[v]==nil {end=v;break}
                            }
                        }
                    }
                }
                let total=padding+widths[cursor..<end].reduce(0,+)+Double(end-cursor-1)*gap
                result.rows.append(.init(chars:Array(chars[cursor..<end]),start:padding,total:total))
                cursor=end
                while cursor<chars.count && chars[cursor]==" " {cursor+=1}
            }
        }
        while result.rows.count>1 && result.rows.last?.chars.isEmpty==true {result.rows.removeLast()}
        return result
    }
    static func capacity(_ h:Double,_ size:Double,_ pitch:Double)-> Int {
        h+1e-6 >= size ? Int(floor((h-size+0.000001)/pitch))+1:0
    }
    static func fit(_ str:String,_ box:Area,_ f:Format, expand:Bool=false,keepPitch:Bool=false)->Format? {
        if str.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return f}
        let ratio=f.pitch/f.size
        let lower=25
        var lo=lower,hi=Int((min(expand ? min(12,f.size*1.65):f.size,min(box.w,box.h))*10).rounded(.down))
        var best:Format?
        while lo<=hi {
            let mid=(lo+hi)/2,point=Double(mid)/10
            var v=f
            v.size=point
            v.pitch=keepPitch ? max(point,f.pitch) : (max(point+0.4,point*ratio)*10).rounded()/10
            v.gap=min(f.gap,point*0.15)
            let w=wrap(str,width:box.w,size:point,gap:v.gap,indent:f.indent,rhythm:f.penRhythm == true)
            if !w.tooWide && w.rows.count<=capacity(box.h,point,v.pitch) {
                best=v;lo=mid+1
            } else {hi=mid-1}
        }
        return best
    }
    static func make(_ doc:Manuscript, cancelled:()->Bool={false}) -> LayoutResult {
        var result=LayoutResult(), serial=0
        if doc.allText.count>50000 {
            return .init(issue:"每份手稿最多 50,000 字，请分段导入。")
        }
        if !doc.zones.isEmpty {
            var renderer=FieldRenderer(doc)
            return renderer.render(cancelled:cancelled)
        }
        let f=doc.style
        func compose(_ input:String,_ name:String,_ region:Area,_ active:Format,_ fixed:Bool,_ center:Bool) {
            if input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return}
            let wrapped=wrap(input,width:region.w,size:active.size,gap:active.gap,indent:fixed ? 0 : active.indent,rhythm:active.penRhythm == true)
            let n=capacity(region.h,active.size,active.pitch)
            if n<1 || wrapped.tooWide || (fixed && wrapped.rows.count>n) {
                result.pages[0].warnings.append("「\(name)」放不下，请放大区域或缩小字高。")
            }
            guard n>0 else{return}
            let lines=wrapped.rows
            let extra = min(max(0,(active.pitch-active.size)*0.56),max(0,region.h-Double(n-1)*active.pitch-active.size))
            let vAlign = fixed && center ? max(0,(region.h-Double(lines.count-1)*active.pitch-active.size)/2) : extra
            for (i,row) in lines.enumerated() {
                if fixed && i>=n {break}
                let sheet=i/n
                if sheet>=500 {result.issue="页数超过 500 页，请先分段。";return}
                if sheet>=result.pages.count {result.pages.append(.init())}
                var x=region.x+row.start+(center ? max(0,(region.w-row.total)/2):0)
                let y=region.y+Double(i%n)*active.pitch+vAlign
                for char in row.chars {
                    let width=active.size*proseWidth(char,active.penRhythm == true)
                    if !char.isWhitespace {
                        let slot=GlyphSlot(char:char,at:Pt(x,y),width:width,size:active.size,index:serial,box:region)
                        result.pages[sheet].slots.append(slot)
                        serial+=1
                    }
                    x+=width+active.gap
                }
            }
        }
        compose(doc.text,"正文",f.body,f,false,false)
        var totalPoints=0,variants=[Character:Int]()
        for i in result.pages.indices {
            for slot in result.pages[i].slots {
                if slot.index%32==0 && cancelled() {return .init()}
                let index=variants[slot.char,default:0];variants[slot.char]=index+1
                if let glyph=renderSlot(slot,style:f,personal:doc.personal,variantIndex:index) {
                    for line in glyph {
                        totalPoints+=line.count
                        if totalPoints>2_000_000 {return .init(issue:"笔画过多，请拆成较短的手稿。")}
                        result.pages[i].append(line)
                    }
                } else { result.pages[i].missing.append(slot) }
            }
        }
        return result
    }
}

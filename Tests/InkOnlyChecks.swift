import Foundation
import CoreGraphics
import ImageIO

private func require(_ ok:Bool,_ why:@autoclosure ()->String,file:String=#fileID,line:Int=#line) {
    guard ok else{print("FAIL \(file):\(line) \(why())");exit(1)}
}
private func pass(_ text:String) {print("PASS "+text)}
private func samePoints(_ parsed:Glyph,_ planned:Glyph,_ label:String) {
    require(parsed.count==planned.count,"\(label) unexpected number of strokes \(parsed.count) vs \(planned.count)")
    for (n,pair) in zip(parsed,planned).enumerated() {
        require(pair.0.count==pair.1.count,"\(label) point count differs at stroke \(n+1)")
        for (a,b) in zip(pair.0,pair.1) {
            require(abs(a.x-b.x)<0.00051 && abs(a.y-b.y)<0.00051,"\(label) changed point at stroke \(n+1)")
        }
    }
}

// Read the vector instructions from Quartz itself. A rendered image of a
// worksheet would look convincing but must never pass as an ink-only PDF.
private final class PDFInk {
    var paths=Glyph(),images=0,painted=0
    var unexpected=false
    static func state(_ ptr:UnsafeMutableRawPointer?) -> PDFInk {
        Unmanaged<PDFInk>.fromOpaque(ptr!).takeUnretainedValue()
    }
    static func point(_ scan:CGPDFScannerRef)->Pt {
        var x:CGPDFReal=0,y:CGPDFReal=0
        require(CGPDFScannerPopNumber(scan,&y) && CGPDFScannerPopNumber(scan,&x),"invalid PDF vector coordinate")
        return Pt(x,y)
    }
    static func read(_ bytes:Data)throws->PDFInk {
        guard let provider=CGDataProvider(data:bytes as CFData),let file=CGPDFDocument(provider),file.numberOfPages==1,
              let page=file.page(at:1),let table=CGPDFOperatorTableCreate() else {throw LuobiError("Expected a single-page PDF")}
        let box=page.getBoxRect(.mediaBox)
        require(abs(box.width*25.4/72-210)<0.02 && abs(box.height*25.4/72-297)<0.02,"PDF must be A4")
        let result=PDFInk()
        CGPDFOperatorTableSetCallback(table,"m"){scan,pointer in
            PDFInk.state(pointer).paths.append([PDFInk.point(scan)])
        }
        CGPDFOperatorTableSetCallback(table,"l"){scan,pointer in
            let out=PDFInk.state(pointer)
            guard !out.paths.isEmpty else{out.unexpected=true;return}
            out.paths[out.paths.count-1].append(PDFInk.point(scan))
        }
        CGPDFOperatorTableSetCallback(table,"Do"){_,p in PDFInk.state(p).images+=1}
        CGPDFOperatorTableSetCallback(table,"S"){_,p in
            let out=PDFInk.state(p);out.painted=out.paths.count
        }
        // Quartz exposes the inline-image delimiters, not its data separator.
        for op in ["BI","EI","BT","Tj","TJ","'","\"","re","c","v","y","f","F","f*","b","B","B*","b*","h","s","sh","n"] {
            CGPDFOperatorTableSetCallback(table,op){_,p in PDFInk.state(p).unexpected=true}
        }
        let contents=CGPDFContentStreamCreateWithPage(page)
        let scanner=CGPDFScannerCreate(contents,table,Unmanaged.passUnretained(result).toOpaque())
        defer {CGPDFScannerRelease(scanner);CGPDFContentStreamRelease(contents);CGPDFOperatorTableRelease(table)}
        require(CGPDFScannerScan(scanner),"PDF content stream unreadable")
        return result
    }
    static func verify(_ bytes:Data,_ plan:PagePlan,_ name:String)throws {
        let out=try read(bytes)
        require(out.images==0 && !out.unexpected && out.painted==out.paths.count,"\(name) has a background, text, fill or unexpected geometry")
        samePoints(out.paths,plan.strokes,name)
    }
}

private final class SVGInk:NSObject,XMLParserDelegate {
    var paths=Glyph()
    var containers=[String]()
    func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes a:[String:String]=[:]) {
        if name=="svg" {
            require(a["width"]=="210mm" && a["height"]=="297mm" && a["viewBox"]=="0 0 210 297","SVG must preserve physical paper coordinates")
        } else if name=="g" {
            require(a["fill"]=="none" && a["stroke"] != nil && a["transform"]==nil,"unexpected SVG ink group")
        } else if name=="path",let d=a["d"],d.first=="M",a.count==1 {
            let pairs=String(d.dropFirst()).components(separatedBy:" L")
            paths.append(pairs.map { part in
                let xy=part.split(separator:" ").compactMap{Double($0)}
                require(xy.count==2,"invalid SVG vertex")
                return Pt(xy[0],xy[1])
            })
        } else {require(false,"SVG contains a non-ink element \(name)")}
        if name != "path" {containers.append(name)}
    }
    static func verify(_ svg:String,_ plan:PagePlan) {
        let delegate=SVGInk(),parser=XMLParser(data:Data(svg.utf8))
        parser.shouldResolveExternalEntities=false;parser.delegate=delegate
        require(parser.parse() && delegate.containers==["svg","g"],"invalid SVG structure")
        samePoints(delegate.paths,plan.strokes,"SVG")
    }
}


// Decode the complete .write program using a fixed artificial machine frame.
// Every XY segment, lift, dwell, final-stroke marker and return is consumed.
// Nothing from this test can reach a serial transport.
private enum PenProgram {
    static let origin=XYZ(x:-202.375,y:-20.625,z:-2.125)
    static let envelope=MachineEnvelope(settings:[13:0,20:1,22:1,32:0,130:350,131:400,132:10])
    static let profiles:[MachineProfile]={
        var servo=MachineProfile.demo
        servo.mode = .servo;servo.servoUp=225;servo.servoDown=725
        return [.demo,servo]
    }()
    static func build(_ plan:PagePlan,_ p:MachineProfile,_ reg:PaperRegistration)throws->Program {
        try Motion.build(.write,plan:plan,p:p,origin:origin,reg:reg,envelope:envelope)
    }
    static func verify(_ job:Program,_ plan:PagePlan,_ p:MachineProfile,_ reg:PaperRegistration) {
        require(job.kind == .write && job.expect==origin,"write program with unexpected endpoint")
        require(job.finalStrokeAt.count==plan.strokes.count,"wrong number of lifted stroke ends")
        var index=0
        func line()->String {
            require(index<job.lines.count,"program ended prematurely")
            defer {index+=1}
            return job.lines[index]
        }
        func expect(_ value:String) {
            let actual=line()
            require(value==actual,"unexpected command at line \(index), expected \(value), got \(actual)")
        }
        func lift(_ raised:Bool) {
            if p.mode == .z {expect(raised ? "G53 G1 Z-2.125 F300":"G53 G1 Z-2.925 F300")}
            else {expect(raised ? "M3 S225":"M3 S725")}
            expect("G4 P0.065")
        }
        func xy(_ expected:Pt,raised:Bool) {
            let words=line().split(separator:" ")
            guard words.count==5,words[0]=="G53",words[1]=="G1",words[2].first=="X",words[3].first=="Y",
                  let x=Double(words[2].dropFirst()),let y=Double(words[3].dropFirst()),
                  words[4]==(raised ? "F3000":"F1800") else {require(false,"invalid XY/feed command at \(index)");return}
            let dx=expected.x-reg.refs.a.x,dy=expected.y-reg.refs.a.y
            let ex=origin.x+(dx*cos(reg.angle)-dy*sin(reg.angle))*reg.scale
            let ey=origin.y-(dx*sin(reg.angle)+dy*cos(reg.angle))*reg.scale
            require(abs(ex-x)<=0.000501 && abs(ey-y)<=0.000501,"unexpected XY endpoint at \(index)")
            if !raised {require(expected.y>reg.refs.a.y+10,"an ink segment touches the header")}
        }
        expect("G21 G90 G94")
        lift(true)
        for (n,stroke) in plan.strokes.enumerated() {
            require(stroke.count>1,"empty mark")
            xy(stroke[0],raised:true)
            lift(false)
            for pt in stroke.dropFirst() {xy(pt,raised:false)}
            lift(true)
            require(job.finalStrokeAt[n]==index,"stroke boundary \(n+1) is not after pen up")
        }
        xy(reg.refs.a,raised:true)
        expect("G4 P0.02")
        require(index==job.lines.count,"unexpected commands after raised return")
    }
}

@main private struct InkOnlyChecks {
    static func plan(_ page:Manuscript)throws->PagePlan {
        let result=Typesetter.make(page)
        guard result.issue==nil,result.pages.count==1,let p=result.pages.first,
              p.warnings.isEmpty,p.missing.isEmpty else{throw LuobiError("手稿缺字、分页或排版异常。")}
        return p
    }
    static func unprinted(_ page:Manuscript)->Manuscript {
        var out=page
        out.template = .none;out.templatePage=nil;out.background=nil;out.backgroundName=nil
        return out
    }
    static func alteredImage(_ doc:Manuscript)throws->Data {
        // Destructive sentinel on a generated test image only. Strong long
        // lines deliberately cross the first field so tracing would be obvious.
        var guides=PagePlan()
        guides.append([ReferencePair.engineHeader.a,ReferencePair.engineHeader.b])
        for y in stride(from:32.0,through:282.0,by:6) {guides.append([Pt(6,y),Pt(204,y)])}
        for x in stride(from:10.0,through:200.0,by:11) {guides.append([Pt(x,28),Pt(x,285)])}
        var sheet=unprinted(doc);sheet.style.nib=0.8
        return try PlotDrawing.preview(guides,page:sheet,maxEdge:1050,backdrop:false)
    }
    static func pixels(_ p:PagePlan,_ page:Manuscript,overlay:Bool)throws->Data {
        let png=try PlotDrawing.preview(p,page:page,maxEdge:1024,backdrop:overlay)
        guard let src=CGImageSourceCreateWithData(png as CFData,nil),
              let image=CGImageSourceCreateImageAtIndex(src,0,nil),let data=image.dataProvider?.data else{
            throw LuobiError("无法读取 PNG 预览。")
        }
        return data as Data
    }
    static func blank(_ doc:Manuscript)throws {
        let p=try plan(doc)
        require(p.strokes.isEmpty && p.slots.isEmpty && p.ink==0 && p.bounds==nil,"blank worksheet produced ink")
        let reg=PaperRegistration(refs:doc.defaultRef,size:doc.paperSize)
        for profile in PenProgram.profiles {
            require(profile.validation==nil,"invalid test lift settings")
            require((try? PenProgram.build(p,profile,reg))==nil,"blank page accepted by .write")
        }
        require((try? ManuscriptFiles.svg(p,format:doc.style))==nil,"blank SVG was accepted")
        require((try? PlotDrawing.pdf(Notebook(pages:[doc]),backdrop:false))==nil,"blank ink-only PDF was accepted")
    }
    static func sectionCheck(_ page:Manuscript,_ p:PagePlan)->[Zone] {
        // Restrict the particular first experiment worksheet to exactly its
        // intended printed answer areas. Check with the actual nib radius.
        let answer=Templates.engine(sample:false).pages[1].zones.suffix(3)
        let body=page.zones.filter{$0.enabled && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
        require(body.count==3 && page.zones.count==7,"expected exactly three filled answer boxes among seven")
        var cursor=0
        let chars=body.flatMap{$0.text.filter{!$0.isWhitespace}}
        require(p.slots.map(\.char)==Array(chars),"the glyph stream contains text beyond the three answers")
        for (z,expected) in zip(body,answer) {
            require(z.kind == .text && !z.isLegend && z.area==expected.area && z.name==expected.name,"unexpected answer field")
            guard let range=p.ranges[z.id] else{require(false,"no strokes for answer field");return []}
            require(range.lowerBound==cursor && !range.isEmpty && range.upperBound<=p.strokes.count,"unexpected strokes before an answer")
            let r=z.area,margin=page.style.nib/2-0.001
            for line in p.strokes[range] {
                require(line.count>=2,"malformed single-point mark")
                for point in line {
                    require(point.x>=r.x+margin && point.x<=r.right-margin && point.y>=r.y+margin && point.y<=r.bottom-margin,
                            "ink footprint outside the active field \(z.name)")
                }
                let xs=line.map(\.x)
                require(xs.max()!-xs.min()!<12,"unexpected horizontal rule in a text field")
            }
            cursor=range.upperBound
            print("  \(z.name) \(range.count) strokes")
        }
        require(cursor==p.strokes.count,"unassigned extra ink after last answer")
        require(p.bounds!.y>=108 && p.bounds!.bottom<=264,"pen-down outside answer area")
        return body
    }

    static func verify(_ doc:Manuscript,label:String,published:URL?=nil)throws {
        require(doc.template == .engine && doc.templatePage==1 && doc.paperSize==Pt(210,297) &&
                doc.defaultRef == .engineHeader,"requires the A4 first experiment worksheet and printed header anchor")
        guard let paper=PlotDrawing.background(doc) else {throw LuobiError("找不到实验底图。")}
        let ink=try plan(doc)
        require(ink.valid && !ink.strokes.isEmpty,"missing answer ink")
        print("CHECK \(label)")
        let fields=sectionCheck(doc,ink)
        let segmentCount=ink.strokes.reduce(0){$0+$1.count-1}
        let marks=PrintedOverlap.check(ink,paper:doc,background:paper)
        require(marks.isEmpty,"possible contact with a printed mark at \(marks.first?.x ?? -1),\(marks.first?.y ?? -1)")
        pass("\(label) \(ink.count) characters, \(ink.strokes.count) strokes, \(segmentCount) drawn segments, zero printed overlaps")

        let removed=unprinted(doc)
        var body=removed;body.zones=fields;body.title="";body.text=""
        var replacement=removed
        replacement.background=try alteredImage(doc)
        replacement.backgroundName="synthetic-grid.png"
        var ruled=doc;ruled.style.paper = .grid
        ruled.text="不可重复已印标题"
        ruled.title="这段标题不得落笔"
        ruled.zones.append(Zone(name:"禁用文字",text:"不得落笔",area:Area(x:18,y:40,w:150,h:12),enabled:false))
        ruled.zones.append(Zone(name:"禁用页眉",text:"",area:Area(x:24.469,y:19.177,w:161.036,h:4),kind:.drawing,
                               paths:[[Pt(0,0),Pt(1,0)]],enabled:false))
        let variants=[removed,replacement,body,ruled]
        let plans=try variants.map(plan)
        require(plans.allSatisfy{$0.strokes==ink.strokes},"a backdrop, empty field, disabled field, title or grid altered the plan")
        let cleanPixels=try pixels(ink,doc,overlay:false)
        for (page,p) in zip(variants,plans) {
            let bytes=try pixels(p,page,overlay:false)
            require(bytes==cleanPixels,"ink-only preview depends on background")
        }
        let overlay=try pixels(ink,doc,overlay:true),noPaper=try pixels(ink,removed,overlay:true)
        let replaced=try pixels(ink,replacement,overlay:true)
        require(noPaper==cleanPixels && overlay != cleanPixels && replaced != cleanPixels && overlay != replaced,
                "preview failed to distinguish original paper, plain ink, and replacement grid")
        let grid=PlotDrawing.background(replacement)!
        require(!PrintedOverlap.check(ink,paper:replacement,background:grid).isEmpty,"the synthetic grid did not touch any answer")
        pass("\(label) paper changes only the overlaid preview, including an intentionally overlapping test grid")

        let flat=PaperRegistration(refs:.engineHeader,size:doc.paperSize)
        var tilted=flat;tilted.angle=0.017;tilted.scale=1.003;tilted.twoPoints=true
        for profile in PenProgram.profiles {
            for reg in [flat,tilted] {
                let job=try PenProgram.build(ink,profile,reg)
                PenProgram.verify(job,ink,profile,reg)
                for p in plans {
                    let other=try PenProgram.build(p,profile,reg)
                    require(job.lines==other.lines && job.expect==other.expect && job.finalStrokeAt==other.finalStrokeAt,
                            "G-code or pen state changed when switching the paper")
                }
                print("  \(profile.mode.rawValue) \(reg.twoPoints ? "two-point":"header") \(job.lines.count) commands, \(job.finalStrokeAt.count) lifts")
            }
        }
        pass("\(label) Z and servo each match every stroke, lift, raised travel and return across five visual variants")

        let svg=try ManuscriptFiles.svg(ink,format:doc.style)
        SVGInk.verify(svg,ink)
        for (page,p) in zip(variants,plans) {
            let copy=try ManuscriptFiles.svg(p,format:page.style)
            require(svg==copy,"SVG changed when switching the paper")
        }
        for page in [doc,removed,replacement] {
            let bytes=try PlotDrawing.pdf(Notebook(pages:[page]),backdrop:false)
            try PDFInk.verify(bytes,ink,"ink-only book PDF")
        }
        try PDFInk.verify(ManuscriptFiles.pdf([ink],format:doc.style),ink,"single page PDF")
        let composed=try PDFInk.read(PlotDrawing.pdf(Notebook(pages:[doc]),backdrop:true))
        require(composed.images>0,"positive control should include the paper")
        pass("\(label) ink-only PDF and SVG have only exact single-line paths, while a composite PDF visibly includes the paper")
        if let published {
            try PDFInk.verify(Data(contentsOf:published),ink,"provided PDF")
            pass("Provided PDF matches each planned point and contains no background or printed text")
        }

        var blankPaper=doc
        for i in blankPaper.zones.indices {blankPaper.zones[i].text=""}
        try blank(blankPaper)
        var imageAlone=replacement;imageAlone.zones=[];imageAlone.text=""
        try blank(imageAlone)
        var disabled=doc
        for i in disabled.zones.indices {disabled.zones[i].enabled=false}
        try blank(disabled)
        pass("\(label) empty form, image alone, and disabled answers all produce no writable program")
    }
    static func main()throws {
        let args=CommandLine.arguments
        guard (1...3).contains(args.count) else{throw LuobiError("Run Tests/InkOnlyChecks.sh [report.luobi [ink-only.pdf]]")}
        let blankBook=Templates.engine(sample:false)
        require(blankBook.pages.count==7,"expected seven printed pages")
        for i in blankBook.pages.indices {
            let p=blankBook.resolved(i)
            require(PlotDrawing.background(p) != nil,"template page \(i+1) has no paper")
            try blank(p)
        }
        pass("All seven empty printed templates have zero pen strokes and refuse both lift profiles")
        try verify(Templates.engine(sample:true).resolved(1),label:"synthetic")
        if args.count>=2 {
            let source=URL(fileURLWithPath:args[1])
            let bytes=try Data(contentsOf:source)
            let notebook=try Notebook.read(source)
            require(notebook.pages.count==1 && !notebook.custom.isEmpty,"expected a one-page personal notebook")
            let pdf=args.count==3 ? URL(fileURLWithPath:args[2]):nil
            try verify(notebook.resolved(0),label:"personal",published:pdf)
            let after=try Data(contentsOf:source)
            require(after==bytes,"original file changed")
        }
        print("Ink-only checks passed. Offline. No transport linked.")
    }
}

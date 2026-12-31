import Foundation
@main struct PrintedPlotChecks {
    static let area=Area(x:45,y:150,w:120,h:72)
    static let expected=[Pt(65,210),Pt(85,186),Pt(105,174),Pt(125,186),Pt(145,210)]
    static let rows="1\t1\n2\t3\n3\t4\n4\t3\n5\t1"
    static var count=0
    static func check(_ condition:Bool,_ message:String){
        guard condition else{fatalError(message)}
        count+=1
    }
    static func page(_ g:GraphSpec,_ data:String=rows)->Manuscript {
        let z=Zone(name:"五点",text:data,area:area,kind:.plot,graph:g)
        var f=Format();f.choose(.a4);f.usePersonal=false;f.seed=3
        return Manuscript(style:f,zones:[z])
    }
    static func make(_ g:GraphSpec,_ data:String=rows)->PagePlan {
        Typesetter.make(page(g,data)).pages[0]
    }
    static func centerDistance(_ a:Pt,_ b:Pt,_ q:Pt)->Double {
        let d=b-a,len=d.x*d.x+d.y*d.y
        guard len>0 else{return a.dist(q)}
        let t=(((q.x-a.x)*d.x+(q.y-a.y)*d.y)/len).clamped(0,1)
        return (a+d*t).dist(q)
    }
    static func main() throws {
        var g=GraphSpec(lowerX:0,upperX:6,lowerY:0,upperY:6)
        let legacy=try page(g).checked(),old=make(g)
        check(old.valid && old.count>0 && old.strokes.count>9,"normal chart must draw labels")
        let original=try JSONEncoder().encode(legacy)
        check(!String(decoding:original,as:UTF8.self).contains("printedAxes") && legacy.version==1,"legacy keys")
        let decoded=try JSONDecoder().decode(Manuscript.self,from:original).checked()
        check(decoded==legacy,"legacy decode")
        g.printedAxes=true
        let doc=try page(g).checked()
        check(doc.version==2 && doc.zones[0].graph?.axes==true,"format gate or original axis preference")
        let plan=Typesetter.make(doc).pages[0]
        check(plan.valid && plan.slots.isEmpty && plan.strokes.count==9,"S06 silent axes, labels, headings")
        for (p,c) in zip(expected,plan.strokes.suffix(5)) {
            check(c.count==25 && c.first==c.last && c.allSatisfy{abs($0.dist(p)-1)<1e-9},"S06 marker position")
            for path in plan.strokes.prefix(4){
                check(zip(path,path.dropFirst()).allSatisfy{centerDistance($0.0,$0.1,p)>1-1e-8},"marker interior crossed")
            }
        }
        for (i,line) in plan.strokes.prefix(4).enumerated() {
            check(abs(line.first!.dist(expected[i])-1)<1e-8 && abs(line.last!.dist(expected[i+1])-1)<1e-8,"curve endpoints")
        }
        let url=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("sheet.luobi")
        let book=Notebook(pages:[doc])
        try book.save(to:url)
        let loaded=try Notebook.read(url)
        check(loaded==book && Typesetter.make(loaded.resolved(0)).pages[0].strokes==plan.strokes,"layout changed on reopen")
        check(loaded.blankVersion().pages[0].zones[0].graph?.hasFixedRanges==true,"cleared physical scale")
        var off=loaded.pages[0];off.zones[0].graph?.printedAxes=nil
        let plainAgain=try off.checked()
        check(plainAgain.version==1 && Typesetter.make(plainAgain).pages[0].strokes==old.strokes,"restoring normal layout")
        for key in [\GraphSpec.lowerX,\.lowerY,\.upperX,\.upperY] {
            var missing=g;missing[keyPath:key]=nil
            let p=make(missing)
            check(!p.valid && p.strokes.isEmpty && !p.warnings.isEmpty,"missing printed scale accepted")
        }
        for bounds in [(0.0,0.0),(7.0,2.0),(0.0,0.00000000001),(-Double.infinity,6.0),(Double.nan,6.0)] {
            var invalid=g;invalid.lowerX=bounds.0;invalid.upperX=bounds.1
            let p=make(invalid)
            check(!invalid.hasFixedRanges && !p.valid && p.strokes.isEmpty,"invalid range accepted")
        }
        for data in ["-0.00000000001,1\n1,1","1,1\n2,6.01","1,1\n2,nan","1,1\n1,2"] {
            let p=make(g,data)
            check(!p.valid && p.strokes.isEmpty && !p.warnings.isEmpty,"bad input produced ink")
        }
        let blank=make(g,"")
        check(blank.strokes.isEmpty && blank.warnings.isEmpty,"blank page")
        var noPoints=g;noPoints.showPoints=false
        let no=make(noPoints)
        check(no.strokes.count==1 && expected.allSatisfy{no.strokes.first!.contains($0)},"curve only")
        noPoints.style = .line
        check(make(noPoints).strokes==[expected],"straight polyline")
        var corners=g;corners.style = .scatter
        let cornersIn=[Pt(0,0),Pt(0,0),Pt(0,6),Pt(6,0),Pt(6,6)]
        let arcs=try PrintedPlot.ink(cornersIn,in:area,graph:corners)
        check(arcs.count==4 && arcs.allSatisfy{$0.count==7 && $0.first != $0.last},"clipped corners or duplicate dot")
        let near=[0.0,0.001,0.013,0.049,0.05,0.07,0.081,0.08333,0.09,3.0]
        let values=near+near.map{6-$0}
        for x in values {
            for y in values {
                let c=Pt(45+x*20,222-y*12)
                let runs=try PrintedPlot.ink([Pt(x,y)],in:area,graph:corners)
                check(!runs.isEmpty && runs.allSatisfy{path in
                    path.count>=2 && path.allSatisfy{area.contains($0,slop:1e-8) && abs($0.dist(c)-1)<1e-8} &&
                    zip(path,path.dropFirst()).allSatisfy{$0.0.dist($0.1)<0.27}
                },"marker went out of chart or gained chord \(x),\(y)")
            }
        }
        let dense=make(g,"1,1\n1.001,1.01")
        check(!dense.valid && dense.strokes.isEmpty && !dense.warnings.isEmpty,"fully covered curve accepted silently")
        print("PASS \(count) printed plot checks, S06, clip, hollow centers, malformed data and legacy format")
    }
}

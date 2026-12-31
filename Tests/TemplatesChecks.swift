import Foundation
import PDFKit

@main struct TemplatesChecks {
    static func main() throws {
        let root=URL(fileURLWithPath:"../qa/templates",isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let sample=try Templates.engine(sample:true).checked()
        let blank=try Templates.engine(sample:false).checked()
        let lab=try Templates.lab().checked()
        let cal=try Templates.calibration().checked()
        precondition(sample.pages.count==7 && sample.preferred==2 && sample.sample && !blank.sample)
        precondition(sample.pages[2].zones[0].id==blank.pages[2].zones[0].id)
        precondition(LabData.parse(sample.pages[2].zones[0].text).count==9)
        precondition(LabData.parse(sample.pages[5].zones[0].text).count==6)
        var overall=true
        for (name,b) in [("sample",sample),("blank",blank),("lab",lab),("cal",cal)] {
            let url=root.appendingPathComponent("\(name).luobi")
            try b.save(to:url)
            let read=try Notebook.read(url)
            precondition(read==b)


            for i in b.pages.indices {
                let display=b.resolved(i)
                let run=Typesetter.make(display)
                let page=run.pages[0]
                print(name,i+1,display.title,"slots",page.count,"lines",page.strokes.count,"missing",run.missingList,"warnings",page.warnings,"fit",page.fitSizes.mapValues{v in decimal(v)})
                overall = overall && page.warnings.isEmpty && page.missing.isEmpty && run.issue==nil && run.pages.count==1
                if name=="blank" {precondition(page.strokes.isEmpty)}
                if name=="sample" {
                    let ref=[1,2,3,5,6].contains(i) ? ReferencePair.engineHeader : .corner(210)
                    precondition(display.defaultRef==ref)
                    precondition(i==0 ? page.strokes.isEmpty : !page.strokes.isEmpty)
                    if [2,5,6].contains(i) {precondition(display.zones.contains{$0.isLegend && $0.text.contains("非实测")})}
                }
                if name=="cal" {
                    precondition(page.strokes[0][0].dist(page.strokes[0][1])==100)
                    precondition(page.strokes[0][1].dist(page.strokes[0][2])==100)
                }
            }
            if overall && name != "blank" {
                let ink=try PlotDrawing.pdf(b,backdrop:false)
                try ink.write(to:root.appendingPathComponent("\(name)-ink.pdf"))
                precondition(PDFDocument(data:ink)?.pageCount==b.pages.count)
            }
        }
        try PlotDrawing.pdf(sample,backdrop:true).write(to:root.appendingPathComponent("proof.pdf"))
        let proofDoc=PDFDocument(url:root.appendingPathComponent("proof.pdf"))!
        precondition(proofDoc.pageCount==7)
        for (i,p) in sample.pages.enumerated() {
            let image=PlotDrawing.background(p)!
            let detected=PaperScan.analyze(image)
            let pair=detected.header
            precondition((pair != nil)==[1,2,3,5,6].contains(i))
            if let h=pair {
                let expected=ReferencePair.engineHeader
                precondition(Pt(h.a.x*210,h.a.y*297).dist(expected.a)<0.5)
                precondition(Pt(h.b.x*210,h.b.y*297).dist(expected.b)<0.5)
            }
            print("Scan",i+1, "cells",detected.cells.count, "header", pair.map{ [ $0.a.x*210,$0.a.y*297,$0.b.x*210 ] } as Any )
            let data=try PlotDrawing.preview(Typesetter.make(sample.resolved(i)).pages[0],page:p,maxEdge:1100,backdrop:true)
            try data.write(to:root.appendingPathComponent("screen-\(i+1).png"))
        }
        var filled=blank
        for p in [2,5] {filled.pages[p].zones[0].text=sample.pages[p].zones[0].text}
        for p in [2,5,6] {
            let projected=Typesetter.make(filled.resolved(p))
            print("Auto scaling",p+1,projected.pages[0].warnings, projected.missingList)
            precondition(projected.pages[0].valid)
        }
        var modified=sample
        modified.pages[5].zones[0].text=modified.pages[5].zones[0].text.replacingOccurrences(of:"135",with:"139")
        let before=Typesetter.make(sample.resolved(6)).pages[0].strokes
        let after=Typesetter.make(modified.resolved(6)).pages[0].strokes
        precondition(before != after)
        precondition(Typesetter.make(sample.resolved(2)).pages[0].strokes==Typesetter.make(modified.resolved(2)).pages[0].strokes)
        print("Cross-sheet linkage passed.")
        if !overall {exit(1)}
        print("Templates complete.")
    }
}

import AppKit
import SwiftUI
import Foundation

@main struct WriterChecks {
    static func temporaryProfile()throws -> PersonalFile {
        var glyphs=Personal()
        for c in "发动机分析测量温度功率转速用电流电压结果显示记录说明实验条件和变化增减高低大小水热" {
            if let g=PenLibrary.shared.glyph(c) {
                glyphs[String(c)]=[g.map{l in l.map{p in Pt(0.07+p.x*0.84,0.09+p.y*0.82)}}]
            }
        }
        let model=try WriterFit.train(glyphs,base:.kai,prior:nil)
        return PersonalFile(glyphs:glyphs,face:.kai,traits:model,gapRatio:0.035,style:.natural,variation:0.26)
    }
    @MainActor static func main() throws {
        _=NSApplication.shared.setActivationPolicy(.accessory)
        var n=0
        func check(_ yes:Bool,_ name:String){
            if !yes {print("FAIL",name);exit(1)}
            n+=1;print("PASS",name)
        }
        let args=CommandLine.arguments
        let scratch=URL(fileURLWithPath:args[1],isDirectory:true)
        let sample=try args.count>2 ? PersonalFile.read(URL(fileURLWithPath:args[2])):temporaryProfile()
        let url=scratch.appendingPathComponent("pen.luobipen")
        try sample.write(url)
        let back=try PersonalFile.read(url)
        check(sample==back,"private profile load/write/reload")
        try GlyphArchive.validate(sample.glyphs)
        check(sample.traits?.adjustment?.valid==true,"coefficients and all stored variants valid")
        let perms=try FileManager.default.attributesOfItem(atPath:url.path)[.posixPermissions] as? Int
        check(perms==0o600,"private permissions")
        let stage=try sample.using(Templates.engine(sample:true))
        let blank=stage.blankVersion()
        check(!blank.sample && blank.pages.count==7 && blank.pages.allSatisfy{$0.zones.allSatisfy{$0.text.isEmpty}} && blank.custom==sample.glyphs,"clear all readings without losing pen")
        let merged=try sample.using(blank)
        check(merged==blank,"idempotent repeated imports")
        let p=try PersonalFile.make(merged,current:0)
        check(p.glyphs==sample.glyphs && p.traits==sample.traits,"recovered from template")
        var natural=merged;natural.pages[0].style.penRhythm=true
        let naturalPen=try PersonalFile.make(natural,current:0)
        let repeatedPen=try naturalPen.using(blank)
        check(repeatedPen.pages.allSatisfy{$0.style.penRhythm==true},"natural writing preserved by profile")
        var prior=naturalPen;prior.penRhythm=nil
        let priorPen=try prior.using(repeatedPen)
        check(priorPen.pages.allSatisfy{$0.style.penRhythm==true},"old profile respects existing rhythm")
        let prompt=try ReportImport.prompt(blank)
        let top=String(prompt.split(separator:"\n").first{$0.first=="{"}!)
        let response=try Bridge.importReport(Data(top.utf8))
        let result=try Notebook.read(response)
        check(result.custom==sample.glyphs && result.pages[0].style.hand==sample.traits && !prompt.contains("adjustment") && !prompt.contains("glyphs"),"ChatGPT field-only prompt, local style survives draft roundtrip")
        let outfolder=ProcessInfo.processInfo.environment["LUOBI_WRITER_PREVIEW"].map{URL(fileURLWithPath:$0,isDirectory:true)}
        if let outfolder {
            try FileManager.default.createDirectory(at:outfolder,withIntermediateDirectories:true)
            try blank.save(to:outfolder.appendingPathComponent("blank.luobi"))
        }
        var malformed=sample
        malformed.traits?.adjustment?.output=[]
        check((try? malformed.using(.plain()))==nil,"truncated model rejected")
        malformed=sample;malformed.traits?.adjustment?.output[0] = .infinity
        check((try? malformed.using(.plain()))==nil,"non-finite model rejected")
        malformed=sample;malformed.traits?.adjustment?.hidden=Int.max
        check((try? malformed.using(.plain()))==nil,"unsupported model rejected without overflow")
        var fmt=stage.pages[0].style
        fmt.variation=0;fmt.script = .formal
        let target=sample.glyphs.keys.sorted().first!.first!
        guard let missed=Array("实验矩功率西东取笔轨迹到此结束着手科技温度").first(where:{sample.glyphs[String($0)]==nil}) else{throw LuobiError("Need one unobserved glyph")}
        func ink(_ c:Character,_ f:Format)->Glyph? {
            renderSlot(GlyphSlot(char:c,at:.zero,width:8,size:8,index:0,box:.init(x:0,y:0,w:8,h:8)),style:f,personal:sample.glyphs)
        }
        var plain=fmt;plain.useTraits=false
        check(ink(target,fmt)==ink(target,plain),"real forms take priority")
        check(ink(missed,fmt) != ink(missed,plain),"unseen characters use the model")
        check(ink("5",fmt)==ink("5",plain) && ink("V",fmt)==ink("V",plain),"numbers, units unchanged")
        let sm=sample.traits!.adjustment!
        let points=PenLibrary.shared.glyph("题")!
        check(sm.transform(points).map(\.count)==points.map(\.count),"no extra lifts or strokes")
        if args.count>4 {
            let reference=try JSONDecoder().decode([String:[[[Double]]]].self,from:Data(contentsOf:URL(fileURLWithPath:args[4])))
            var error=0.0,marks=0
            for (c,raw) in reference {
                let strokes=sm.transform(PenLibrary.resolve(c.first!,sample.face)!)
                precondition(strokes.count==raw.count)
                for (line,expected) in zip(strokes,raw) {
                    precondition(line.count==expected.count)
                    for (point,q) in zip(line,expected) {
                        error=max(error,point.dist(Pt(q[0].clamped(0.015,0.985),q[1].clamped(0.015,0.985))));marks+=1
                    }
                }
            }
            check(error<0.000001,"Swift / PyTorch agreement across \(reference.count) glyphs and \(marks) points, maximum difference \(error)")
        }
        let book=try args.count>3 ? Notebook.read(URL(fileURLWithPath:args[3])):stage
        let summary=WritingCoverage(book)
        check(summary.proposed.count<=24 && Set(summary.proposed).count==summary.proposed.count && summary.proposed.allSatisfy{sample.glyphs[String($0)]==nil},"uses only missing body-text characters")
        print("Coverage",summary.matched,summary.total,"increase",summary.extra,summary.transcript)
        let tic=Date()
        let fit=try WriterFit.train(sample.glyphs,base:sample.face,prior:sample.traits)
        print("Fit time",Date().timeIntervalSince(tic))
        let repeated=try WriterFit.train(sample.glyphs,base:sample.face,prior:sample.traits)
        check(fit==repeated && fit.adjustment?.valid==true,"deterministic native refit")
        check((try? WriterFit.train([:],base:.kai,prior:nil))==nil,"empty sample rejected")
        let timeline=try book.pages.indices.map{i->Int in
            let doc=book.resolved(i),r=Typesetter.make(doc),plan=r.pages[0]
            if plan.strokes.isEmpty {
                check(r.issue==nil && r.pages.count==1 && plan.missing.isEmpty && plan.warnings.isEmpty && i==0 && doc.zones.allSatisfy{$0.text.isEmpty},"blank cover accepted only as a preview")
                let empty=try? Motion.build(.write,plan:plan,p:.demo,origin:.zero)
                check(empty==nil,"empty sheet cannot start")
                return 0
            }
            check(r.issue==nil && r.pages.count==1 && plan.valid,"personal page \(i+1) valid")
            if let backing=PlotDrawing.background(doc){
                check(PrintedOverlap.check(plan,paper:doc,background:backing).isEmpty,"personal page \(i+1) outside printed areas")
            }
            let code=try Motion.build(.write,plan:plan,p:.demo,origin:.zero,reg:PaperRegistration(refs:doc.defaultRef,size:doc.paperSize))
            check(code.finalStrokeAt.count==plan.strokes.count,"page \(i+1) encodes every stroke")
            return code.lines.count
        }
        print("Offline motion lines",timeline)
        let s=Studio(test:true);s.replace(book);s.panel = .writer
        let w=NSWindow(contentRect:.init(x:-6000,y:-5000,width:806,height:550),styleMask:.borderless,backing:.buffered,defer:false)
        w.alphaValue=0;w.isReleasedWhenClosed=false;w.animationBehavior = .none
        let host=NSHostingView(rootView:WriterPanel(s:s).preferredColorScheme(.light).background(Color.white))
        let height=host.fittingSize.height
        w.setContentSize(.init(width:806,height:height));w.contentView=host;w.orderBack(nil)
        func pause(_ seconds:Double){RunLoop.current.run(until:Date().addingTimeInterval(seconds))}
        func snap(_ name:String)throws {
            guard let folder=outfolder else{return}
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            if let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                host.cacheDisplay(in:host.bounds,to:rep)
                try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            }
        }
        func click(_ x:Double,_ y:Double) {
            let p=NSPoint(x:x,y:y)
            for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                w.sendEvent(NSEvent.mouseEvent(with:kind,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:kind == .leftMouseDown ? 1:0)!)
                pause(0.06)
            }
        }
        pause(0.7);try snap("personal")
        check(height>=470 && height<=635,"native sheet fits \(height) pt")
        click(596,42);pause(1.6);try snap("refit")
        check(s.book==book && !s.dirty,"preview doesn't change book")
        click(726,42);pause(0.25)
        check(s.panel==nil && s.book.pages.allSatisfy{$0.style.hand==fit},"user applies preview to all sheets")
        check(!s.controller.isOpen,"no controller interaction")
        w.orderOut(nil)
        print("Writer checks passed",n)
    }
}

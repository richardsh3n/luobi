import AppKit
import SwiftUI

@main struct HandPanelChecks {
    // Known single-line glyphs form a test image. They are a reproducible
    // geometry fixture, not evidence for accuracy on real handwriting.
    static let rows=["观察实验现象","记录测量结果","根据数据分析"]
    static func fixture()->(CGImage,[HandCut]) {
        let g=CGContext(data:nil,width:1080,height:610,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        g.setFillColor(gray:1,alpha:1);g.fill(.init(x:0,y:0,width:1080,height:610))
        g.setLineWidth(5);g.setLineCap(.round);g.setLineJoin(.round);g.setStrokeColor(gray:0.11,alpha:1)
        var boxes=[(Character,CGRect)]()
        for (i,line) in rows.enumerated() {
            for (j,c) in line.enumerated() {
                let rect=CGRect(x:70+j*157,y:57+i*174,width:145,height:145)
                for stroke in PenLibrary.shared.glyph(c)! {
                    for (index,p) in stroke.enumerated() {
                        let q=CGPoint(x:rect.minX+8+128*p.x,y:610-rect.minY-8-128*p.y)
                        if index==0{g.move(to:q)}else{g.addLine(to:q)}
                    }
                    g.strokePath()
                }
                boxes.append((c,rect))
            }
        }
        let img=g.makeImage()!
        let cuts=boxes.enumerated().map {id,item in
            HandCut(id:id,char:item.0,box:item.1.applying(.init(scaleX:1/1080.0,y:1/610.0)),bitmap:img.cropping(to:item.1)!,confidence:id==1 ? 0.55:0.94)
        }
        return (img,cuts)
    }
    @MainActor static func main()throws {
        _=NSApplication.shared.setActivationPolicy(.accessory)
        let here=URL(fileURLWithPath:CommandLine.arguments[1])
        let w=NSWindow(contentRect:.init(x:-5000,y:-5000,width:925,height:615),styleMask:.borderless,backing:.buffered,defer:false)
        w.alphaValue=0;w.isReleasedWhenClosed=false
        let s=Studio(test:true)
        let m=HandSession()
        let host=NSHostingView(rootView:HandPanel(s:s,session:m))
        host.frame=NSRect(x:0,y:0,width:925,height:615)
        w.contentView=host;w.orderBack(nil)
        func wait(_ t:Double) {RunLoop.current.run(until:Date().addingTimeInterval(t))}
        func ready() {
            let timeout=Date().addingTimeInterval(40)
            while m.busy && Date()<timeout {wait(0.04)}
            precondition(!m.busy)
            wait(0.16)
        }
        func snapshot(_ label:String) {
            guard let out=ProcessInfo.processInfo.environment["LUOBI_HAND_PREVIEWS"] else{return}
            let dir=URL(fileURLWithPath:out)
            try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            let r=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:r)
            try? r.representation(using:.png,properties:[:])?.write(to:dir.appendingPathComponent(label+".png"))
        }
        func send(_ kind:NSEvent.EventType,_ x:Double,_ y:Double) {
            let e=NSEvent.mouseEvent(with:kind,location:.init(x:x,y:615-y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:kind == .leftMouseUp ? 0:1)!
            w.sendEvent(e);wait(0.035)
        }
        func click(_ x:Double,_ y:Double) {send(.leftMouseDown,x,y);send(.leftMouseUp,x,y);wait(0.13)}
        wait(0.5);snapshot("hand-start")
        let (image,cuts)=fixture()
        let url=here.appendingPathComponent("synthetic.png")
        try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:url)
        m.load(url);ready()
        precondition(m.image?.width==1080)
        print("OCR draft",m.transcript)
        m.transcript=rows.joined(separator:"\n")
        wait(0.18);snapshot("hand-text")
        click(844,584);ready()
        print("Segmented",m.cuts.count,"paths",m.paths.count,"selected",m.kept.count,m.problem)
        precondition(m.reviewing && m.cuts.count==18 && m.paths.count>=15)
        snapshot("hand-segmented")
        click(253,226);precondition(m.focus==2)
        click(105,226);precondition(m.focus==0)
        click(807,201);precondition(m.reframe)
        send(.leftMouseDown,68,196);send(.leftMouseDragged,136,265);send(.leftMouseUp,139,268);ready()
        precondition(m.manual.contains(0) && m.kept.contains(0) && !m.reframe)
        var paths=[Int:Glyph]()
        for c in cuts {paths[c.id]=HandTrace.glyph(c.bitmap)}
        precondition(paths.count==cuts.count)
        m.setCuts(cuts,paths);wait(0.2);snapshot("hand-review")
        precondition(m.kept.count==17 && m.focus==1 && !m.kept.contains(1))
        click(809,171);precondition(m.kept.count==18)
        click(809,171);m.select(0);wait(0.2);snapshot("hand-first")
        m.reframe=true;wait(0.1);snapshot("hand-reframe");m.reframe=false
        m.zoom=2.5;wait(0.25);snapshot("hand-zoom");m.zoom=1;wait(0.16)
        click(845,583);wait(0.28)
        precondition(s.book.custom.count==Set(m.selected.map(\.char)).count && s.book.custom["察"]==nil && s.doc.style.useTraits==true)
        let doc=here.appendingPathComponent("mine.luobi")
        try s.book.save(to:doc)
        let reloaded=try Notebook.read(doc)
        precondition(reloaded.custom==s.book.custom && reloaded.pages[0].style.hand != nil)
        print("PASS photo load, editable transcript, threshold, select/exclude, save button, traits and persisted glyphs")
        w.orderOut(nil)
    }
}

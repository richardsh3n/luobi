// App-local events in a transparent macOS window. Never activate the app,
// read the pasteboard, show save dialogs, or connect a physical controller.
import AppKit
import SwiftUI

final class SerialPort:PlotPort {
    static func devices()->[String]{[]}
    let virtual=false
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    init(_ path:String,baud:Int){fatalError("A workspace test must not open a serial port")}
    func start() throws {fatalError()}
    func send(_ bytes:String) throws {fatalError()}
    func close(){fatalError()}
}

final class HiddenCheckWindow:NSWindow {
    override func beginSheet(_ sheetWindow:NSWindow,completionHandler handler:((NSApplication.ModalResponse)->Void)?=nil) {
        sheetWindow.alphaValue=0
        sheetWindow.animationBehavior = .none
        super.beginSheet(sheetWindow,completionHandler:handler)
    }
}

private struct CursorFixture:View {
    @ObservedObject var s:Studio
    let picking:Bool
    let artwork:DeviceArtwork
    var body:some View {
        DevicePaper(page:s.doc,image:nil,artwork:artwork,refs:s.doc.defaultRef,
                    second:false,captured:false,framed:false,writing:false,reuse:false,progress:0,
                    pickingReference:picking,onPickPoint:{pt in
                        s.edit{$0.reference=ReferencePair(name:"自选参照点",a:pt,b:Pt(pt.x+18,pt.y))}
                    })
    }
}

extension Launch {
    @MainActor func checkWorkspace(_ host:NSHostingView<Workspace>) async {
        let s=model!,w=window!
        setbuf(stdout,nil)
        DispatchQueue.global().asyncAfter(deadline:.now()+90){fputs("Workspace input timed out\n",stderr);exit(1)}
        // The test window is transparent and off screen. Keep App Nap from
        // deferring the SwiftUI transactions between samples of a drag.
        let activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.latencyCritical],reason:"Testing local drawing input")
        defer{ProcessInfo.processInfo.endActivity(activity)}
        let dir=URL(fileURLWithPath:CommandLine.arguments.last!,isDirectory:true)
        let target=dir.appendingPathComponent("working.luobi")
        var count=0
        func check(_ ok:Bool,_ name:String) {
            if !ok,let folder=ProcessInfo.processInfo.environment["LUOBI_CAPTURE"],let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds){
                host.cacheDisplay(in:host.bounds,to:rep)
                if let image=rep.representation(using:.png,properties:[:]) {
                    try? image.write(to:URL(fileURLWithPath:folder).appendingPathComponent("workspace-failure.png"))
                }
            }
            if !ok {print("FAIL",name,"page",s.current,"inspector tab",s.tab,"zones",s.doc.zones.count,"tool",s.tool,"selection",s.zone?.name ?? "∅","alert",s.alertText);exit(1)}
            count+=1;print("PASS",name)
        }
        func wait(_ seconds:Double) async {
            try? await Task.sleep(nanoseconds:UInt64(seconds*1e9))
        }
        func settle() async {
            for _ in 0..<160 where !s.ready {await wait(0.03)}
            check(s.ready && s.alertText.isEmpty,"page ready")
        }
        var eventHost:NSView=host
        var sequence=0
        // Keep every down/drag/up on this one window, in order. A queued up
        // paired with a synchronous down can cross a sheet's nested run loop.
        // Do not post to NSApp or synthesize global mouse events.
        func send(_ kind:NSEvent.EventType,_ x:Double,_ y:Double) {
            let point=NSPoint(x:x,y:eventHost.isFlipped ? y:eventHost.bounds.height-y)
            let event=NSEvent.mouseEvent(with:kind,location:eventHost.convert(point,to:nil),
                modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:w.windowNumber,context:nil,eventNumber:sequence,clickCount:1,
                pressure:kind == .leftMouseUp ? 0:1)!
            precondition(event.window===w && w.alphaValue==0)
            w.sendEvent(event)
        }
        func click(_ x:Double,_ y:Double) async {
            sequence+=1
            host.layoutSubtreeIfNeeded()
            send(.leftMouseDown,x,y)
            await wait(0.035)
            send(.leftMouseUp,x,y)
            await wait(0.28)
        }
        func paper(_ x:Double,_ y:Double,_ dx:Double=0,_ dy:Double=0) async {
            sequence+=1
            host.layoutSubtreeIfNeeded()
            send(.leftMouseDown,x,y)
            await wait(0.09)
            if dx != 0 || dy != 0 {
                for j in 1...9 {
                    let t=Double(j)/9
                    send(.leftMouseDragged,x+dx*t,y+dy*t)
                    await wait(0.052)
                }
            }
            send(.leftMouseUp,x+dx,y+dy)
            await wait(0.55)
            host.layoutSubtreeIfNeeded()
        }
        func closeSheet() async {
            // AppKit can clear attachedSheet before the child has detached.
            // Wait for both sides, then lay out the underlying SwiftUI tree.
            let sheet=w.attachedSheet
            s.panel=nil
            for _ in 0..<80 where w.attachedSheet != nil || sheet?.sheetParent != nil || !w.sheets.isEmpty {
                await wait(0.03)
            }
            await wait(0.25)
            host.layoutSubtreeIfNeeded()
        }
        func sheet(_ x:Double,_ y:Double,_ p:Panel) async {
            await click(x,y)
            for _ in 0..<50 where w.attachedSheet==nil {await wait(0.03)}
            check(s.panel==p && w.attachedSheet != nil,"open "+p.rawValue)
            await closeSheet()
            check(w.attachedSheet==nil,"close "+p.rawValue)
        }
        if let phase=ProcessInfo.processInfo.environment["LUOBI_DAILY_PHASE"] {
            guard Studio.support.path.hasPrefix(dir.path+"/") else {exit(2)}
            let app=Studio()
            var format=Format(); format.choose(.a4)
            let pages=(0..<12).map{Manuscript(title:"第 \($0+1) 页",text:"测试 \($0)",style:format)}
            let initial=Notebook(name:"连续换页检查",pages:pages)
            let expected=(0..<12).map{Pt(Double(18+$0),Double(40+$0))}
            do {
                if phase=="edit" {
                    app.replace(initial,file:target)
                    for i in 0..<240 {
                        let n=i%12
                        app.alignedRevision=i
                        app.selectPage(n)
                        if i>0 && app.alignedRevision != nil {exit(3)}
                        app.moveReferenceA(Pt(Double(n+i/12),Double(n+22+i/12)))
                        if i%8==0 {await wait(0.01)}
                    }
                    check(app.history.count==45,"bounded undo history after 240 page edits")
                    for _ in 0..<12 {app.undo()}
                    check(app.book.pages.map{$0.defaultRef.a}==expected,"12 independent page positions after undo")
                    for _ in 0..<12 {app.redo()}
                    check(app.book.pages.map{$0.defaultRef.a}==expected.map{$0+Pt(1,1)},"12 independent page positions after redo")
                    check(app.save(),"save 12-page notebook")
                    app.replace(initial)
                    app.openProject(target)
                    check(app.current==11 && app.book.pages.map{$0.defaultRef.a}==expected.map{$0+Pt(1,1)},"reopen saved file and validate each A")
                    app.selectPage(4)
                    app.edit{$0.text="待恢复的修改"}
                    for _ in 0..<100 where !FileManager.default.fileExists(atPath:app.sessionRecovery.path) {await wait(0.05)}
                    let snap=try Notebook.read(app.sessionRecovery)
                    check(snap.pages[4].text=="待恢复的修改","recovery written to isolated folder")
                    print("READY_FOR_INTERRUPTION")
                    while true {await wait(1)}
                }
                if phase=="restore" {
                    check(app.pendingRecoveries.count==1,"discover exactly one recovery after forced exit")
                    app.openProject(app.pendingRecoveries[0])
                    check(app.current==4 && app.doc.text=="待恢复的修改" && app.file==nil && app.dirty,"restore latest text and page")
                    check(app.book.pages.map{$0.defaultRef.a}==expected.map{$0+Pt(1,1)},"all 12 anchors survive restart")
                    let original=try Notebook.read(target)
                    check(original.pages[4].text=="测试 4","original unchanged")
                    app.file=dir.appendingPathComponent("restored.luobi")
                    check(app.save(),"save recovered copy")
                    let copy=try Notebook.read(app.file!)
                    check(copy.pages==app.book.pages && !Studio().restoreAvailable,"verified copy and no stale recovery")
                    print("Daily checks passed")
                    exit(0)
                }
                exit(4)
            } catch {print("FAIL",error);exit(1)}
        }
        if ProcessInfo.processInfo.environment["LUOBI_CURSOR_TEST"]=="1" {
            var f=Format();f.choose(.a4)
            let blank=Manuscript(style:f)
            s.replace(Notebook(name:"拖动回归",pages:[blank,blank]))
            let art=DeviceArtwork(PagePlan())
            let view=NSHostingView(rootView:CursorFixture(s:s,picking:true,artwork:art))
            view.safeAreaRegions=[];view.sizingOptions=[]
            view.frame=host.bounds
            w.contentView=view;eventHost=view
            await wait(0.5)
            await paper(680,400,25,37)
            check(s.history.count==1 && s.doc.reference != nil,"drag saves only once")
            let first=s.doc.defaultRef
            check(first.a.dist(Pt(105,148.5))<1,"paper center maps to A4 center")
            s.alignedRevision=5
            s.selectPage(1)
            check(s.alignedRevision==nil && s.doc.reference==nil,"same-size next sheet has independent A")
            await paper(705,437)
            check(s.history.count==2 && s.doc.defaultRef.a.dist(first.a)<1,"second page click")
            view.rootView=CursorFixture(s:s,picking:false,artwork:art)
            await wait(0.25)
            for i in 0..<6 {
                let forward=i%2==0
                await paper(forward ? 705:765, forward ? 437:467,forward ? 60:-60,forward ? 30:-30)
                let expected=forward ? first.a+Pt(60*297/737,30*297/737):first.a
                check(s.history.count==3+i && s.doc.defaultRef.a.dist(expected)<0.6,"drag A after Done #"+String(i+1))
            }
            check(s.book.pages[0].reference==first,"page one unchanged")
            let before=s.history.count
            await paper(835,520,12,18)
            check(s.history.count==before,"outside handle does not change A")
            s.undo()
            check(s.doc.defaultRef.a.dist(first.a)>20,"undo restores previous A")
            // Reproduce an old A still held by the controller after switching A4 pages.
            s.selectPage(0)
            await settle()
            let c=s.controller
            c.connect(path:nil,baud:115200)
            for _ in 0..<100 where !c.idle {await wait(0.03)}
            check(c.simulated && c.setZeroHere(.corner(210),size:Pt(210,297)),"demo holds a different A")
            s.alignedRevision=c.zeroRevision
            s.selectPage(1)
            await settle()
            let console=NSHostingView(rootView:DeviceHolder(s:s,c:c).frame(width:1410,height:905))
            console.safeAreaRegions=[];console.sizingOptions=[]
            console.frame=view.bounds;w.contentView=console;eventHost=console
            await wait(0.6)
            let savedPosition=c.position,revision=c.zeroRevision,oldCount=s.history.count
            if let folder=ProcessInfo.processInfo.environment["LUOBI_CAPTURE"],let rep=console.bitmapImageRepForCachingDisplay(in:console.bounds) {
                console.cacheDisplay(in:console.bounds,to:rep)
                try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent("console.png"))
            }
            await click(536,689)
            await paper(419,445,40,30)
            check(s.history.count==oldCount+1 && s.doc.defaultRef.a.dist(first.a)>28,"console reselects A on the second A4 page")
            await click(536,689)
            await paper(459,475,-40,-30)
            check(s.history.count==oldCount+2 && s.doc.defaultRef.a.dist(first.a)<2,"console drags again after Done")
            await paper(400,426,30,15)
            check(s.history.count==oldCount+3 && s.doc.defaultRef.a.dist(first.a)>23,"dragging the A badge moves its crosshair")
            check(c.zeroRevision==revision && c.position==savedPosition && c.origin != nil && s.alignedRevision==nil,"moving preview does not reset or move demo hardware")
            c.disconnect()
            guard Studio.support.path.hasPrefix(dir.path+"/") else {print("FAIL unisolated support path",Studio.support.path);exit(1)}
            do {
                try FileManager.default.createDirectory(at:Studio.support,withIntermediateDirectories:true)
                let old=Notebook.plain("第一份",name:"旧稿")
                try old.save(to:Studio.recovery)
                let scratch=Studio()
                check(scratch.restoreAvailable,"legacy autosave detected")
                scratch.edit{$0.text="新内容"}
                await wait(1.7)
                check((try? Notebook.read(Studio.recovery))==old && FileManager.default.fileExists(atPath:scratch.sessionRecovery.path),"autosaves isolated")
                scratch.clearRecovery()
                check(scratch.restoreAvailable && (try? Notebook.read(Studio.recovery))==old,"saving other project preserves old draft")
                scratch.dirty=false;scratch.openProject(Studio.recovery)
                check(scratch.dirty && scratch.book==old && scratch.file==nil && !scratch.restoreAvailable,"restore as unsaved document")
                scratch.clearRecovery()
                check(!FileManager.default.fileExists(atPath:Studio.recovery.path),"discard clears restored draft only")
            } catch {print(error);exit(1)}
            print("Cursor and recovery checks passed:",count)
            exit(0)
        }
        check(s.test && w.alphaValue==0 && w.titlebarAppearsTransparent && w.toolbar != nil,"invisible native titled window")
        check(host.bounds.size==CGSize(width:1410,height:905) && s.current==2 && s.book.pages.count==7,"engine demo at preview size")
        s.file=target
        await settle()
        if #available(macOS 15.0,*) {
            // The first click on the paper must also work when switching from another app.
            await paper(552,341);check(s.zone?.kind == .table,"first click selects printed table")
            await paper(536,550);check(s.zone?.kind == .plot,"select plot on paper")
            await paper(455,471);check(s.focus==nil,"deselect on paper margin")
        }
        await click(97,28);check(!s.showSidebar,"hide pages through titlebar")
        await click(97,28);check(s.showSidebar,"show pages through titlebar")
        await click(1379,28);check(!s.showInspector,"hide inspector through titlebar")
        await click(1379,28);check(s.showInspector,"show inspector through titlebar")
        await click(110,255);check(s.current==1,"select page 2")
        await click(110,322);check(s.current==2,"select page 3")
        await settle()
        await click(208,137);check(s.current==3 && s.book.pages.count==8,"insert page")
        await click(632,28);check(s.current==2 && s.book.pages.count==7,"undo insert")
        await click(659,28);check(s.current==3 && s.book.pages.count==8,"redo insert")
        await click(632,28);check(s.current==2 && s.book.pages.count==7,"restore demo")
        await settle()
        await click(1333,86);check(s.tab==1,"format tab")
        await wait(0.25)
        await click(1188,86);check(s.tab==0,"content tab")
        await click(1210,287);check(s.zone?.kind == .plot,"select plot from inspector")
        await click(1165,144);check(s.focus==nil,"return to zone list")
        await click(1195,196);check(s.zone?.kind == .table,"select table from inspector")
        await click(1165,144);check(s.focus==nil,"close selected table")
        await click(986,80);check(!s.showBackdrop,"hide print background")
        await click(986,80);check(s.showBackdrop,"show print background")
        await click(1030,80);check(s.displayZones,"display zone boundaries")
        await click(1030,80);check(!s.displayZones,"hide zone boundaries")
        await click(1060,80);check(s.showTravel,"display pen-up travel")
        await click(1060,80);check(!s.showTravel,"hide pen-up travel")
        await click(264,854);check(s.progress.playing && s.progress.fraction<1,"play stroke preview")
        await wait(0.2)
        await click(264,854);check(!s.progress.playing && s.progress.fraction>0,"pause stroke preview")
        await click(293,854);check(s.progress.fraction==1,"restore all strokes")
        await click(339,803);check(s.zoom>1,"zoom")
        await click(302,803);check(s.zoom==1,"fit paper")
        await click(1088,804);check(s.current==3,"next page")
        await click(1028,804);check(s.current==2,"previous page")
        await settle()
        await sheet(1296,28,.device)
        await click(1125,27);check(s.chatVisible && s.showInspector,"open conversation sidebar")
        await click(1125,27);check(!s.chatVisible && s.showInspector,"return to page inspector")
        s.show(.codex)
        for _ in 0..<50 where w.attachedSheet==nil {await wait(0.03)}
        check(s.panel == .codex && w.attachedSheet != nil,"Codex draft inbox")
        await closeSheet()
        await sheet(1201,27,.device)
        await sheet(1210,884,.health)
        await sheet(1232,652,.spreadsheet)
        check(s.zone?.kind == .table,"data editor targets table")
        await click(1165,144);check(s.focus==nil,"return from data editor")
        await sheet(1233,547,.device)
        await sheet(83,882,.guide)
        await sheet(203,85,.newBook)
        if #available(macOS 15.0,*) {
            await click(617,81);check(s.tool == .pencil,"select freehand")
            await paper(544,752,193,23)
            check(s.doc.zones.count==7 && s.zone?.kind == .drawing && s.zone?.paths?.first?.isEmpty==false,"draw stroke")
            let initial=s.zone!.area
            await paper(640,763,2,-33)
            check((s.zone?.area.y ?? 999)<initial.y-10,"move drawing")
            await paper(739,744,43,27)
            check((s.zone?.area.w ?? 0)>initial.w+12 && (s.zone?.area.h ?? 0)>initial.h+9,"resize drawing from corner")
            await settle()
            await click(300,80);check(s.tool == .text,"select text")
            await paper(486,198,175,28)
            check(s.zone?.kind == .text && s.doc.zones.count==8,"draw text area")
            await settle()
            await click(550,80);check(s.tool == .reference,"select reference tool")
            await paper(492,175);check(s.referenceA != nil,"set header left point")
            let oldA=s.referenceA!
            await paper(492,175,25,20)
            check(s.tool == .reference && (s.referenceA?.dist(oldA) ?? 0)>10,"dragging A does not create B")
            await paper(517,195,-25,-20)
            check((s.referenceA?.dist(oldA) ?? 100)<0.5,"reposition A twice")
            await paper(855,175)
            check(s.tool == .pointer && s.doc.defaultRef.a.dist(s.doc.defaultRef.b)>150,"set header right point")
        }
        await settle()
        await click(960,28)
        var expected=s.book;expected.preferred=s.current
        check(!s.dirty && (try? Notebook.read(target))==expected,"save and reload exact project")
        w.setFrame(.init(x:-5900,y:-5100,width:1060,height:675),display:true)
        await wait(0.3)
        await click(1031,28);check(!s.showInspector,"compact toolbar inspector")
        await click(1031,28);check(s.showInspector,"restore compact inspector")
        await click(97,28);check(!s.showSidebar,"compact toolbar pages")
        await click(97,28);check(s.showSidebar,"restore compact pages")
        check(!s.controller.isOpen,"no plotter connection")
        print("Workspace checks passed:",count)
        exit(0)
    }
}

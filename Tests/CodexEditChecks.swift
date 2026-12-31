import AppKit
import SwiftUI
@main struct CodexEditChecks {
    static var n=0
    static func ok(_ cond:Bool,_ msg:String){if !cond {print("FAIL",msg);exit(2)};n+=1;print("OK",msg)}
    static func invalid(_ msg:String,_ task:()throws->Void){do{try task();ok(false,msg)}catch{ok(true,msg)}}
    @MainActor static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance=NSAppearance(named:.aqua)
        Task { @MainActor in
            do {try await run();exit(0)}
            catch {print("Test failed",error);exit(1)}
        }
        app.run()
    }
    @MainActor static func run()async throws {
        let s=Studio(test:true)
        var d=Manuscript(title:"练习")
        d.style.choose(.a4)
        d.zones=[
            Zone(name:"姓名",text:"不发送姓名",area:Area(x:15,y:15,w:90,h:11)),
            Zone(name:"实验目的",text:"在温度保持不变的条件下，对小车匀速通过同一段直线所用的时间进行两次测量。",area:Area(x:15,y:37,w:170,h:54)),
            Zone(name:"条件",text:"温度 80 ± 5 ℃，转速 2000 ± 50 r/min。",area:Area(x:15,y:116,w:155,h:24)),
            Zone(name:"公式",text:"P = 2",area:Area(x:15,y:157,w:115,h:20),kind:.formula),
            Zone(name:"备注",text:"不发送隐藏字段",area:Area(x:15,y:182,w:150,h:16),enabled:false),
            Zone(name:"结果表",text:"11,12",area:Area(x:15,y:205,w:155,h:28),kind:.table),
            Zone(name:"签字",text:"不发送签名",area:Area(x:15,y:245,w:60,h:12))]
        d.style.penRhythm=true;d.style.paper = .blank
        let book=Notebook(name:"不发送文件名",pages:[d])
        s.replace(book);s.selectZone(d.zones[1].id)
        let context=EditSession(d,page:0,focus:d.zones[1].id)
        ok(context.parts.map(\.id)==[2,3],"only live prose areas")
        ok(context.initial==Set([2]),"only selected area checked")
        let request="请把实验目的精简成一句自然的中文，保留两次测量，直接在 changes 中给出更短的新写法。"
        let payload=try context.packet(request:request,ids:context.initial)
        let body=String(decoding:try JSONEncoder().encode(payload),as:UTF8.self)
        ok(!body.contains("不发送") && !body.contains("2000") && !body.contains("11,12") && !body.contains("P = "),"only selected text in packet")
        invalid("unknown field"){_=try context.packet(request:request,ids:[1])}
        invalid("oversized prompt"){_=try context.packet(request:String(repeating:"x",count:1201),ids:[2])}
        let p2=try context.packet(request:"精简",ids:[3])
        func modified(_ text:String,_ i:Int=3)->EditProposal{EditProposal(summary:"修改",changes:[.init(id:i,text:text)])}
        for v in ["80 ± 5 ℃，2000 ± 51 r/min。","80 ± 5 L，2000 ± 50 r/min。","80 5 ℃，2000 ± 50 r/min。","温度不变。",""]{
            invalid("reject missing or changed quantity"){_=try context.review(modified(v),packet:p2,book:book)}
        }
        invalid("unselected id"){_=try context.review(modified("未授权区域",1),packet:payload,book:book)}
        invalid("bad control character"){_=try context.review(modified("abc\u{202e}",2),packet:payload,book:book)}
        invalid("duplicate id"){_=try context.review(.init(summary:"精简",changes:[.init(id:2,text:"字"),.init(id:2,text:"字")]),packet:try context.packet(request:"改",ids:[2,3]),book:book)}
        invalid("overflow"){_=try context.review(modified(String(repeating:"见",count:3000),2),packet:payload,book:book)}
        let good=try context.review(modified("水温 80 ± 5 ℃，转速 2000 ± 50 r/min。"),packet:p2,book:book)
        ok(good.image != nil && good.changed.count==1,"proof produced")
        try context.accept(good,studio:s)
        ok(s.doc.zones[2].text.hasPrefix("水温") && s.doc.zones[1]==d.zones[1],"only intended zone modified")
        invalid("reject stale proposal"){try context.accept(good,studio:s)}
        s.undo();ok(s.book==book,"one undo")
        let conversation=try context.review(.init(summary:"可以把句子写短一些。",changes:[]),packet:payload,book:book)
        try context.accept(conversation,studio:s)
        ok(s.history.isEmpty && s.book==book,"advice only")
        let client=CodexTextClient();client.cancel();invalid("cancelled before launch"){_=try client.execute(payload)}
        s.codexRequest=request;s.panel = .codexEdit
        let window=NSWindow(contentRect:NSRect(x:-7400,y:-7500,width:806,height:595),styleMask:.borderless,backing:.buffered,defer:false)
        window.alphaValue=0;window.isReleasedWhenClosed=false;window.backgroundColor = .white
        let host=NSHostingView(rootView:CodexEditPanel(s:s).foregroundStyle(InkUI.ink).background(.white).preferredColorScheme(.light))
        host.safeAreaRegions=[];host.sizingOptions=[];host.frame=NSRect(x:0,y:0,width:806,height:595)
        window.contentView=host;window.orderBack(nil)
        func capture(_ name:String)async{
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds:320_000_000)
            host.displayIfNeeded()
            if let dir=ProcessInfo.processInfo.environment["LUOBI_CAPTURE"],let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds){
                host.cacheDisplay(in:host.bounds,to:rep)
                if let data=rep.representation(using:.png,properties:[:]) {try? data.write(to:URL(fileURLWithPath:dir).appendingPathComponent(name+".png"))}
            }
        }
        func click(_ x:Double,_ y:Double)async{
            func evt(_ k:NSEvent.EventType)->NSEvent{
                NSEvent.mouseEvent(with:k,location:.init(x:x,y:host.bounds.height-y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:k == .leftMouseUp ? 0:1)!
            }
            NSApp.postEvent(evt(.leftMouseUp),atStart:false)
            window.sendEvent(evt(.leftMouseDown));try? await Task.sleep(nanoseconds:300_000_000)
        }
        try? await Task.sleep(nanoseconds:300_000_000)
        await capture("CodexPick");ok(s.book==book && !s.controller.isOpen,"opening panel does not edit")
        if CommandLine.arguments.contains("--online") {
            // The process may read only this synthetic first selection.
            await click(717,555)
            await capture("CodexWait")
            for _ in 0..<360 where s.codexCheckState == "waiting" {
                try? await Task.sleep(nanoseconds:300_000_000)
            }
            await capture("CodexReply")
            ok(s.codexCheckState=="review","ready to apply: "+s.codexCheckState)
            ok(s.book==book,"online suggestion is pending user review")
            // In the test fixture a successful proposal is detected by the
            // UI's returned text and its one-step transactional change.
            await click(728,553)
            ok(s.panel==nil && s.doc.zones[1].text != d.zones[1].text && s.history.count==1,"real Codex suggestion applied")
            print("ONLINE synthetic reply:",s.doc.zones[1].text)
            ok(s.doc.zones[2]==d.zones[2] && s.chat.turns.last?.reply.kind == .external,"offline data unchanged; conversation updated")
            s.undo();ok(s.book==book,"online edit undone")
        }
        window.orderOut(nil)
        print("PASS \(n) checks")
    }
}

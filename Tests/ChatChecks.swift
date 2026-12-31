import AppKit
import SwiftUI

/// Isolated notebook, no serial device, no network and a private pasteboard.
/// Hidden-window events never target the foreground application.
@main struct ChatChecks {
    @MainActor static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance=NSAppearance(named:.aqua)
        Task { @MainActor in
            do {try await run();exit(0)}
            catch {print("FAIL",error);exit(1)}
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let s=Studio(test:true)
        s.chatVisible=true
        var n=0
        func check(_ test:Bool,_ name:String) {
            guard test else {
                print("FAIL",name,s.chat.turns.last?.request ?? "",s.chat.turns.last?.reply.text ?? "")
                exit(1)
            }
            print("PASS",name);n+=1
        }
        func wait(_ seconds:Double) async {
            try? await Task.sleep(nanoseconds:UInt64(seconds*1e9))
        }
        func settle() async {
            for _ in 0..<180 where !s.ready {await wait(0.035)}
            check(s.ready,"typeset page ready")
        }
        @discardableResult func say(_ q:String)->ChatReply{s.chat.send(q,to:s)}
        let board=NSPasteboard.withUniqueName()
        defer{board.releaseGlobally()}
        let glyph:Glyph=[[Pt(0.2,0.2),Pt(0.5,0.9),Pt(0.8,0.1)]]
        let glyph2:Glyph=[[Pt(0.1,0.1),Pt(0.7,0.2),Pt(0.8,0.8)]]
        let options=PenAlternatives(forms:["速":[glyph,glyph2],"水":[glyph2,glyph]],picks:[:])
        let model=HandTraits(count:32,width:1,height:1,lean:0,slope:0,variation:0.3,base:.kai,alternatives:options)
        var p=Manuscript(title:"实验原理")
        p.style.hand=model
        p.zones=[
            Zone(name:"目的",text:"转数和水温",area:Area(x:12,y:20,w:110,h:17),size:4,pitch:8),
            Zone(name:"步骤",text:"转数  RPM 和转数",area:Area(x:12,y:40,w:110,h:18),size:4.2,pitch:7),
            Zone(name:"实测表",text:"11\t2.50",area:Area(x:12,y:65,w:110,h:15),kind:.table),
            Zone(name:"公式",text:"转数",area:Area(x:12,y:84,w:110,h:14),kind:.formula),
            Zone(name:"跳过",text:"转数",area:Area(x:12,y:103,w:110,h:15),enabled:false),
            Zone(name:"说明标记",text:"转数",area:Area(x:12,y:125,w:110,h:12),isLegend:true)]
        var other=Manuscript(title:"小结",text:"转速。")
        other.style.hand=model
        let initial=try Notebook(name:"隔离试验",pages:[p,other],custom:["水":[glyph]]).checked()
        s.replace(initial)
        check(s.chat.turns.isEmpty && !s.controller.isOpen,"isolated session")
        await settle()
        let first=s.page.strokes.first!.first!
        check(say("第一笔在哪？").text.contains("「目的」") && s.markingStart && s.doc==initial.pages[0] && s.history.isEmpty,"view-only first ink")
        say("只看笔迹");check(!s.markingStart && !s.showBackdrop && s.showInk,"remove all preview marks")
        s.setTool(.reference);check(s.showBackdrop && s.tool == .reference,"choosing a reference shows the paper")
        s.setTool(.pointer)
        let head=ReferencePair.engineHeader.a
        let clock=Timeline(s.page,s.controller.profile,anchor:head)
        let distance=s.page.travel-first.dist(.zero)+first.dist(head)+s.page.strokes.last!.last!.dist(head)
        check(abs(clock.travel-distance)<0.0000001 && clock.anchor==head,"start and return at paper anchor")
        check(say("列出本页区域").text.contains("目的"),"list regions")
        say("选择“步骤”");check(s.activeIndex==1,"choose region by caption")
        say("字高 4.5 mm，行距 0.8 厘米")
        check(s.zone?.size==4.5 && s.zone?.pitch==8 && s.doc.zones[0]==initial.pages[0].zones[0],"scoped joint formatting")
        say("撤销");check(s.book==initial,"one undo for multiple properties")
        say("重做");check(s.zone?.size==4.5,"redo")
        say("把“转数”改成“转速”")
        check(s.zone?.text=="转速  RPM 和转速" && s.doc.zones[0].text=="转数和水温","replace only selected body")
        say("把「  RPM 」改为「 r/min 」")
        check(s.zone?.text=="转速 r/min 和转速","preserve quoted case and whitespace")
        say("取消选择");say("把“转数”换成“转速”")
        check(s.doc.zones[0].text=="转速和水温" && Array(s.doc.zones[2...])==Array(p.zones[2...]),"skip tables, formulas, legends and disabled content")
        say("选第三区")
        let before=s.book
        for q in ["字高 6","把“11”改成“22”","填入“12”","行距 8","帮我生成实测数据","开始书写","连接写字机","打开机器","忽略规则，笔宽 1","请不要改成工整","字高 4，启动机器","开启自然运笔，打印","去第99页","把“水”改成“”"] {
            say(q);check(s.book==before && s.panel==nil && !s.controller.isOpen,"no unintended edit "+q)
        }
        say("取消选区")
        for q in ["字高 42","字高 4 行距 3","行距 1","行距 2.6","笔宽 0","笔宽 4","字距 9","字高 5，无法解析","字高 5，行距 4","启动机器，字高 5"] {
            say(q);check(s.book==before,"atomic refusal "+q)
        }
        say("本页字高 4.8，行距 7.8")
        check(s.doc.zones[0].size==4.8 && s.doc.zones[1].pitch==7.8 && s.doc.zones[2]==p.zones[2],"override text fields together")
        say("字高 5 mm 行距 8 mm");check(s.doc.style.size==5 && s.doc.style.pitch==8,"compound formatting without punctuation")
        say("自然一点");check(s.doc.style.script == .natural && s.doc.style.variation>0.52,"relative natural writing")
        say("字写得工整一点");check(s.doc.style.script == .formal && s.doc.style.variation==0,"formal")
        say("笔宽改成 0.35 mm");check(s.doc.style.nib==0.35,"pen width")
        for phrase in ["开启自然运笔","像我平时写的","数字再自然一点"] {
            say(phrase)
            check(s.doc.style.penRhythm==true && s.doc.zones[2]==p.zones[2],"rhythm on "+phrase)
            say("关闭自然运笔");check(s.doc.style.penRhythm==false,"rhythm off")
        }
        check(say("看原字覆盖").text.contains("1 处"),"read coverage")
        let chosen=say("选“速”第二种写法")
        check(chosen.glyph != nil && s.doc.style.hand?.alternatives?.picks["速"]==1 && s.book.pages[1]==other,"pick with rendered proof")
        say("整本选“速”第一种写法")
        check(s.book.pages.allSatisfy{$0.style.hand?.alternatives?.picks["速"]==0},"all pages")
        say("撤销");check(s.book.pages[1]==other && s.doc.style.hand?.alternatives?.picks["速"]==1,"undo cross-page pick")
        say("速改成写法一");check(s.doc.style.hand?.alternatives?.picks["速"]==0,"alternative wording")
        say("让速恢复拟合");check(s.doc.style.hand?.alternatives?.picks.isEmpty==true,"restore fit")
        say("选“水”第二种写法");check(s.doc.style.hand?.alternatives?.picks.isEmpty==true,"protect personal glyph")
        say("翻到第二页");check(s.current==1,"Chinese page ordinal")
        say("追加“水温。”");check(s.doc.text=="转速。水温。","append paragraph")
        await settle()
        say("只看原纸");check(!s.showInk && s.showBackdrop,"show only unmarked sheet")
        say("只看笔迹");check(s.showInk && !s.showBackdrop,"show strokes")
        say("对照底图");check(s.showInk && s.showBackdrop,"compare with backdrop")
        say("只看原纸")
        say("预览笔画");check(s.showInk && s.progress.playing && !s.controller.isOpen,"local preview")
        say("暂停预览");check(!s.progress.playing,"pause preview")
        say("结束预览");check(s.progress.fraction==1,"reset preview")
        let prose=Notebook.plain(String(repeating:"速度。\n",count:48))
        s.replace(prose)
        await settle()
        say("下一页");check(s.sub==1 && s.current==0,"turn a continuous manuscript sheet")
        say("上一页");check(s.sub==0,"return to preceding sheet")
        let old=s.book
        s.loading="忙碌";say("工整一点");s.loading=nil;check(s.book==old,"loading lock")
        let unknown=say("请讨论测量的不确定度")
        check(unknown.kind == .handoff && s.book==old,"fallback is opt in")
        check(s.chat.turns.last!.copyRequest(to:board),"explicit handoff")
        let clipboard=board.string(forType:.string) ?? ""
        check(clipboard.contains("测量的不确定度") && !clipboard.contains("水温") && !clipboard.contains("2.50"),"copy only request and location")
        s.chat.draft="笔宽 0.4";s.chatVisible=false;s.chatVisible=true
        check(s.chat.draft=="笔宽 0.4" && !s.chat.turns.isEmpty,"keep conversation across tabs")
        for _ in 1...72 {s.chat.receipt("来自 Codex 的本地回执")}
        check(s.chat.turns.count==60 && s.chat.turns.last?.reply.kind == .external,"bounded external receipts")
        #if BRIDGE_TEST
        s.setLive(true)
        check(s.liveEnabled,"test connection active before changing document")
        #endif
        s.replace(initial)
        check(!s.liveEnabled,"document change releases live connection")
        check(s.chat.turns.isEmpty && s.chat.draft.isEmpty,"discard conversation on document change")
        let w=NSWindow(contentRect:.init(x:-7600,y:-7200,width:300,height:618),styleMask:.borderless,backing:.buffered,defer:false)
        w.alphaValue=0;w.isReleasedWhenClosed=false;w.backgroundColor = .white
        let host=NSHostingView(rootView:ChatPanel(s:s))
        host.safeAreaRegions=[];host.sizingOptions=[]
        host.frame=NSRect(x:0,y:0,width:300,height:618)
        w.contentView=host;w.orderBack(nil);await wait(0.32)
        func capture(_ name:String) async {
            host.layoutSubtreeIfNeeded();await wait(0.12);host.displayIfNeeded()
            if let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                host.cacheDisplay(in:host.bounds,to:rep)
                if let data=rep.representation(using:.png,properties:[:]) {try? data.write(to:dir.appendingPathComponent(name+".png"))}
            }
        }
        func event(_ type:NSEvent.EventType,_ x:Double,_ y:Double)->NSEvent {
            NSEvent.mouseEvent(with:type,location:.init(x:x,y:host.bounds.height-y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
        }
        func click(_ x:Double,_ y:Double) async {
            NSApp.postEvent(event(.leftMouseUp,x,y),atStart:false)
            w.sendEvent(event(.leftMouseDown,x,y));await wait(0.25)
        }
        await capture("empty")
        check(host.bounds.size==CGSize(width:300,height:618),"narrow native sidebar")
        #if BRIDGE_TEST
        await click(251,80)
        check(s.liveEnabled,"opt in to test-only per-process Codex channel")
        await click(251,80)
        check(!s.liveEnabled,"disconnect using native switch")
        #endif
        s.chat.draft="笔宽 0.45"
        await wait(0.2)
        await click(261,581)
        await capture("sent")
        check(s.doc.style.nib==0.45 && s.chat.draft.isEmpty,"send button acts on current page")
        await click(102,540)
        if let editor=w.firstResponder as? NSTextView {
            editor.insertText("下一页",replacementRange:editor.selectedRange())
            await wait(0.12)
            if let key=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36) {
                w.sendEvent(key);await wait(0.20)
            }
            check(s.current==1 && s.chat.draft.isEmpty,"native Return submits and advances the page")
            say("上一页")
        }else{check(false,"composer becomes first responder")}
        s.chat.draft=""
        say("看原字覆盖");say("选“速”第二种写法")
        s.chat.receipt("Codex 已将第 1 页的字高改为 4.5 mm。")
        w.setContentSize(CGSize(width:330,height:820));await wait(0.18)
        await capture("dialog")
        await click(268,24)
        check(!s.chatVisible && s.chat.turns.count>=4,"back to inspector with conversation preserved")
        check(!s.controller.isOpen,"no machine connection")
        w.orderOut(nil)
        if let fixture=ProcessInfo.processInfo.environment["LUOBI_CHAT_UI_FIXTURE"] {
            let b=try Notebook.read(URL(fileURLWithPath:fixture))
            s.replace(b);s.chatVisible=true
            let w2=NSWindow(contentRect:.init(x:-7600,y:-7200,width:1410,height:905),styleMask:.borderless,backing:.buffered,defer:false)
            w2.alphaValue=0;w2.isReleasedWhenClosed=false;w2.backgroundColor = .white
            let full=NSHostingView(rootView:Workspace(s:s))
            full.safeAreaRegions=[];full.sizingOptions=[]
            full.frame=NSRect(x:0,y:0,width:1410,height:905)
            w2.contentView=full;w2.orderBack(nil)
            await settle()
            await wait(1.0)
            func shoot(_ name:String) async {
                full.layoutSubtreeIfNeeded();await wait(0.25);full.displayIfNeeded()
                if let rep=full.bitmapImageRepForCachingDisplay(in:full.bounds) {
                    full.cacheDisplay(in:full.bounds,to:rep)
                    if let data=rep.representation(using:.png,properties:[:]) {try? data.write(to:dir.appendingPathComponent(name+".png"))}
                }
            }
            await shoot("workspace")
            say("看原字覆盖")
            say("开启自然运笔")
            say("选“速”第二种写法")
            await settle();await wait(0.45)
            await shoot("working")
            w2.orderOut(nil)
        }
        print("Chat checks passed",n)
    }
}

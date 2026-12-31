import AppKit
import SwiftUI
// Compiled with BRIDGE_TEST and PREVIEW. An invisible window runs the
// production editor. The sender is a separate, ordinary MCP/CLI process.
extension Launch {
    @MainActor func checkLive(_ host:NSHostingView<Workspace>) async {
        let s=model!,args=CommandLine.arguments
        let dir=URL(fileURLWithPath:args[2],isDirectory:true)
        func marker(_ m:String) {FileManager.default.createFile(atPath:dir.appendingPathComponent(m).path,contents:Data())}
        if args.count>=4 {
            do {s.replace(try Notebook.read(URL(fileURLWithPath:args[3])))}catch {print(error);exit(17)}
        } else {
            var book=Notebook.plain("原稿中规定冷却水出水温度为 80 ± 5 ℃。",name:"本机通信验证")
            book.pages.append(.example);s.replace(book)
        }
        s.setLive(true)
        guard s.liveEnabled else {print("No live port",s.liveNote,s.notice);exit(18)}
        marker("ready")
        var times=0
        while times<3200 {
            try? await Task.sleep(nanoseconds:50_000_000)
            times+=1
            let command=dir.appendingPathComponent("step")
            guard let step=try? String(contentsOf:command) else {continue}
            try? FileManager.default.removeItem(at:command)
            switch step {
            case "end":s.setLive(false);exit(0)
            case "new":s.replace(.plain("新文稿"));assert(!s.liveEnabled);assert(s.chat.turns.isEmpty)
            case "local":s.edit{$0.title="本人在窗口里改过"}
            case "disable":s.setLive(false)
            case "enable":s.setLive(true)
            case "modal":s.loading="检查页面"
            case "clear":s.loading=nil
            case "small":window.setFrame(.init(x:-6000,y:-5000,width:1080,height:690),display:true)
            case "clearNotice":s.notice=""
            case "start":s.chat.send("第一笔在哪？",to:s)
            case "welcome":s.chat.reset();s.showInspector=true;s.chatVisible=true
            case "prompt":s.chat.send("看原字覆盖",to:s)
            case "ask":s.chat.send("把步骤中的话整理得更像我的实验笔记，保留单位和数据",to:s)
            case "zoom":s.zoom=1.6
            case "frame":s.zoom=1
            default:
                if step.hasPrefix("capture") {
                    for _ in 0..<80 {if !s.computing && !s.checkingPrint {break};try? await Task.sleep(nanoseconds:60_000_000)}
                    host.layoutSubtreeIfNeeded()
                    try? await Task.sleep(nanoseconds:330_000_000)
                    host.displayIfNeeded()
                    if let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds){
                        host.cacheDisplay(in:host.bounds,to:rep)
                        if let image=rep.representation(using:.png,properties:[:]){
                            try? image.write(to:dir.appendingPathComponent(step+".png"))
                        }
                    }
                }
            }
            marker("done")
        }
        s.setLive(false);exit(19)
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main struct Luobi {
    @MainActor static func main() {
        Bridge.registerLive(current:LiveLink.current,focus:LiveLink.focus)
        if Bridge.runIfRequested(CommandLine.arguments){return}
        let app=NSApplication.shared
        let delegate=Launch()
        app.delegate=delegate
        app.setActivationPolicy(delegate.testing ? .accessory:.regular)
        app.appearance=NSAppearance(named:.aqua)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
final class MenuAction:NSMenuItem {
    let performBlock:()->Void
    init(_ title:String,key:String="",shift:Bool=false,block:@escaping ()->Void){
        self.performBlock=block;super.init(title:title,action:#selector(invoke),keyEquivalent:key)
        self.target=self;keyEquivalentModifierMask=shift ? [.command,.shift]:.command
    }
    required init(coder:NSCoder){fatalError("no coder")}
    @objc func invoke(){performBlock()}
}
final class Launch:NSObject,NSApplicationDelegate,NSWindowDelegate {
    var window:NSWindow!
    var model:Studio!
    var pendingURL:URL?
    var testing:Bool {
        #if PREVIEW
        return CommandLine.arguments.contains("--shots")
        #else
        return false
        #endif
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        let s=Studio(test:testing)
        model=s
        let visible=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:900)
        let width=testing ? 1410:max(1080,min(1490,visible.width*0.94))
        let height=testing ? 905:max(680,min(970,visible.height*0.93))
        let frame=NSRect(x:testing ? -6000:0,y:testing ? -5000:0,width:width,height:height)
        let window=NSWindow(contentRect:frame,styleMask:[.titled,.resizable,.miniaturizable,.closable,.fullSizeContentView],backing:.buffered,defer:false)
        self.window=window
        window.isReleasedWhenClosed=false;window.titleVisibility = .hidden;window.titlebarAppearsTransparent=true
        window.title="落笔";window.backgroundColor = .white;window.minSize=NSSize(width:1060,height:675)
        window.delegate=self
        let toolbar=NSToolbar(identifier:"app.luobi.unified");toolbar.showsBaselineSeparator=false
        toolbar.displayMode = .iconOnly;toolbar.allowsUserCustomization=false
        window.toolbar=toolbar;window.toolbarStyle = .unified
        let host=NSHostingView(rootView:Workspace(s:s))
        host.safeAreaRegions=[];host.sizingOptions=[]
        host.frame=frame;window.contentView=host
        setupMenu()
        if let url=pendingURL {pendingURL=nil;load(url)}
        // A deliberate local app launch may start a conversation on just
        // one specified file. Document content never decides connectivity.
        let argv=CommandLine.arguments
        if !testing,argv.count==3,["--chat-draft","--setup-draft"].contains(argv[1]),
           argv[2].hasPrefix("/"),argv[2].hasSuffix(".luobi") {
            let u=URL(fileURLWithPath:argv[2]).standardizedFileURL
            s.openProject(u)
            if s.file==u && s.panel==nil && s.alertText.isEmpty {
                s.viewInkOnly()
                if argv[1]=="--chat-draft" {s.setLive(true)}
                else {presentDeviceSetup(for:u)}
            }
        }
        #if PREVIEW
        if testing {
            window.alphaValue=0;window.orderBack(nil)
            Task { @MainActor in try? await Task.sleep(nanoseconds: 1_700_000_000);await self.takeShots(host) }
            return
        }
        #endif
        if !window.setFrameUsingName("LuobiMain2"){window.center()}
        window.setFrameAutosaveName("LuobiMain2")
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    // Explicit local launch only. This opens the *disconnected* setup
    // sheet, never a port, an authorization or a shared editing session.
    func presentDeviceSetup(for url:URL) {
        Task { @MainActor [weak self] in
            for _ in 0..<100 {
                guard let self,let s=self.model,s.file==url,!s.dirty,s.panel==nil,
                      s.alertText.isEmpty,s.loading==nil,s.controller.phase == .offline,
                      !s.liveEnabled,NSApp.modalWindow==nil else{return}
                if s.ready {s.show(.device);return}
                if s.result.issue != nil && !s.computing {return}
                try? await Task.sleep(nanoseconds:50_000_000)
            }
        }
    }
    func application(_ application:NSApplication,open urls:[URL]){
        guard let url=urls.first else{return}
        if window==nil {pendingURL=url;return}
        load(url)
    }
    func load(_ url:URL){
        guard !model.controller.phase.busy,model.panel==nil,model.canEdit else {
            pendingURL=url
            model.toast("先结束当前操作，再从 Codex 收件箱打开新手稿。")
            window.makeKeyAndOrderFront(nil);return
        }
        window.makeKeyAndOrderFront(nil)
        if url.pathExtension.lowercased()=="luobi"{model.openProject(url)}
        else if url.pathExtension.lowercased()=="luobipen"{model.importHandwriting(url)}
        else if url.pathExtension.lowercased()=="json"{model.importReport(from:url)}
        else if let type=UTType(filenameExtension:url.pathExtension),type.conforms(to:.image) || type.conforms(to:.pdf) {
            model.paperFrom(url)
        } else {model.textFrom(url)}
    }
    func applicationWillTerminate(_ notification:Notification){model?.setLive(false)}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        if !flag {window.makeKeyAndOrderFront(nil)};return true
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        if sender != window{return true}
        NSApp.terminate(nil);return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if testing{return .terminateNow}
        guard let model else{return .terminateNow}
        if model.controller.phase.busy || model.controller.checkingB || model.panel != nil || model.loading != nil {
            NSSound.beep();window.makeKeyAndOrderFront(nil);return .terminateCancel
        }
        if !model.askToReplace(){return .terminateCancel}
        model.controller.disconnect()
        return .terminateNow
    }
    func setupMenu(){
        let bar=NSMenu()
        func submenu(_ title:String)->NSMenu {
            let m=NSMenu(title:title),item=NSMenuItem();item.submenu=m;bar.addItem(item);return m
        }
        let app=submenu("落笔")
        app.addItem(withTitle:"关于落笔",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏落笔",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"全部显示",action:#selector(NSApplication.unhideAllApplications(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"退出落笔",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        func item(_ menu:NSMenu,_ name:String,_ key:String="",shift:Bool=false,_ callback:@escaping (Studio)->Void) {
            menu.addItem(MenuAction(name,key:key,shift:shift){[weak self] in
                guard let s=self?.model,s.panel==nil,s.canEdit else{NSSound.beep();return};callback(s)
            })
        }
        let file=submenu("文件")
        item(file,"新建…","n"){$0.show(.newBook)}
        item(file,"打开手稿…","o"){$0.openProject()}
        item(file,"导入正文…","i"){$0.getSource(false)}
        item(file,"导入印刷底图…","i",shift:true){$0.getSource(true)}
        item(file,"复制给 ChatGPT 的填表指令"){$0.copyReportPrompt()}
        item(file,"粘贴 ChatGPT 报告","v",shift:true){$0.pasteReport()}
        item(file,"打开报告 JSON…"){$0.importReport()}
        file.addItem(.separator())
        item(file,"保存","s"){$0.save()}
        item(file,"另存为…","s",shift:true){$0.save(as:true)}
        item(file,"导出整本 PDF · 仅笔迹…","e"){$0.export("pdf",backdrop:false)}
        item(file,"导出单线 SVG…","e",shift:true){$0.export("svg",backdrop:false)}
        file.addItem(.separator())
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit=submenu("编辑")
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"重做",action:Selector(("redo:")),keyEquivalent:"Z")
        edit.addItem(.separator())
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        edit.addItem(.separator())
        item(edit,"撤销页面修改","["){$0.undo()}
        item(edit,"重做页面修改","]"){$0.redo()}
        item(edit,"选择手写字体…","t"){$0.show(.faces)}
        item(edit,"个人笔迹与补字建议…"){$0.show(.writer)}
        item(edit,"从照片学习我的笔迹…","g",shift:true){$0.show(.handwriting)}
        item(edit,"保存笔迹档案…"){$0.exportHandwriting()}
        item(edit,"套用已有笔迹档案…"){$0.importHandwriting()}
        item(edit,"个人字库…","g"){$0.show(.glyphs)}
        item(edit,"问 Codex…","l",shift:true){$0.codexRequest=$0.chat.draft;$0.show(.codexEdit)}
        item(edit,"对话改稿","l"){$0.toggleChat()}
        item(edit,"智能排版…","j"){$0.show(.assistant)}
        let display=submenu("显示")
        item(display,"放大","="){$0.zoom=min(5,$0.zoom*1.25)}
        item(display,"缩小","-"){$0.zoom=max(0.65,$0.zoom/1.25)}
        item(display,"适合窗口","0"){$0.zoom=1}
        item(display,"只看要写的笔迹","b",shift:true){$0.viewInkOnly()}
        item(display,"对照原纸 / 仅笔迹","b"){$0.toggleBackdrop()}
        item(display,"显示或隐藏区域","u"){$0.displayZones.toggle()}
        item(display,"预演或暂停","r"){$0.showInk=true;$0.progress.toggle($0.timeline.total)}
        let write=submenu("设备")
        item(write,"对纸与书写…","p"){$0.show(.device)}
        item(write,"本页检查…"){$0.show(.health)}
        item(write,"Codex 收件箱…","k"){$0.show(.codex)}
        write.addItem(MenuAction("请求停止设备",key:"."){[weak self] in self?.model.controller.stop()})
        let window=submenu("窗口")
        window.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        window.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu=window
        let help=submenu("帮助")
        item(help,"落笔使用指南","?"){$0.show(.guide)}
        NSApp.mainMenu=bar
    }
    #if PREVIEW
    @MainActor func takeShots(_ host:NSHostingView<Workspace>) async {
        guard let i=CommandLine.arguments.firstIndex(of:"--shots"),CommandLine.arguments.count>i+1 else{exit(2)}
        let dir=URL(fileURLWithPath:CommandLine.arguments[i+1],isDirectory:true)
        try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let s=model!
        func wait(_ seconds:Double) async {try? await Task.sleep(nanoseconds:UInt64(seconds*1e9))}
        @MainActor func capture(_ name:String,_ v:NSView) async {
            v.layoutSubtreeIfNeeded();await wait(0.23);v.displayIfNeeded()
            if let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds){
                v.cacheDisplay(in:v.bounds,to:rep)
                if let data=rep.representation(using:.png,properties:[:]){try? data.write(to:dir.appendingPathComponent(name+".png"))}
            }
            print("shot",name,v.frame,"page",s.current,"plan",s.page.strokes.count,"thumbnails",s.thumbnails.count)
        }
        for _ in 0..<70 {if s.thumbnails.count==s.book.pages.count {break};await wait(0.15)}
        await capture("workspace",host)
        if CommandLine.arguments.contains("--short"){exit(0)}
        s.selectZone(s.doc.zones.first(where:{$0.kind == .plot})?.id);await capture("graph",host)
        s.selectPage(1);await wait(0.4);s.selectZone(s.doc.zones.last?.id);await capture("text",host)
        s.tab=1;await capture("format",host)
        s.selectPage(2);await wait(0.5)
        window.setFrame(.init(x:-5900,y:-5100,width:1080,height:690),display:true);await wait(0.15);await capture("small",host)
        s.replace(Templates.engine(sample:false));s.selectPage(2);await wait(0.4);await capture("empty",host)
        s.replace(.init(name:"手稿示例",pages:[.example]));await wait(0.5);await capture("notes",host)
        s.replace(Templates.lab());await wait(0.4);await capture("lab",host)
        exit(0)
    }
    #endif
}

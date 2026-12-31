import SwiftUI
import UniformTypeIdentifiers

struct Workspace:View {
    @ObservedObject var s:Studio
    var body:some View {
        GeometryReader {g in
            VStack(spacing:0){
                AppHeader(s:s,controller:s.controller,compact:g.size.width<1200)
                Hairline()
                HStack(spacing:0){
                    if s.showSidebar {PageRail(s:s).frame(width:g.size.width<1210 ? 217:232);Hairline(vertical:true)}
                    PaperStage(s:s)
                    if s.showInspector {
                        Hairline(vertical:true)
                        if s.chatVisible {ChatPanel(s:s).frame(width:g.size.width<1210 ? 302:330)}
                        else {Inspector(s:s).frame(width:g.size.width<1210 ? 270:294)}
                    }
                }
            }.frame(width:g.size.width,height:g.size.height)
            .overlay(alignment:.bottom){if !s.notice.isEmpty{
                Text(s.notice).font(.system(size:13,weight:.medium)).foregroundStyle(.white)
                    .padding(.horizontal,16).padding(.vertical,10).background(InkUI.ink.opacity(0.94),in:Capsule())
                    .shadow(color:.black.opacity(0.10),radius:8,y:3).padding(.bottom,70).allowsHitTesting(false)
            }}
            .overlay{if let text=s.loading {
                ZStack{Color.white.opacity(0.4);HStack(spacing:12){ProgressView().controlSize(.small);Text(text)}.padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))}
            }}
            .overlay{if s.dragOver {
                RoundedRectangle(cornerRadius:12).stroke(InkUI.blue,style:StrokeStyle(lineWidth:3,dash:[7,4])).padding(7).allowsHitTesting(false)
            }}
        }
        .onDrop(of:[UTType.fileURL],isTargeted:$s.dragOver,perform:s.drop)
        .sheet(item:$s.panel){item in StudioPanel(s:s,item:item).preferredColorScheme(.light).tint(InkUI.blue)}
        .alert("落笔",isPresented:Binding(get:{!s.alertText.isEmpty && s.panel==nil},set:{if !$0{s.alertText=""}})){Button("好"){s.alertText=""}} message:{Text(s.alertText)}
        .background(Color.white).foregroundStyle(InkUI.ink).tint(InkUI.blue)
        .environment(\.colorScheme,.light)
        .onExitCommand{if s.panel==nil {s.selectZone(nil);s.progress.reset()}}
    }
}

struct AppHeader:View {
    @ObservedObject var s:Studio
    @ObservedObject var controller:Controller
    let compact:Bool
    var body:some View {
        HStack(spacing:compact ? 4:8) {
            Color.clear.frame(width:65,height:12)
            LButton("sidebar.left",selected:!s.showSidebar){s.showSidebar.toggle()}.help("显示或收起页面")
            Menu {
                Button("新建…"){s.show(.newBook)}
                Button("打开手稿…"){s.openProject()}
                Button("保存"){s.save()}
                Button("另存为…"){s.save(as:true)}
                Button("重命名…"){s.renameBook()}
                if s.restoreAvailable {RecoveryMenu(s:s)}
                Divider()
                Button("使用说明"){s.show(.guide)}
            } label:{
                HStack(spacing:7) {
                    Text(s.book.name).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    if s.dirty {Circle().fill(InkUI.dim).frame(width:5,height:5)}
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.bold)).foregroundStyle(InkUI.dim)
                }.contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:compact ? 177:248,alignment:.leading)
            Spacer(minLength:4)
            HStack(spacing:1){
                LButton("arrow.uturn.backward",compact:true){s.undo()}.disabled(s.history.isEmpty).help("撤销页面修改")
                LButton("arrow.uturn.forward",compact:true){s.redo()}.disabled(s.redoList.isEmpty).help("重做")
            }
            Hairline(vertical:true).frame(height:18).padding(.horizontal,3)
            Menu {
                Button("选择手写字体…"){s.show(.faces)}
                Button("个人笔迹与补字建议…"){s.show(.writer)}
                Button("从照片学习我的笔迹…"){s.show(.handwriting)}
                Button("个人字库与补字…"){s.show(.glyphs)}
                Button("智能排版…"){s.show(.assistant)}
                Divider()
                Button("保存笔迹档案…"){s.exportHandwriting()}.disabled(s.book.custom.isEmpty)
                Button("套用已有笔迹档案…"){s.importHandwriting()}
            } label:{
                if compact {Image(systemName:"pencil.line")}
                else {Label("笔迹",systemImage:"pencil.line").labelStyle(.titleAndIcon)}
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("字体与个人笔迹")
            LButton("doc.viewfinder",compact ? "":"导入 PDF"){s.getSource(true)}.help("导入原版空白 PDF 作底图（仅显示不书写）")
            Menu {
                Button("复制给 ChatGPT 的填表指令"){s.copyReportPrompt()}
                Button("粘贴 ChatGPT 报告"){s.pasteReport()}
                Button("打开报告 JSON…"){s.importReport()}
                Divider()
                Button("PDF 或图片作为底图…"){s.getSource(true)}
                Button("提取文档或图片文字…"){s.getSource(false)}
                Button("打开落笔手稿…"){s.openProject()}
                Button("从 Codex 收件箱打开…"){s.show(.codex)}
            } label:{Label("导入",systemImage:"square.and.arrow.down").labelStyle(.titleAndIcon)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            LButton("square.and.arrow.down.on.square",compact ? "":"保存"){s.save()}.help("保存手稿 ⌘S")
            Menu {
                Button("整本 PDF · 仅笔迹…"){s.export("pdf",backdrop:false)}
                Button("当前页 SVG · 仅笔迹…"){s.export("svg",backdrop:false)}
                Button("当前页 PNG · 仅笔迹…"){s.export("png",backdrop:false)}
                Divider()
                Button("套写对照图 PNG · 仅供预览…"){s.export("png",backdrop:true)}
            } label:{Label("导出",systemImage:"square.and.arrow.up").labelStyle(.titleAndIcon)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(!s.ready)
            Hairline(vertical:true).frame(height:18).padding(.horizontal,5)
            LButton(s.liveEnabled ? "bubble.left.and.text.bubble.right.fill":"sparkles",compact ? "":"AI 排版",selected:s.liveEnabled || (s.chatVisible && s.showInspector)){s.toggleChat()}
                .help(s.liveEnabled ? "Codex 已连接当前手稿 · AI 排版 ⌘L":"AI 排版与对话改稿 ⌘L")
            Button {s.show(.device)} label:{
                HStack(spacing:6){
                    Circle().fill(controller.connected ? (controller.simulated ? InkUI.orange:InkUI.green):InkUI.dim).frame(width:7,height:7)
                    Text(controller.simulated ? "模拟器":controller.connected ? "GRBL":controller.phase == .offline ? "未连接":controller.phase.rawValue)
                        .font(.system(size:12,weight:.medium)).lineLimit(1)
                }
            }.buttonStyle(LBButtonStyle(boxed:true))
            LButton("scope","零点与书写",strong:true){s.show(.device)}.disabled(!s.ready)
            LButton("sidebar.right",selected:!s.showInspector){s.showInspector.toggle()}.help("显示或收起检查器")
        }.padding(.leading,6).padding(.trailing,12).frame(height:56).background(Color.white)
    }
}

struct PageRail:View {
    @ObservedObject var s:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                LBLogo().stroke(Color.white,style:StrokeStyle(lineWidth:2.3,lineCap:.round,lineJoin:.round))
                    .frame(width:25,height:25).padding(2).background(InkUI.blue.gradient,in:RoundedRectangle(cornerRadius:8))
                Text("落笔").font(.system(size:18,weight:.bold))
                Text("LUOBI").font(.system(size:9,weight:.semibold,design:.rounded)).tracking(1.05).fixedSize().foregroundStyle(InkUI.dim)
                Spacer()
                LButton("square.and.pencil",compact:true){s.show(.newBook)}.help("新建")
            }.padding(.horizontal,17).frame(height:60)
            Hairline().padding(.horizontal,15)
            HStack(spacing:7){
                Text("报告页面").font(.system(size:13,weight:.semibold))
                Text(String(s.book.pages.count)).font(.system(size:11,weight:.semibold)).foregroundStyle(InkUI.muted)
                Spacer()
                LButton("plus",compact:true){s.addPage()}.help("插入空白页")
            }.padding(.leading,18).padding(.trailing,10).frame(height:42)
            ScrollViewReader {proxy in
                ScrollView {
                    VStack(spacing:4){
                        ForEach(s.book.pages.indices,id:\.self){ i in
                            PageItem(s:s,index:i,p:s.book.pages.indices.contains(i) ? s.book.pages[i]:Manuscript()).id(i)
                        }
                    }.padding(.horizontal,10).padding(.bottom,10)
                }.onChange(of:s.current){_,i in withAnimation(.easeOut(duration:0.18)){proxy.scrollTo(i,anchor:.center)}}
            }
            Spacer(minLength:0)
            if s.restoreAvailable {
                RecoveryMenu(s:s).buttonStyle(.link).padding(12)
            }
            if s.book.sample {
                VStack(alignment:.leading,spacing:8){
                    HStack(spacing:6){Image(systemName:"flask");Text("示例数据 · 非实测")}.font(.system(size:12.5,weight:.semibold)).foregroundStyle(InkUI.orange)
                    PrimaryAction("使用空白模板","doc.badge.plus"){
                        if s.askToReplace() {
                            let index=s.current
                            let b=s.book.blankVersion()
                            s.replace(b);s.selectPage(min(index,b.pages.count-1));s.displayZones=true
                        }
                    }
                }.padding(12).background(Color(rgb:0xFFF8ED),in:RoundedRectangle(cornerRadius:11)).padding(.horizontal,12).padding(.bottom,12)
            }
            Hairline()
            HStack{
                LButton("questionmark.circle","使用帮助",compact:true){s.show(.guide)}
                Spacer();LButton("folder",compact:true){s.openProject()}.help("打开手稿")
            }.padding(.horizontal,10).frame(height:42)
        }.background(InkUI.side)
    }
}
struct PageItem:View {
    @ObservedObject var s:Studio
    let index:Int
    let p:Manuscript
    @State private var hover=false
    var body:some View {
        let picked=s.current==index
        Button{s.selectPage(index)}label:{
            HStack(spacing:11) {
                ZStack {
                    Color.white
                    if let image=s.thumbnails[index] {Image(decorative:image,scale:1).resizable().interpolation(.high).scaledToFit()}
                    else{Image(systemName:"doc").foregroundStyle(InkUI.stroke)}
                }.frame(width:35,height:49).clipShape(RoundedRectangle(cornerRadius:3))
                    .overlay{RoundedRectangle(cornerRadius:3).stroke(picked ? InkUI.blue.opacity(0.5):Color.black.opacity(0.09))}
                    .shadow(color:Color.black.opacity(0.07),radius:2,x:0,y:1)
                VStack(alignment:.leading,spacing:5) {
                    Text(p.title).font(.system(size:13,weight:picked ? .semibold:.medium)).lineLimit(1).minimumScaleFactor(0.84)
                        .foregroundStyle(picked ? InkUI.blue:InkUI.ink)
                    HStack(spacing:6){
                        Text(String(format:"%02d",index+1)).monospacedDigit()
                        Text("·")
                        if p.zones.isEmpty {Text("\(p.text.count) 字")}
                        else {Text("\(p.zones.count) 个区域")}
                    }.font(.system(size:11)).foregroundStyle(picked ? InkUI.blue.opacity(0.80):InkUI.muted)
                }
                Spacer(minLength:0)
            }.padding(.horizontal,10).frame(height:63).background(picked ? InkUI.sky:hover ? Color.black.opacity(0.035):Color.clear,in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
        .contextMenu{
            Button("在这页后插入空白页"){s.selectPage(index);s.addPage()}
            Button("重命名页面…"){s.selectPage(index);s.renameBook(page:true)}
            Button("删除页面",role:.destructive){s.selectPage(index);s.removePage()}.disabled(s.book.pages.count<=1)
        }
    }
}
extension Studio {
    func renameBook(page:Bool=false) {
        let dialog=NSAlert();dialog.messageText=page ? "页面名称":"手稿名称"
        let input=NSTextField(string:page ? doc.title:book.name)
        input.frame=NSRect(x:0,y:0,width:290,height:25);dialog.accessoryView=input
        dialog.addButton(withTitle:"确定");dialog.addButton(withTitle:"取消")
        dialog.window.initialFirstResponder=input
        if dialog.runModal() == .alertFirstButtonReturn {
            let text=String(input.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).prefix(100))
            if !text.isEmpty {if page{edit{$0.title=text}} else {mutate{$0.name=text}}}
        }
    }
}

private struct RecoveryMenu:View {
    @ObservedObject var s:Studio
    var body:some View {
        if s.pendingRecoveries.count==1,let url=s.pendingRecoveries.first {
            Button("恢复上次编辑"){s.openProject(url)}
        } else {
            Menu("恢复手稿（"+String(s.pendingRecoveries.count)+"）") {
                ForEach(s.pendingRecoveries,id: \.self) { url in
                    let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate
                    Button(date?.formatted(date:.numeric,time:.standard) ?? url.lastPathComponent){s.openProject(url)}
                }
            }
        }
    }
}

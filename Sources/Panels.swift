import SwiftUI
import AppKit
struct StudioPanel:View {
    @ObservedObject var s:Studio
    var item:Panel
    var body:some View {
        Group{
            switch item {
            case .faces:FacePanel(s:s)
            case .writer:WriterPanel(s:s)
            case .handwriting:HandPanel(s:s)
            case .device:DeviceHolder(s:s,c:s.controller)
            case .assistant:AssistantPanel(s:s)
            case .codexEdit:CodexEditPanel(s:s)
            case .glyphs:GlyphPanel(s:s)
            case .spreadsheet:DataPanel(s:s)
            case .codex:InboxPanel(s:s)
            case .newBook:NewProjectPanel(s:s)
            case .health:CheckPanel(s:s)
            case .paperTools:ScanPanel(s:s)
            case .guide,.importer:GuidePanel(s:s)
            }
        }.foregroundStyle(InkUI.ink).background(.white)
            .alert("落笔",isPresented:Binding(get:{!s.alertText.isEmpty},set:{if !$0{s.alertText=""}})){Button("好"){s.alertText=""}}message:{Text(s.alertText)}
    }
}
struct DeviceHolder:View {
    @ObservedObject var s:Studio
    @ObservedObject var c:Controller
    var body:some View {
        DeviceView(controller:c,page:s.doc,plan:s.page,background:s.background,pageName:s.pageLabel,isSample:s.book.sample,overlapNote:s.overlapNote,alignedRevision:$s.alignedRevision,onSetReference:{ref in s.edit{$0.reference=ref}},onClose:{s.panel=nil})
            .id("\(s.current)-\(s.sub)")
            .frame(width:940,height:650)
            .interactiveDismissDisabled(c.phase.busy || c.checkingB || c.phase == .handshake)
    }
}
struct ChoiceCard:View {
    var image:String
    var name:String
    var summary:String
    var action:()->Void
    @State var hover=false
    var body:some View {
        Button(action:action){
            HStack(spacing:12){
                Image(systemName:image).font(.system(size:22)).foregroundStyle(InkUI.blue).frame(width:38)
                VStack(alignment:.leading,spacing:5){
                    Text(name).font(.system(size:14,weight:.semibold))
                    Text(summary).font(.system(size:12)).foregroundStyle(InkUI.muted).lineLimit(2).multilineTextAlignment(.leading).lineSpacing(3)
                }
                Spacer(minLength:4)
            }.padding(13).frame(maxWidth:.infinity,minHeight:85).background(hover ? InkUI.sky:InkUI.side,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(hover ? InkUI.blue.opacity(0.45):InkUI.stroke))
        }.buttonStyle(.plain).onHover{hover=$0}
    }
}
struct NewProjectPanel:View {
    @ObservedObject var s:Studio
    var body:some View {
        VStack(spacing:20){
            DialogTitle(symbol:"doc.badge.plus",text:"新建手稿",detail:"从空白纸、报告模板或已有文档开始。"){s.panel=nil}
            Grid(horizontalSpacing:12,verticalSpacing:12){
                GridRow{
                    ChoiceCard(image:"flask",name:"发动机原理",summary:"7 页原始表格，9 张联动曲线。实测数据和个人信息留空。"){s.chooseSample("engine")}
                    ChoiceCard(image:"text.alignleft",name:"空白手稿",summary:"粘贴文字，按纸张尺寸自动换行、分页。"){s.chooseSample("plain")}
                }
                GridRow{
                    ChoiceCard(image:"doc.viewfinder",name:"从印刷底图开始",summary:"导入 PDF 或照片，对齐页眉，识别可填区域。"){s.panel=nil;DispatchQueue.main.async{s.getSource(true)}}
                    ChoiceCard(image:"doc.text",name:"从正文开始",summary:"提取 Word、PDF、图片和文本中的文字。"){s.panel=nil;DispatchQueue.main.async{s.selectZone(nil);s.getSource(false)}}
                }
                GridRow{
                    ChoiceCard(image:"chart.xyaxis.line",name:"发动机原理 · 示例",summary:"含非实测数据，演示从记录表到实验曲线。"){s.chooseSample("demo")}
                    ChoiceCard(image:"function",name:"伏安法 · 示例",summary:"在白纸上书写标题、分式、表格和实验曲线。"){s.chooseSample("lab")}
                }
                GridRow{
                    ChoiceCard(image:"book.pages",name:"横线手记",summary:"试用自然笔迹和段落排版。"){s.chooseSample("notes")}
                    ChoiceCard(image:"ruler",name:"100 mm 校准卡",summary:"需要检查行程比例时用废纸试写，测四角十字中心距。"){s.chooseSample("calibrate")}
                }
            }
        }.padding(24).frame(width:716)
    }
}
struct AssistantPanel:View {
    @ObservedObject var s:Studio
    @State private var proposal:Suggestion?
    @State private var thinking=false
    @State private var issue=""
    @State private var work:Task<Void,Never>?
    @State private var useModel=WritingAssistant.ready
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            DialogTitle(symbol:"sparkles",text:"智能排版",detail:"只调整当前页的排版参数，不改原文，也不控制设备。"){s.panel=nil}
            PaperPad(text:$s.assistantText,placeholder:"例如，A4 横线纸，字高 5 毫米，行距 8 毫米，字迹自然一点。",minH:82).frame(height:86).onChange(of:s.assistantText){_,_ in proposal=nil;issue=""}.disabled(thinking)
            HStack{
                ForEach(["收紧一点，尽量写在一页","A4，行距 8 mm，字高 5 mm","自然流畅，字稍大一点"],id:\.self){line in
                    Button(line){s.assistantText=line}.buttonStyle(LBButtonStyle(boxed:true,compact:true))
                }
            }.disabled(thinking)
            Toggle("使用 Apple 本机模型辅助理解",isOn:$useModel).disabled(!WritingAssistant.ready || thinking)
            if let proposal {
                VStack(alignment:.leading,spacing:8){
                    Subhead("修改预览",proposal.engine)
                    ForEach(proposal.changes,id:\.self){label in Label(label,systemImage:"checkmark").font(.system(size:13)).foregroundStyle(InkUI.blue)}
                    ForEach(proposal.notes,id:\.self){NoteLine($0,warn:true)}
                }.padding(14).background(InkUI.wash,in:RoundedRectangle(cornerRadius:10))
            }
            if !issue.isEmpty{NoteLine(issue,warn:true)}
            if !s.doc.zones.isEmpty {NoteLine("这页有独立填写区，区域字高、位置和图表设置优先。")}
            HStack{
                if thinking {ProgressView().controlSize(.small);Text("分析排版要求…").foregroundStyle(InkUI.muted)}
                Spacer()
                LButton("sparkles","预览建议",boxed:true){resolve()}.disabled(thinking || s.assistantText.isEmpty)
                LButton("checkmark","应用到本页",strong:true){
                    if let p=proposal{s.editStyle{$0=p.style};s.panel=nil}
                }.disabled(proposal?.changes.isEmpty != false || thinking)
            }
        }.padding(24).frame(width:635).onDisappear{work?.cancel()}
    }
    func resolve(){
        work?.cancel();thinking=true;issue=""
        let instruction=s.assistantText,p=s.doc,model=useModel
        work=Task { @MainActor in
            defer{thinking=false}
            do {let a=try await WritingAssistant.propose(instruction,doc:p,enableModel:model);if !Task.isCancelled {proposal=a}}
            catch{issue=error.localizedDescription}
        }
    }
}
struct ScanPanel:View {
    @ObservedObject var s:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:15){
            DialogTitle(symbol:"doc.viewfinder",text:"分析底图",detail:"检查纸张大小与印刷区域。底图不会变成笔迹。"){s.panel=nil}
            HStack(alignment:.center,spacing:21){
                ZStack{
                    InkUI.surface
                    if let image=s.background {
                        let d=s.doc.style
                        let factor=min(252/d.width,336/d.height)
                        ZStack(alignment:.topLeading){
                            Image(decorative:image,scale:1).resizable().frame(width:d.width*factor,height:d.height*factor)
                            if let scan=s.analysis {
                                ForEach(Array(scan.cells.enumerated()),id:\.offset){_,a in
                                    Rectangle().fill(InkUI.blue.opacity(0.12)).overlay(Rectangle().stroke(InkUI.blue.opacity(0.7),lineWidth:0.5))
                                        .frame(width:a.w*d.width*factor,height:a.h*d.height*factor).offset(x:a.x*d.width*factor,y:a.y*d.height*factor)
                                }
                                if let ref=scan.header {
                                    Circle().fill(InkUI.blue).frame(width:8,height:8).offset(x:ref.a.x*d.width*factor-4,y:ref.a.y*d.height*factor-4)
                                }
                            }
                        }
                    }
                }.frame(width:280,height:374).clipShape(RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:15){
                    Subhead("纸面参考","\(decimal(s.doc.style.width)) × \(decimal(s.doc.style.height)) mm")
                    if let scan=s.analysis {
                        NoteLine(scan.header==nil ? "未识别到页眉。可选纸角，或在画布点选两个参考点。":"已找到页眉候选线。请核对左侧蓝点。")
                        if let r=scan.ruling{
                            PrimaryAction("按 \(r.lines) 条横线排版","line.3.horizontal"){
                                s.editStyle{$0=r.apply($0)};s.panel=nil
                            }.disabled(!s.doc.zones.isEmpty)
                        }
                        if !scan.cells.isEmpty {
                            PrimaryAction("创建 \(scan.cells.count) 个候选填写区","tablecells",blue:true){
                                let zones=scan.zones(style:s.doc.style)
                                s.edit{$0.zones=zones};s.displayZones=true;s.panel=nil
                            }.disabled(!s.doc.zones.isEmpty || !s.doc.text.isEmpty)
                        }
                        NoteLine(s.doc.zones.isEmpty ? "请检查候选区。复杂表头、签名栏可能被误识别，可逐个删除。":"这页已有填写区，已保留原有内容。")
                    } else { ProgressView().controlSize(.small) }
                    Hairline()
                    PrimaryAction("手动框选文字区","rectangle.dashed"){s.panel=nil;s.setTool(.text)}
                    PrimaryAction("点选两个对纸点","scope"){s.panel=nil;s.setTool(.reference)}
                    if s.doc.background != nil && s.doc.zones.isEmpty {
                        PrimaryAction("校正照片透视","perspective"){s.rectify()}
                    }
                }
            }
        }.padding(22).frame(width:648).onAppear{s.analyzePaper()}
    }
}
struct CheckPanel:View {
    @ObservedObject var s:Studio
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            DialogTitle(symbol:"checklist",text:"本页检查",detail:s.pageLabel){s.panel=nil}
            let valid=s.blocked==nil && s.page.valid
            Label(s.blocked ?? (s.page.strokes.isEmpty ? "本页还没有填写内容":"本页可生成单线轨迹"),systemImage:valid ? "checkmark.circle.fill":"exclamationmark.circle.fill")
                .font(.system(size:15,weight:.semibold)).foregroundStyle(valid ? InkUI.green:InkUI.orange)
            if !s.page.missing.isEmpty{NoteLine("缺字　"+s.result.missingList,warn:true)}
            if !s.page.warnings.isEmpty {
                ScrollView{
                    VStack(alignment:.leading,spacing:5) {
                        ForEach(Array(s.page.warnings.enumerated()),id:\.offset){_,e in NoteLine(e,warn:true)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:min(105,CGFloat(s.page.warnings.count)*37))
            }
            if let note=s.overlapNote {
                NoteLine(note,warn:true)
                LButton("square.on.square","在底图上查看",boxed:true){s.showBackdrop=true;s.panel=nil}
            }
            if let box=s.page.bounds{
                Grid(alignment:.leading,horizontalSpacing:26,verticalSpacing:12){
                    GridRow{Text("笔迹范围");Text("X \(decimal(box.x))–\(decimal(box.right))　Y \(decimal(box.y))–\(decimal(box.bottom)) mm")}
                    GridRow{Text("落笔与空移");Text("\(decimal(s.page.ink/1000,2)) m  /  \(decimal(s.timeline.travel/1000,2)) m")}
                    GridRow{Text("抬笔次数");Text("\(s.page.strokes.count) 次")}
                    GridRow{Text("估计用时");Text(clockTime(s.timeline.total))}
                }.font(.system(size:13).monospacedDigit()).padding(15).frame(maxWidth:.infinity,alignment:.leading).background(InkUI.wash,in:RoundedRectangle(cornerRadius:12))
            }
            NoteLine("检查包括缺字、文字溢出、区域重叠、曲线数值和纸张边界。请另行核对底图、打印比例和实机方向。估时未计加减速及通信延迟。")
            HStack{
                LButton("pencil.tip","补字",boxed:true){s.seedGlyph=String(s.result.missingList.prefix(1));s.panel = .glyphs}
                Spacer()
                LButton("scope","对纸与书写",strong:true){s.panel = .device}.disabled(!valid)
            }
        }.padding(23).frame(width:505)
    }
}
struct GuidePanel:View {
    @ObservedObject var s:Studio
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            DialogTitle(symbol:"book",text:"落笔使用指南",detail:"本地编辑  ·  GRBL 1.1 及 BtWriter"){s.panel=nil}
            Group {
                block("01   准备报告","从空白报告开始，编辑数据表会同步更新图线。按 ⌘L 打开对话，可开启 Codex 实时连接。按 ⇧⌘L 选择要交给 Codex 润色的文字。")
                block("02   使用自己的笔迹","点「笔迹」选字体或导入本人笔记照片，按原文分行，核对后收录。个人字库可导出复用。")
                block("03   先看一次轨迹","按 ⇧⌘B 查看要写的笔迹，按 ⌘B 对照原纸。印刷底图不会写到纸上，导出的 PDF 和 SVG 也只含笔迹。示例数据仅供演示，请先选模拟器。")
                block("04   换页后重新对纸","在「零点与书写」里点「重选 A 点」，在本页选好位置后点「完成点选」。还可以直接拖动 A 标记微调。选点只改预览，实际对齐后再设零。")
                block("05   试机时先拆笔","只接纯写字机。连接前检查笔架和行程，先确认点动步长与方向。核对笔控后再试抬落、空走，用废纸试写。软件停止不能代替实体急停。")
                block("06   校准只在有偏差时做","用 100 mm 校准卡测量两个方向的十字中心距。比例误差在设备参数中修正。仅整体平移时重新对纸即可。")
            }
            HStack {
                Button("字库与许可"){if let url=Bundle.main.url(forResource:"ARPHICPL",withExtension:"TXT"){NSWorkspace.shared.activateFileViewerSelecting([url])}}.buttonStyle(.link)
                Spacer()
                LButton("","知道了",strong:true){s.panel=nil}
            }
        }.padding(24).frame(width:580)
    }
    func block(_ heading:String,_ desc:String)->some View{
        VStack(alignment:.leading,spacing:4){Text(heading).font(.system(size:14,weight:.semibold));NoteLine(desc)}
    }
}

import SwiftUI
import AppKit

private struct InboxEntry: Identifiable, Sendable {
    let id:String
    let url:URL
    let title:String
    let date:Date
    let pages:Int
    let sample:Bool
    let template:String
    var formattedDate:String {
        let f=DateFormatter();f.locale=Locale(identifier:"zh_Hans_CN")
        f.dateFormat=Calendar.current.isDateInToday(date) ? "'今天' HH:mm":"MM/dd HH:mm"
        if !Calendar.current.isDate(date,equalTo:Date(),toGranularity:.year){f.dateFormat="yyyy/MM/dd"}
        return f.string(from:date)
    }
    private struct Header:Decodable {
        struct ShortPage:Decodable {}
        let name:String
        let pages:[ShortPage]
        let sample:Bool
        let templateKey:String
    }
    static func load()throws->(entries:[InboxEntry],skipped:Int) {
        let fm=FileManager.default
        try fm.createDirectory(at:Bridge.inbox,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let urls=try fm.contentsOfDirectory(at:Bridge.inbox,includingPropertiesForKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles])
        var items=[InboxEntry](),bad=0
        for u in urls where u.pathExtension=="luobi" {
            let id=u.deletingPathExtension().lastPathComponent
            guard UUID(uuidString:id) != nil else{continue}
            do {
                let values=try u.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey])
                guard values.isRegularFile==true,values.isSymbolicLink != true else{bad+=1;continue}
                let (url,data)=try Bridge.draftData(id)
                let h=try JSONDecoder().decode(Header.self,from:data)
                let kind:String
                switch h.templateKey {
                case "engine":kind="发动机原理"
                case "lab":kind="实验报告"
                case "custom":kind="自定义"
                case "calibration":kind="校准卡"
                default:kind="手稿"
                }
                items.append(.init(id:id,url:url,title:h.name,date:values.contentModificationDate ?? .distantPast,pages:h.pages.count,sample:h.sample,template:kind))
            } catch {bad+=1}
        }
        items.sort{$0.date==$1.date ? $0.id<$1.id : $0.date>$1.date}
        return (items,bad)
    }
}
struct InboxPanel:View {
    @ObservedObject var s:Studio
    @State private var drafts=[InboxEntry]()
    @State private var selected:String?
    @State private var query=""
    @State private var refreshID=UUID()
    @State private var message=""
    @State private var running=true
    @State private var copied=""
    private var visible:[InboxEntry] {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        if q.isEmpty{return drafts}
        return drafts.filter{($0.title+" "+$0.template+" "+$0.id).localizedCaseInsensitiveContains(q)}
    }
    private var chosen:InboxEntry? {visible.first{$0.id==selected} ?? visible.first}
    private func open(_ draft:InboxEntry) {
        guard s.canEdit else{return}
        s.panel=nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12){s.openProject(draft.url)}
    }
    private func copy(_ str:String,_ key:String) {
        let pb=NSPasteboard.general;pb.clearContents()
        if pb.setString(str,forType:.string) {
            copied=key
            DispatchQueue.main.asyncAfter(deadline:.now()+2){if copied==key{copied=""}}
        }
    }
    private func prompt(_ title:String,_ body:String)->some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:4) {
                Text(title).font(.system(size:13,weight:.semibold))
                Spacer()
                LButton(copied==title ? "checkmark":"doc.on.doc",copied==title ? "已复制":"复制",selected:copied==title,compact:true){copy(body,title)}
                    .accessibilityLabel("复制"+title)
            }
            Text(body).font(.system(size:12.5)).lineSpacing(4).foregroundStyle(InkUI.muted)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }.padding(13).background(.white,in:RoundedRectangle(cornerRadius:10))
            .overlay{RoundedRectangle(cornerRadius:10).stroke(InkUI.stroke)}
    }
    private var prompts:some View {
        VStack(alignment:.leading,spacing:13) {
            Label("给 Codex 的指令",systemImage:"text.bubble")
                .font(.system(size:14,weight:.semibold))
            prompt("套用实验报告","用落笔的发动机原理空白模板，把我提供的正文和实测表填进去。缺失数据留空，检查第 3、6、7 页的曲线和表格，再打开草稿。")
            prompt("从 ChatGPT 内容建稿","用落笔把下面的报告排成 A4。正文、公式、表格和曲线分区，图表关联原表。先检查缺字和越界，给我看预览。")
            Spacer(minLength:0)
            NoteLine("复制指令到 Codex，再附上材料。修改会另存一份，落笔前由你在应用里确认。")
        }.padding(20).frame(width:288).frame(maxHeight:.infinity,alignment:.topLeading).background(InkUI.side)
    }
    private func row(_ d:InboxEntry)->some View {
        let active=d.id==chosen?.id
        return HStack(spacing:11) {
            Image(systemName:d.pages>1 ? "doc.on.doc":"doc.text")
                .font(.system(size:17,weight:.medium))
                .foregroundStyle(active ? InkUI.blue:InkUI.muted)
                .frame(width:32,height:38)
            VStack(alignment:.leading,spacing:6) {
                Text(d.title).font(.system(size:13.5,weight:.medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing:7) {
                    Text("\(d.pages) 页")
                    Text("·").foregroundStyle(InkUI.dim)
                    Text(d.template)
                    if d.sample {Text("示例 · 非实测").foregroundStyle(InkUI.orange)}
                }.font(.system(size:11.5)).foregroundStyle(InkUI.muted)
            }
            Spacer(minLength:4)
            Text(d.formattedDate).font(.system(size:11.5).monospacedDigit()).foregroundStyle(InkUI.muted)
        }.padding(.horizontal,11).frame(height:64)
            .background(active ? InkUI.sky:Color.clear,in:RoundedRectangle(cornerRadius:9))
            .contentShape(Rectangle())
            .onTapGesture(count:2){open(d)}
            .onTapGesture{selected=d.id}
            .accessibilityAddTraits(.isButton)
            .accessibilityAction{open(d)}
            .contextMenu {
                Button("打开草稿"){open(d)}
                Button("在 Finder 中显示"){NSWorkspace.shared.activateFileViewerSelecting([d.url])}
                Button("复制草稿编号"){copy(d.id,"id")}
            }
    }
    private var list:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass").foregroundStyle(InkUI.dim)
                    TextField("搜索标题、模板或草稿编号",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty {Button{query=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(InkUI.dim)}.buttonStyle(.plain)}
                }.padding(.horizontal,10).frame(height:32).background(InkUI.wash,in:RoundedRectangle(cornerRadius:8))
                LButton("arrow.clockwise",boxed:true){refreshID=UUID()}.help("刷新草稿").disabled(running)
            }
            if visible.isEmpty {
                VStack(spacing:10) {
                    if running {ProgressView().controlSize(.small)}
                    else {
                        Image(systemName:query.isEmpty ? "tray":"magnifyingglass").font(.system(size:31,weight:.regular)).foregroundStyle(InkUI.dim)
                        Text(query.isEmpty ? "还没有草稿":"没有匹配的草稿").font(.system(size:15,weight:.medium))
                        Text(query.isEmpty ? "把右侧指令交给 Codex，生成后点刷新。":"试试其他关键词。")
                            .font(.system(size:12.5)).foregroundStyle(InkUI.muted)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:4){ForEach(visible){item in row(item)}}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            if !message.isEmpty {NoteLine(message,warn:true)}
        }.padding(18).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body:some View {
        VStack(spacing:0) {
            DialogTitle(symbol:"tray.and.arrow.down",text:"Codex 草稿箱",detail:"保存在这台 Mac 上 · \(drafts.count) 份草稿"){s.panel=nil}
                .padding(.horizontal,20).padding(.vertical,16)
            Hairline()
            HStack(spacing:0){list;Hairline(vertical:true);prompts}
            Hairline()
            HStack(spacing:8) {
                LButton("folder","在 Finder 中显示",boxed:true) {
                    if let chosen {NSWorkspace.shared.activateFileViewerSelecting([chosen.url])}
                    else {NSWorkspace.shared.open(Bridge.inbox)}
                }
                if let d=chosen {
                    LButton(copied=="id" ? "checkmark":"number",copied=="id" ? "已复制编号":"复制编号"){copy(d.id,"id")}.help(d.id)
                }
                Spacer()
                LButton("arrow.up.forward.square","打开草稿",strong:true) {if let d=chosen {open(d)}}
                    .keyboardShortcut(.defaultAction).disabled(chosen==nil || !s.canEdit)
            }.padding(.horizontal,20).frame(height:62)
        }.frame(width:760,height:540).background(.white).foregroundStyle(InkUI.ink)
        .task(id:refreshID){
            running=true
            let result=await Task.detached(priority:.userInitiated){try InboxEntry.load()}.result
            if Task.isCancelled{return}
            running=false
            switch result {
            case .success(let data):
                drafts=data.entries
                if !drafts.contains(where:{$0.id==selected}){selected=drafts.first?.id}
                message=data.skipped==0 ? "":"有 \(data.skipped) 个草稿文件无法读取，请在 Finder 中检查。"
            case .failure(let e):message=e.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in refreshID=UUID()}
    }
}

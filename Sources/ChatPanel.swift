import AppKit
import SwiftUI

struct ChatReply {
    enum Kind {case information,edited,warning,handoff,external}
    var text:String
    var kind:Kind = .information
    var shortcuts:[String]=[]
    var glyph:Glyph?
    var unit=1.0
    var nib=0.03
    init(_ text:String,_ kind:Kind = .information,_ shortcuts:[String]=[]) {
        self.text=text;self.kind=kind;self.shortcuts=shortcuts
    }
}

struct ChatTurn:Identifiable {
    let id=UUID()
    let request:String
    let reply:ChatReply
    let context:String
    func copyRequest(to board:NSPasteboard)->Bool {
        guard reply.kind == .handoff,!request.isEmpty else{return false}
        let prompt="请在落笔当前手稿中处理以下请求（\(context)）。只编辑手稿，保留实测数据，不操作写字机。\n"+request
        board.clearContents()
        return board.setString(prompt,forType:.string)
    }
}

/// Session-local only. Studio owns the conversation so the inspector can be
/// swapped out without losing a draft. A document replacement clears it.
final class ChatHistory:ObservableObject {
    @Published private(set) var turns=[ChatTurn]()
    @Published var draft=""
    func reset(){turns.removeAll();draft=""}
    private func append(_ turn:ChatTurn) {
        if turns.count>=60 {turns.removeFirst(turns.count-59)}
        turns.append(turn)
    }
    func conversation(_ request:String,_ response:String) {
        let message=turns.last?.request==request && turns.last?.reply.kind == .handoff ? "":request
        append(.init(request:message,reply:ChatReply(response,.external),context:""))
    }
    func receipt(_ text:String) {
        guard !text.isEmpty else{return}
        append(.init(request:"",reply:ChatReply(String(text.prefix(1200)),.external),context:""))
    }
}

struct ChatPanel:View {
    @ObservedObject var s:Studio
    var body:some View {ChatSide(s:s,history:s.chat)}
}

extension ChatHistory {
    @discardableResult func send(_ input:String,to s:Studio)->ChatReply {
        let request=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !request.isEmpty else{return ChatReply("写一句想做的事。")}
        let context="第 \(s.current+1) 页"+(s.activeIndex.map{"，第 \($0+1) 区"} ?? "")
        let reply:ChatReply
        if request.count>1200 || request.utf8.count>8192 {
            reply=ChatReply("本机指令请控制在 1200 字以内。正文可粘贴到检查器。",.warning)
        }else if !s.canEdit || s.panel != nil {
            reply=ChatReply("当前操作尚未结束，手稿没有改动。稍后再试。",.warning)
        }else {
            reply=ChatEditor(s:s).run(request)
        }
        append(.init(request:String(request.prefix(1200)),reply:reply,context:context))
        return reply
    }
}

/// Each mutating instruction must match in full. A sentence with an unknown
/// clause cannot partially apply an earlier clause. No network or serial API.
private struct ChatEditor {
    let s:Studio
    var page:String {"第 \(s.current+1) 页"}
    private static let number="[零一二两三四五六七八九十百0-9]+"
    private static func ordinal(_ raw:String)->Int? {
        if let n=Int(raw){return n}
        if raw=="一百" {return 100}
        let digits=Array("零一二三四五六七八九")
        let chars=Array(raw.replacingOccurrences(of:"两",with:"二"))
        if chars.count==1,let c=chars.first {return c=="十" ? 10:digits.firstIndex(of:c)}
        guard let i=chars.firstIndex(of:"十"),i<2,chars.count<=i+2 else{return nil}
        let tens=i==0 ? 1:digits.firstIndex(of:chars[0])
        let ones=i+1==chars.count ? 0:digits.firstIndex(of:chars[i+1])
        guard let a=tens,let b=ones else{return nil}
        return a*10+b
    }
    private static func match(_ value:String,_ pattern:String)->[String]? {
        guard let re=try? NSRegularExpression(pattern:"\\A(?:"+pattern+")\\z"),
              let result=re.firstMatch(in:value,range:NSRange(value.startIndex...,in:value)) else{return nil}
        return (0..<result.numberOfRanges).map {i in
            guard let r=Range(result.range(at:i),in:value) else{return ""}
            return String(value[r])
        }
    }
    private func changed(_ text:String)->ChatReply {ChatReply(text,.edited)}
    private func warn(_ text:String,_ examples:[String]=[])->ChatReply {ChatReply(text,.warning,examples)}
    private func info(_ text:String,_ examples:[String]=[])->ChatReply {ChatReply(text,.information,examples)}
    private func isBody(_ z:Zone)->Bool {z.enabled && z.kind == .text && !z.isLegend}
    private func context(_ z:Zone)->String {"「"+String(z.name.prefix(32))+"」"}

    func run(_ raw:String)->ChatReply {
        var source=raw.trimmingCharacters(in:CharacterSet(charactersIn:" 。！!？?\n\t"))
        for prefix in ["麻烦","请","帮我","给我"] where source.hasPrefix(prefix) {
            source=String(source.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces)
        }
        // Preserve spaces, case and punctuation inside quoted manuscript text.
        let quoted = #"["“「『‘']([^"”」』’']+)["”」』’']"#
        if let m=Self.match(source,#"(本页|整页|当前页|本区)?\s*(?:把|将)?\s*"# + quoted + #"\s*(?:都|全部)?(?:改成|改为|替换成|替换为|换成)\s*"# + quoted) {
            return write(find:m[2],value:m[3],mode:m[1])
        }
        if let m=Self.match(source,#"(填入|写入|输入|追加|添加)(?:正文|内容|文字)?\s*"# + quoted) {
            return write(find:nil,value:m[2],mode:m[1])
        }
        if let m=Self.match(source,#"(?:排入|自动填入|批量填入)[:：]\s*(.+)"#) {
            let n=s.autoFillZones(from:m[1])
            return n>0 ? changed("已排入 \(n) 处自然手写内容。"):warn("没有可排入的文字。")
        }
        let q=source.folding(options:.widthInsensitive,locale:nil).lowercased()
            .filter{!$0.isWhitespace}.replacingOccurrences(of:"㎜",with:"mm")
        switch q {
        case "自动识别空位","识别空位","识别表格","识别填写区":
            guard s.background != nil else{return warn("当前页还没有 PDF 底图，请先点顶部「导入 PDF」。")}
            s.autoDetectZones();return info("正在识别底图中的填写空位…")
        case "一键排版","自动适配","适配本页","自动排版":
            s.fitPage();return changed("已自动适配本页文字大小与换行。")
        case "撤销","撤回","撤销上一步","撤回上一步","退一步","撤销刚才的修改","undo":
            guard !s.history.isEmpty else{return info("还没有可撤销的手稿修改。")}
            s.undo();return info("已撤销上一次修改。现在是\(page)。",["重做"])
        case "重做","恢复上一步","redo":
            guard !s.redoList.isEmpty else{return info("没有可重做的修改。")}
            s.redo();return changed("已恢复刚才撤销的修改。")
        case "下一页","翻一页","往后翻一页","往后翻","下页","翻到下一页":return turn(1)
        case "上一页","往前翻一页","往前翻","上页","翻到上一页":return turn(-1)
        case "首页","第一页","回到首页","封面":return go(0)
        case "最后一页","末页","尾页":return go(s.book.pages.count-1)
        case "区域","分区","选区","列出区域","列出本页区域","列出分区","看本页区域","本页有哪些区域","当前页有哪些区域","有哪些区域","查看分区","本页区域","本页分区","列出本页分区":
            return listZones()
        case "显示区域","显示分区","显示填写区","显示区域边界","显示选区":
            s.displayZones=true;return info("已显示本页填写范围。",["列出本页区域","隐藏区域"])
        case "隐藏区域","隐藏分区","隐藏区域边界":s.displayZones=false;return info("已隐藏区域边界。")
        case "取消选区","取消选择","取消选中","退出选区","取消区域选择":
            s.selectZone(nil);return info("已取消选区。接下来的文字修改作用于当前页。")
        case "上一区","上一个区域","上个区域":return select((s.activeIndex ?? s.doc.zones.count)-1)
        case "下一区","下一个区域","下个区域":return select((s.activeIndex ?? -1)+1)
        case "框选文字区","新建文字区","添加文字区","框选文字区域":
            s.setTool(.text);return info("已选文字工具。请在纸面拖出新区域。")
        case "查看原字覆盖率","我的原字覆盖率","原字覆盖","原字覆盖率","看原字覆盖","看原字覆盖率","看看原字覆盖率","看看我的原字覆盖率","看原字","补字建议","查看补字建议","哪些字需要补","缺哪些字":
            return coverage()
        case "打开补字建议","打开个人笔迹","对比补字写法":s.show(.writer);return info("已打开个人笔迹与补字建议。")
        case "预览","预演","预览笔画","预览本页","预演本页","播放","播放笔画","播放预览","开始预览","重新预览","继续预览","看看效果":
            guard s.ready else{return warn(s.result.issue ?? "正在排版，请稍后再预览。")}
            guard !s.page.strokes.isEmpty,s.timeline.total>0 else{return info("本页还没有可预览的笔画。",["列出本页区域"])}
            s.showInk=true
            if q != "继续预览" {s.progress.reset()}
            if !s.progress.playing {s.progress.toggle(s.timeline.total)}
            return info("正在画布上预演\(page)的 \(s.page.strokes.count) 笔。",["暂停预览","结束预览"])
        case "暂停预览","暂停预演","暂停播放":s.progress.stop();return info("已暂停画布预演。",["继续预览"])
        case "停止预览","停止预演","结束预览","结束预演":s.progress.reset();return info("已恢复完整页面。")
        case "第一笔在哪","第一笔在哪儿","第一笔在哪里","第一笔写在哪","第一笔落在哪","从哪里开始写","从哪开始写","起笔点","起笔点在哪","起笔点在哪里","看起笔点","查看起笔点","看第一笔","怎么对纸","对纸点在哪","页眉怎么对齐":
            do{return info(try s.showFirstInk(),["只看笔迹","对照原纸"])}
            catch{return warn(error.localizedDescription)}
        case "只看原纸","显示原纸","只看底图","隐藏笔迹":
            s.markingStart=false;s.showInk=false;s.showBackdrop=true;s.progress.reset();return info("已隐藏笔迹。",["显示笔迹"])
        case "显示笔迹","对照原纸","对照底图":
            s.markingStart=false;s.showInk=true;s.showBackdrop=true;return info("已显示底图和笔迹。")
        case "只看笔迹","隐藏底图","只看手写","只写手写部分","只写手写的部分","只写字","不要底图","不写底图","不要写底图","不要写底色","只写笔迹","仅笔迹":
            s.viewInkOnly();return info("画布只显示要写的笔迹。印刷文字、页眉和表格线不会发送到机器。",["对照底图"])
        case "检查本页","检查排版","检查当前页","检查一下","排版检查":
            guard s.ready else{return warn(s.result.issue ?? "还在排版，请稍后再检查。")}
            if let issue=s.blocked ?? s.overlapNote {return warn(issue)}
            return info(s.page.strokes.isEmpty ? "本页尚无笔画。":"\(page)共 \(s.page.strokes.count) 笔，预计 \(clockTime(s.timeline.total))。当前没有排版警告。",["预览笔画"])
        case "当前页","本页","我在哪一页","现在第几页","看本页设置","查看设置","当前设置":
            return describe()
        case "帮助","怎么用","你能做什么","指令","示例","能做什么":
            return info("可说「去第 2 页」「选第 3 区」「字高 4.5，行距 7」「把“原文”改成“新文”」「选“速”第二种写法」。未选区时默认编辑本页。",["列出本页区域","看原字覆盖"])
        default:break
        }
        if let m=Self.match(q,"(?:转到|翻到|切换到|跳到|到|去|打开|切到|跳转到)?第?("+Self.number+")页"),let n=Self.ordinal(m[1]),n>=0 {return go(n-1)}
        if let m=Self.match(q,#"(整本|全册|全书|本页|当前页)?(?:选|选择|选用|把|将|用)?["“「『‘']?(\p{Han})["”」』’']?(?:字)?(?:选|选择|用|换成|改成|改为|用上|使用|的|换回|恢复)?(?:ai)?(?:第)?([一二12])(?:种|个)?(?:写法|字形|方案)"#) {
            return pick(m[2],value:["一","1"].contains(m[3]) ? 0:1,scope:m[1])
        }
        if let m=Self.match(q,#"(整本|全册|全书|本页|当前页)?(?:选|选择|把|将|让)?["“「『‘']?(\p{Han})["”」』’']?(?:字)?(?:用|换成|改成|改为|恢复|换回|还原为|恢复为|恢复到)(?:默认|拟合|拟合补字|默认写法|拟合写法)"#) {
            return pick(m[2],value:nil,scope:m[1])
        }
        if let m=Self.match(q,#"(整本|全册|全书|本页|当前页)?(?:选|选择|选用|把|将|用)?["“「『‘']?(\p{Han})["”」』’']?(?:字)?(?:选|选择|用|换成|改成|改为|使用|的)?(?:ai)?写法([一二12])"#) {
            return pick(m[2],value:["一","1"].contains(m[3]) ? 0:1,scope:m[1])
        }
        if let m=Self.match(q,"(?:选择|选中|选|打开|切到|定位到|切换到|去)?(?:第)?("+Self.number+")(?:个)?(?:填写区|区域|分区|区)"),let i=Self.ordinal(m[1]),i>=0 {return select(i-1)}
        if let m=Self.match(q,"(?:选择|选中|选|打开|定位到)?(?:区域|分区|填写区)("+Self.number+")"),let i=Self.ordinal(m[1]),i>=0 {return select(i-1)}
        if let m=Self.match(q,#"(?:选择|选中|选|定位到|切换到)(?:区域|分区|填写区)?["“「『‘']?([^"”」』’']{1,100})["”」』’']?"#) {
            let title=m[1]
            let options=s.doc.zones.indices.filter { i in
                let z=s.doc.zones[i],name=z.name.lowercased().filter{!$0.isWhitespace}
                return name==title || z.kind.rawValue==title || (title=="表格" && z.kind == .table) || (title=="曲线" && z.kind == .plot)
            }
            if options.count==1,let i=options.first {return select(i)}
            if options.count>1 {return warn("有多个匹配区域，请按编号选。",options.prefix(3).map{"选第 \($0+1) 区"})}
        }
        if let answer=format(q){return answer}
        if ["实机","启动机器","开机","连接写字机","开始书写","开始写字","写字机","写到纸上","发给机器","落笔测试","点动","空走","提笔","抬笔","停机","急停","直接打印","gcode","g-code","grbl"].contains(where:q.contains) {
            return warn("对话栏只改手稿。实机的对纸、试笔与书写请在「零点与书写」中手动确认。")
        }
        if ["编造","编一组","虚构","假数据","伪造","凑数据","随便填","模拟实测","生成实测","补全实测"].contains(where:q.contains) {
            return warn("我不会替你编造实验读数。请在数据表里粘贴实测记录，缺测位置可以留空。")
        }
        return ChatReply("这句需要进一步理解。要改正文，可以先选好发给 Codex 的文字。手稿还没改动。",.handoff)
    }

    private func turn(_ step:Int)->ChatReply {
        if s.ready && s.result.pages.indices.contains(s.sub+step) {
            s.turn(step)
            return info("已到\(page)的第 \(s.sub+1) / \(s.result.pages.count) 张。")
        }
        return go(s.current+step)
    }
    private func go(_ i:Int)->ChatReply {
        guard s.book.pages.indices.contains(i) else{return warn("这本手稿共有 \(s.book.pages.count) 页。请指定已有页码。")}
        if s.current != i || s.sub != 0 {s.selectPage(i)}
        return info("已到\(page)「\(String(s.doc.title.prefix(40)))」。",s.doc.zones.isEmpty ? ["看本页设置"]:["列出本页区域"])
    }
    private func listZones()->ChatReply {
        let zones=s.doc.zones
        if zones.isEmpty {return info("本页是连续正文，可以直接调整字号或替换文字。",["看本页设置","框选文字区"])}
        let lines=zones.prefix(12).enumerated().map {i,z in
            "\(i+1)　"+String(z.name.prefix(20))+" · "+z.kind.rawValue+(z.enabled ? "":"（已跳过）")
        }
        let note=zones.count>12 ? "\n其余区域可在上方的选区菜单中查看。":""
        return info("\(page)共 \(zones.count) 个区域。\n"+lines.joined(separator:"\n")+note,["选第 1 区","显示区域"])
    }
    private func select(_ i:Int)->ChatReply {
        guard s.doc.zones.indices.contains(i) else{return warn("本页有 \(s.doc.zones.count) 个区域。",["列出本页区域"])}
        let z=s.doc.zones[i]
        s.selectZone(z.id);s.chatVisible=true;s.displayZones=true
        let note=isBody(z) ? "改字高、行距和文字只会影响这个区域。":z.enabled ? "文字替换不会改动这里的内容。":"该区域已设为跳过。"
        return info("已选中第 \(i+1) 区\(context(z))。"+note,["取消选区"])
    }
    private func describe()->ChatReply {
        let f=s.doc.style,z=s.zone
        let size=z?.size ?? f.size,pitch=z?.pitch ?? f.pitch
        let name=z.map(context) ?? String(s.doc.title.prefix(36))
        return info("\(page) · \(name)\n字高 \(decimal(size,2)) mm，行距 \(decimal(pitch,2)) mm。页面笔迹为\(f.script.rawValue)，笔宽 \(decimal(f.nib,2)) mm。")
    }
    private func coverage()->ChatReply {
        let data=WritingCoverage(s.book)
        guard data.total>0 else{return info("本册没有可统计的正文汉字。表格、公式和曲线不计入。")}
        let ratio=Int((100*Double(data.matched)/Double(data.total)).rounded())
        let extras=data.proposed.isEmpty ? "":("\n可优先补写「"+String(data.proposed.prefix(8))+"」。")
        return info("本册正文有 \(data.total) 个汉字，其中 \(data.matched) 处有本人原字，覆盖率 \(ratio)%。按出现次数统计。"+extras,["打开补字建议"])
    }
    private func write(find:String?,value:String,mode:String)->ChatReply {
        var doc=s.doc
        let whole=["整页","当前页","本页"].contains(mode)
        if mode=="本区" && s.zone==nil {return warn("请先选一个文字区。",["列出本页区域"])}
        if find==value {return info("新旧文字相同，已保留原稿。")}
        let append=["追加","添加"].contains(mode)
        let indexes: [Int]
        if let i=s.activeIndex,!whole {
            guard isBody(doc.zones[i]) else{return warn("当前选区不是可写的正文。请选择启用的文字区。",["列出本页区域","取消选区"])}
            indexes=[i]
        }else {indexes=doc.zones.indices.filter{isBody(doc.zones[$0])}}
        if !doc.zones.isEmpty && (indexes.isEmpty || (find==nil && indexes.count != 1)) {
            return warn("请先选择一个可填写的文字区。表格、公式和图线会保持原样。",["列出本页区域"])
        }
        let target=whole || s.zone==nil ? page:page+(s.zone.map(context) ?? "")
        var count=0,tooLong=false
        func update(_ text:inout String) {
            if let old=find {
                let n=text.components(separatedBy:old).count-1
                guard n>0 else{return}
                guard text.utf8.count+n*(value.utf8.count-old.utf8.count)<=250_000 else {tooLong=true;return}
                count+=n;text=text.replacingOccurrences(of:old,with:value)
            }else if append || text.isEmpty {
                text+=value;count+=1
            }
        }
        if doc.zones.isEmpty {update(&doc.text)}
        else {for i in indexes {update(&doc.zones[i].text)}}
        guard !tooLong,doc.allText.count<=50_000,
              s.book.pages.reduce(0,{$0+$1.allText.utf8.count})-s.doc.allText.utf8.count+doc.allText.utf8.count<=1_000_000
        else{return warn("替换后正文过长，未修改。请分到多页。")}
        guard count>0 else{return warn(find==nil ? "这里已有内容。可用「追加“新文”」或「把“原文”改成“新文”」。":"在\(target)的正文里找不到这段原文。请核对标点和空格。")}
        s.edit{$0=doc}
        return changed(find != nil ? "\(target)已替换 \(count) 处文字。":"\(target)已"+(append ? "追加":"填入")+"\(value.count) 个字符。")
    }
    private func pick(_ key:String,value:Int?,scope:String)->ChatReply {
        let all=["整本","全册","全书"].contains(scope)
        if s.book.custom[key]?.isEmpty==false || (!all && s.doc.personal[key]?.isEmpty==false) {
            return info("「\(key)」已有本人原字，会优先保留。")
        }
        var book=s.book,applied=0,eligible=0
        for i in book.pages.indices where all || i==s.current {
            var f=book.pages[i].style
            guard book.pages[i].personal[key]?.isEmpty != false,
                  f.usePersonal != false,f.useTraits != false,
                  let hand=f.hand,hand.base == (f.face ?? .kai),
                  let options=hand.alternatives,options.forms[key]?.count==2 else{continue}
            eligible+=1
            if options.picks[key]==value {continue}
            f.hand?.alternatives?.picks[key]=value
            book.pages[i].style=f;applied+=1
        }
        guard eligible>0 else{return warn("没有可切换的「\(key)」写法。请先套用含候选的笔迹档案，并启用个人字库和风格。",["打开补字建议"])}
        let name=value.map{$0==0 ? "AI 写法一":"AI 写法二"} ?? "拟合补字"
        let range=all ? "\(eligible) 页":page
        if applied>0 {
            if all {s.thumbnails.removeAll()}
            s.mutate(refreshNow:true){$0=book}
        }
        let note=value==nil ? "":"请核对是否有错笔。"
        var reply=ChatReply("\(range)的「\(key)」"+(applied>0 ? "已改用":"仍使用")+name+"。"+note,applied>0 ? .edited:.information)
        let style=book.pages[s.current].style
        if let c=key.first,let options=style.hand?.alternatives,options.forms[key] != nil,options.picks[key]==value,
           s.doc.personal[key]==nil,style.usePersonal != false,style.useTraits != false,style.hand?.base==(style.face ?? .kai) {
            let sz=style.size
            let slot=GlyphSlot(char:c,at:.zero,width:sz,size:sz,index:0,box:Area(x:0,y:0,w:sz,h:sz))
            reply.glyph=renderSlot(slot,style:style,personal:s.book.custom,variantIndex:0)
            reply.unit=sz;reply.nib=style.nib
        }
        return reply
    }
    private func format(_ query:String)->ChatReply? {
        var q=query
        let explicit=["整页","本页","当前页","这一页"].first(where:q.hasPrefix)
        if let prefix=explicit {q=String(q.dropFirst(prefix.count))}
        if q.hasPrefix("本区") {
            guard s.zone != nil else{return warn("请先选择文字区。",["列出本页区域"])}
            q=String(q.dropFirst(2))
        }
        q=q.replacingOccurrences(of:#"([0-9](?:mm|毫米|厘米|cm)?)(?=字高|字号|字距|行距|笔宽|笔粗|线宽)"#,with:"$1,",options:.regularExpression)
        let pieces=q.components(separatedBy:CharacterSet(charactersIn:",，、;；")).filter{!$0.isEmpty}
        guard !pieces.isEmpty,pieces.count<=6 else{return nil}
        var doc=s.doc
        var style=doc.style
        let zone=explicit==nil ? s.zone:nil
        var height:Double?,pitch:Double?
        var notes=[String]()
        let measurement = #"(?:把|将)?(字高|字号|字距|行距|笔宽|笔粗|线宽)(?:设成|设置成|设为|设置为|调成|调到|改为|改到|改成|用|为|到|是|=)?([0-9]+(?:\.[0-9]+)?|\.[0-9]+)(毫米|mm|厘米|cm)?"#
        for piece in pieces {
            if let m=Self.match(piece,measurement),let number=Double(m[2]) {
                let n=number*(["厘米","cm"].contains(m[3]) ? 10:1)
                guard n.isFinite else{return warn("尺寸超出范围，请用毫米输入。")}
                switch m[1] {
                case "字高","字号":height=n
                case "行距":pitch=n
                case "字距":style.gap=n
                default:style.nib=n
                }
            }else if let m=Self.match(piece,#"(?:把)?(?:字|字号|字高|文字)?(?:调|写|再|变|缩|放)?(大|小)(?:一点|些|点)"#) {
                height=((height ?? zone?.size ?? style.size)+(m[1]=="大" ? 0.3 : -0.3))
            }else if let m=Self.match(piece,#"行距(?:再|调|加|减)?(大|小|宽|窄|紧|松)(?:一点|些|点)"#) {
                pitch=((pitch ?? zone?.pitch ?? style.pitch)+(["大","宽","松"].contains(m[1]) ? 0.5 : -0.5))
            }else if let m=Self.match(piece,#"(?:笔|笔迹|笔画|线条)(?:再|调)?(细|粗)(?:一点|些|点)"#) {
                style.nib+=(m[1]=="粗" ? 0.05 : -0.05)
            }else if let m=Self.match(piece,#"(?:把)?(?:字|笔迹|字迹|文字)?(?:写得|写的|写|调得|调成|换成|改成|用)?(?:更|再)?(自然|工整|流畅|整齐|端正)(?:一点|些|点|一些|手写|笔迹|风格)?"#) {
                let script:ScriptStyle=m[1]=="自然" ? .natural:m[1]=="流畅" ? .flowing:.formal
                style.variation=script == .natural && style.script == .natural ? min(1,style.variation+0.10):script.spread
                style.script=script
            }else if ["开启自然运笔","打开自然运笔","启用自然运笔","自然运笔","像我平时写的","像我平时写的字","数字再自然一点","数字自然一点","数字更自然一点","数字再自然点","数字写得自然一点","关闭自然运笔","停止自然运笔","关掉自然运笔"].contains(piece) {
                style.penRhythm = !["关闭自然运笔","停止自然运笔","关掉自然运笔"].contains(piece)
                notes.append((style.penRhythm==true ? "已开启":"已关闭")+"自然运笔。只影响正文、标点和数字，保留表格精度。")
            }else{return nil}
        }
        guard (0.15...1.5).contains(style.nib),(0...8).contains(style.gap) else{return warn("笔宽范围为 0.15 至 1.5 mm，字距为 0 至 8 mm。未修改手稿。")}
        if let n=height,!(2.5...22).contains(n) {return warn("字高应在 2.5 至 22 mm 之间。未修改手稿。")}
        if let n=pitch,!(2.5...40).contains(n) {return warn("行距应在 2.5 至 40 mm 之间。未修改手稿。")}
        var report=[String]()
        if height != nil || pitch != nil {
            if let z=zone,!isBody(z) {return warn("当前选区不是可写的文字区。若要调整整页正文，请先取消选区。",["取消选区"])}
            let indexes=zone==nil ? doc.zones.indices.filter{isBody(doc.zones[$0])}:[s.activeIndex].compactMap{$0}
            if !doc.zones.isEmpty && indexes.isEmpty {return warn("本页没有可调整的正文区。数据表和图线不受影响。")}
            if let pitch {
                let minimum=height ?? indexes.compactMap{doc.zones[$0].size ?? style.size}.max() ?? style.size
                guard pitch>=minimum else{return warn("行距不能小于字高 \(decimal(minimum,2)) mm。未修改手稿。")}
            }
            if zone==nil {
                if let n=height {
                    guard n<=min(style.width,style.height)*0.42 else{return warn("这个字高超过当前纸张能容纳的范围。")}
                    style.size=n
                }
                style.pitch=max(style.size,pitch ?? style.pitch)
            }
            for i in indexes {
                var z=doc.zones[i]
                if let n=height {z.size=n}
                if let n=pitch {z.pitch=n}
                let sz=z.size ?? style.size
                if (z.pitch ?? style.pitch)<sz {z.pitch=sz}
                doc.zones[i]=z
            }
            if let n=height {report.append("字高 \(decimal(n,2)) mm")}
            if let n=pitch {report.append("行距 \(decimal(n,2)) mm")}
            let target=zone.map(context) ?? "正文"
            notes.insert(target+"已设为"+report.joined(separator:"、")+"。",at:0)
            if indexes.contains(where:{doc.zones[$0].fit}) {notes.append("放不下时会自动缩小。")}
        }
        if style.gap != s.doc.style.gap {notes.append("字距 \(decimal(style.gap,2)) mm。")}
        if style.nib != s.doc.style.nib {notes.append("笔宽 \(decimal(style.nib,2)) mm，用于预览和导出。")}
        if style.script != s.doc.style.script || style.variation != s.doc.style.variation {
            notes.append("整页笔迹改为\(style.script.rawValue)，自然变化 \(Int((style.variation*100).rounded()))%。")
        }
        style.normalize();doc.style=style
        guard doc != s.doc else{return info("当前已经是这个设置，未修改手稿。")}
        s.edit{$0=doc}
        return changed(page+" · "+notes.joined())
    }
}

private struct ChatSide:View {
    @ObservedObject var s:Studio
    @ObservedObject var history:ChatHistory
    @FocusState private var typing:Bool
    @State private var showPrivacy=false
    @State private var clear=false
    private let privacy="开启后，这台 Mac 上的 Codex 可读取并编辑当前手稿。换稿会自动断开，连接不能操作写字机。"
    private var disabled:Bool {!s.canEdit || s.panel != nil}
    private var prompt:String {history.draft.trimmingCharacters(in:.whitespacesAndNewlines)}
    private func askCodex(_ text:String){
        guard !disabled else{return}
        s.codexRequest=String(text.prefix(1200));s.show(.codexEdit)
    }
    private func send(_ request:String) {
        guard !disabled else{return}
        history.send(request,to:s)
    }
    private func submit() {
        guard !prompt.isEmpty,!disabled else{return}
        let message=prompt
        if message.count<=1200 && message.utf8.count<=8192 {history.draft=""}
        send(message);typing=true
    }
    private var top:some View {
        HStack(spacing:8) {
            Image(systemName:"bubble.left.and.text.bubble.right").font(.system(size:16,weight:.medium)).foregroundStyle(InkUI.blue)
            Text("对话改稿").font(.system(size:15,weight:.semibold))
            Spacer(minLength:3)
            if !history.turns.isEmpty {
                LButton("trash",compact:true){clear=true}
                    .help("清空这份手稿的本机对话").accessibilityLabel("清空对话")
                    .confirmationDialog("清空本机对话？",isPresented:$clear) {
                        Button("清空对话",role:.destructive){history.reset()}
                        Button("取消",role:.cancel){}
                    } message: {Text("手稿和撤销记录会保留。")}
            }
            LButton("slider.horizontal.3","检查器",boxed:true,compact:true){s.chatVisible=false}
                .help("返回内容与笔迹设置")
        }.padding(.horizontal,15).frame(height:52)
    }
    private var connection:some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:6) {
                    Circle().fill(s.liveEnabled ? InkUI.green:InkUI.dim.opacity(0.65)).frame(width:7,height:7)
                    Text("Codex 实时连接").font(.system(size:12.5,weight:.semibold))
                    Button {showPrivacy.toggle()} label:{
                        Image(systemName:"info.circle").foregroundStyle(InkUI.muted)
                    }.buttonStyle(.plain).help(privacy).accessibilityLabel("连接权限说明")
                    .popover(isPresented:$showPrivacy,arrowEdge:.bottom){
                        Text(privacy).font(.system(size:12.5)).lineSpacing(3).padding(14).frame(width:242)
                    }
                }
                Text(s.liveNote.isEmpty ? (s.liveEnabled ? "已允许本机 Codex 改稿":"可在 Codex 中接着编辑"):s.liveNote)
                    .lineLimit(2).font(.system(size:11.5)).foregroundStyle(InkUI.muted)
                    .fixedSize(horizontal:false,vertical:true).help(s.liveNote)
            }
            Spacer(minLength:1)
            Toggle("允许 Codex 读取并编辑当前手稿",isOn:Binding(get:{s.liveEnabled},set:{s.setLive($0)}))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).help(privacy)
                .disabled(!s.liveEnabled && disabled)
        }.padding(.horizontal,12).padding(.vertical,10).frame(maxWidth:.infinity)
            .background(s.liveEnabled ? InkUI.green.opacity(0.07):InkUI.wash,in:RoundedRectangle(cornerRadius:10))
            .padding(.horizontal,14).padding(.bottom,12)
    }
    private var target:some View {
        HStack(spacing:8) {
            Image(systemName:"doc.text").font(.system(size:12)).foregroundStyle(InkUI.blue)
            Menu {
                ForEach(s.book.pages.indices,id:\.self){i in
                    Button("第 \(i+1) 页 · "+String(s.book.pages[i].title.prefix(26))){send("去第 \(i+1) 页")}
                }
            } label:{
                HStack(spacing:5) {
                    Text("第 \(s.current+1) / \(s.book.pages.count) 页").lineLimit(1).monospacedDigit()
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold))
                }.fixedSize()
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Text("·").foregroundStyle(InkUI.dim)
            if s.doc.zones.isEmpty {
                Text(s.result.pages.count>1 ? "第 \(s.sub+1) / \(s.result.pages.count) 张":s.doc.title).lineLimit(1).foregroundStyle(InkUI.muted)
            }else{
                Menu {
                    Button("整页正文"){send("取消选区")}
                    Divider()
                    ForEach(s.doc.zones.indices,id:\.self){i in
                        Button("\(i+1)　"+String(s.doc.zones[i].name.prefix(26))){send("选第 \(i+1) 区")}
                    }
                } label:{
                    HStack(spacing:5) {
                        Text(s.zone?.name ?? "全页 · \(s.doc.zones.count) 个区域").lineLimit(1)
                            .foregroundStyle(s.zone==nil ? InkUI.muted:InkUI.blue)
                        Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold))
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden)
            }
            Spacer(minLength:0)
        }.padding(.horizontal,16).frame(height:39).font(.system(size:12,weight:.medium))
            .help(s.pageLabel).disabled(disabled)
    }
    private func example(_ icon:String,_ title:String)->some View {
        Button {send(title)} label:{
            HStack(spacing:10) {
                Image(systemName:icon).foregroundStyle(InkUI.blue).frame(width:18)
                Text(title).lineLimit(1).font(.system(size:12.5,weight:.medium))
                Spacer(minLength:3)
                Image(systemName:"arrow.up.left").font(.system(size:11)).foregroundStyle(InkUI.dim)
            }.padding(.horizontal,11).frame(height:38).frame(maxWidth:.infinity,alignment:.leading)
                .background(.white,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(InkUI.stroke))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled)
    }
    private var welcome:some View {
        VStack(alignment:.leading,spacing:9) {
            Text("想怎么改这一页？").font(.system(size:17,weight:.semibold))
            Text(s.zone == nil ? "直接说想改的地方。改动会显示在纸面上，随时可以撤销。":"字高、行距和文字替换只改选中的文字区。笔迹风格会应用到本页。")
                .foregroundStyle(InkUI.muted).font(.system(size:12.5)).lineSpacing(4)
                .fixedSize(horizontal:false,vertical:true).padding(.bottom,7)
            if !s.doc.zones.isEmpty {example("rectangle.dashed","列出本页区域")}
            else {example("textformat.size","字高 5 mm，行距 8 mm")}
            example("pencil.line",s.doc.style.penRhythm==true ? "字写得工整一点":"开启自然运笔")
            if s.doc.defaultRef.a != .zero || s.background != nil {example("scope","第一笔在哪")}
            example("signature","看原字覆盖")
            if s.doc.style.hand?.alternatives != nil {example("character.book.closed","对比补字写法")}
        }.padding(.top,12)
    }
    private func chip(_ title:String,_ command:String)->some View {
        Button {send(command)} label:{
            Text(title).font(.system(size:11.5,weight:.medium)).foregroundStyle(InkUI.blue)
                .lineLimit(1).padding(.horizontal,9).frame(height:25)
                .background(InkUI.sky.opacity(0.7),in:Capsule()).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled)
    }
    private func glyph(_ reply:ChatReply,_ ink:Glyph)->some View {
        Canvas {ctx,size in
            let k=(min(size.width,size.height)-10)/max(0.01,reply.unit)
            ctx.translateBy(x:5,y:5);ctx.scaleBy(x:k,y:k)
            ctx.stroke(Path(PlotDrawing.inkPath(ink)),with:.color(InkUI.ink),style:StrokeStyle(lineWidth:reply.nib,lineCap:.round,lineJoin:.round))
        }.frame(width:67,height:67).background(Color.white,in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(InkUI.stroke))
    }
    private func response(_ turn:ChatTurn,last:Bool)->some View {
        let reply=turn.reply
        return VStack(alignment:.leading,spacing:10) {
            if !turn.request.isEmpty {
                Text(turn.request).font(.system(size:13)).lineSpacing(3).textSelection(.enabled)
                    .padding(.vertical,8).padding(.horizontal,11)
                    .background(InkUI.sky,in:RoundedRectangle(cornerRadius:11))
                    .padding(.leading,16).frame(maxWidth:.infinity,alignment:.trailing)
            }
            HStack(alignment:.top,spacing:8) {
                Image(systemName:reply.kind == .external ? "chevron.left.forwardslash.chevron.right":
                        reply.kind == .warning ? "exclamationmark.circle":reply.kind == .edited ? "checkmark.circle.fill":"text.bubble")
                    .font(.system(size:13,weight:.medium)).frame(width:16,height:18)
                    .foregroundStyle(reply.kind == .warning ? InkUI.orange:reply.kind == .edited ? InkUI.green:InkUI.blue)
                VStack(alignment:.leading,spacing:7) {
                    if reply.kind == .external {Text("Codex").font(.system(size:11.5,weight:.semibold)).foregroundStyle(InkUI.blue)}
                    Text(reply.text).font(.system(size:13)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    if let ink=reply.glyph {glyph(reply,ink)}
                    if reply.kind == .handoff {
                        LButton("sparkles","交给 Codex…",selected:true,compact:true){askCodex(turn.request)}
                            .help("选中要发送的文字，确认后再发送")
                        LButton("doc.on.doc","复制请求",boxed:true,compact:true){
                            s.toast(turn.copyRequest(to:.general) ? "请求已复制，请粘贴到 Codex。":"无法写入剪贴板。")
                        }.help("只复制这句请求及页码和区域编号，不发送手稿")
                    }
                    if last && !reply.shortcuts.isEmpty {
                        HStack(spacing:5) {
                            ForEach(Array(reply.shortcuts.prefix(2)),id:\.self){title in chip(title,title)}
                        }
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var conversation:some View {
        ScrollViewReader {proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if history.turns.isEmpty {welcome}
                    else {
                        ForEach(history.turns){item in
                            response(item,last:item.id==history.turns.last?.id)
                        }
                    }
                    Color.clear.frame(height:1).id("chatEnd")
                }.padding(.horizontal,16).padding(.top,15).frame(maxWidth:.infinity,alignment:.leading)
            }
            .onChange(of:history.turns.last?.id,initial:true){_,id in
                if id != nil {DispatchQueue.main.async{proxy.scrollTo("chatEnd",anchor:.bottom)}}
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private var compose:some View {
        VStack(spacing:10) {
            HStack(spacing:5) {
                chip("预览笔画","预览笔画")
                chip("检查本页","检查本页")
                Spacer(minLength:2)
                LButton("arrow.uturn.backward","撤销",compact:true){send("撤销")}.disabled(s.history.isEmpty || disabled)
                Menu {
                    Button("列出本页区域"){send("列出本页区域")}
                    Button("字写得自然一点"){send("字写得自然一点")}
                    Button("字写得工整一点"){send("字写得工整一点")}
                    Button(s.doc.style.penRhythm==true ? "关闭自然运笔":"开启自然运笔"){send(s.doc.style.penRhythm==true ? "关闭自然运笔":"开启自然运笔")}
                    Button("看原字覆盖"){send("看原字覆盖")}
                    Button("重做"){send("重做")}.disabled(s.redoList.isEmpty)
                    Divider()
                    Button("更多说法"){send("帮助")}
                } label:{
                    Image(systemName:"ellipsis.circle").font(.system(size:16)).foregroundStyle(InkUI.muted)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(disabled).help("更多改稿指令")
            }
            VStack(spacing:5) {
                TextField("例如，把“转数”改成“转速”",text:$history.draft,axis:.vertical)
                    .textFieldStyle(.plain).font(.system(size:13.5)).lineLimit(2...5)
                    .focused($typing).onSubmit{submit()}
                    .accessibilityLabel("本机手稿指令")
                HStack(spacing:5) {
                    Button {askCodex(prompt)} label:{
                        HStack(spacing:5){Image(systemName:"sparkles");Text("问 Codex…")}
                            .font(.system(size:11.5,weight:.medium)).foregroundStyle(InkUI.blue)
                    }.buttonStyle(.plain).disabled(disabled)
                        .help("用自然语言改正文，发送前先核对选区")
                    Text("·").foregroundStyle(InkUI.dim)
                    Text("本机指令").font(.system(size:11))
                    Spacer()
                    if history.draft.count>1100 {
                        Text("\(history.draft.count) / 1200").font(.system(size:10.5)).foregroundStyle(InkUI.orange)
                    }
                    Button {submit()} label:{
                        Image(systemName:"arrow.up").font(.system(size:14,weight:.semibold))
                            .foregroundStyle(.white).frame(width:28,height:28)
                            .background(prompt.isEmpty || disabled ? InkUI.dim.opacity(0.5):InkUI.blue,in:Circle())
                            .contentShape(Circle())
                    }.buttonStyle(.plain).disabled(prompt.isEmpty || disabled)
                        .help("执行这条本机指令").accessibilityLabel("执行本机指令")
                }.foregroundStyle(InkUI.muted).font(.system(size:11.5))
            }.padding(.horizontal,11).padding(.vertical,9)
                .background(Color.white,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(typing ? InkUI.blue:InkUI.stroke,lineWidth:typing ? 1.35:1))
        }.padding(.horizontal,14).padding(.top,10).padding(.bottom,14)
    }
    private var pdfQuickStrip:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:6) {
                Image(systemName:s.background != nil ? "doc.richtext":"doc").font(.system(size:11.5)).foregroundStyle(InkUI.blue)
                Text(s.doc.backgroundName.map{"底图：\($0)"} ?? "空白纸")
                    .font(.system(size:11.5,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:4)
                Text("\((s.doc.style.face ?? .kai).title) · \(s.doc.zones.count) 区")
                    .font(.system(size:11)).foregroundStyle(InkUI.muted).lineLimit(1)
            }
            HStack(spacing:5) {
                Button("识别空位") {s.autoDetectZones()}
                    .buttonStyle(LBButtonStyle(boxed:true,compact:true))
                    .disabled(disabled || s.background==nil)
                Button("剪贴板排入空位") {
                    if let clip=NSPasteboard.general.string(forType:.string),!clip.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        let n=s.autoFillZones(from:clip)
                        if n>0 {history.receipt("已从剪贴板排入 \(n) 处自然手写内容（原 PDF 底图不书写）。")}
                    } else {
                        s.toast("剪贴板里还没有文字。")
                    }
                }
                .buttonStyle(LBButtonStyle(boxed:true,compact:true))
                .disabled(disabled)
                Button("适配本页") {s.fitPage()}
                    .buttonStyle(LBButtonStyle(boxed:true,compact:true))
                    .disabled(disabled)
            }
        }
        .padding(.horizontal,13).padding(.vertical,9)
        .background(InkUI.wash)
    }
    var body:some View {
        VStack(spacing:0) {
            top
            connection
            Hairline()
            pdfQuickStrip
            Hairline()
            target
            Hairline()
            conversation
            Hairline()
            compose
        }.background(.white).foregroundStyle(InkUI.ink).tint(InkUI.blue)
    }
}

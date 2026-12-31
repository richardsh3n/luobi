import AppKit
import Foundation
import UniformTypeIdentifiers

// Only compose arguments cross this boundary. Neither a tool name nor a command
// is taken from an imported file. Bridge owns the full report schema.
enum ReportImport {
    private static let maxBytes=4*1024*1024
    private static let limitMessage="报告 JSON 超过 4 MB，请拆成几份再导入。"
    private static let syntaxMessage="请只复制一个完整的 JSON 对象，可以包含一对 Markdown 代码围栏。"

    static func file(_ url:URL)throws->Data {
        guard url.isFileURL,url.pathExtension.lowercased()=="json" else{throw LuobiError("请选择本机的 .json 报告文件。")}
        let metadata=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard metadata.isRegularFile==true else{throw LuobiError("请选择一个 JSON 文件。")}
        guard (metadata.fileSize ?? 0)<=maxBytes+128 else{throw LuobiError(limitMessage)}
        let h=try FileHandle(forReadingFrom:url)
        defer{try? h.close()}
        let bytes=try h.read(upToCount:maxBytes+129) ?? Data()
        guard let str=String(data:bytes,encoding:.utf8) else{throw LuobiError("请用 UTF-8 编码保存报告。")}
        return try content(str)
    }

    static func content(_ raw:String)throws->Data {
        guard raw.utf8.count<=maxBytes+128 else{throw LuobiError(limitMessage)}
        let ws=CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}"))
        var text=raw.trimmingCharacters(in:ws)
        if text.hasPrefix("```") {
            guard let line=text.firstIndex(where:{$0.isNewline}),
                  let last=text.lastIndex(where:{$0.isNewline}),line<last,
                  text[text.index(after:last)...]=="```" else{throw LuobiError(syntaxMessage)}
            let tag=String(text[text.index(text.startIndex,offsetBy:3)..<line]).trimmingCharacters(in:.whitespaces).lowercased()
            guard tag=="json" || tag.isEmpty else{throw LuobiError("只支持 JSON 报告，请去掉其他语言的代码。")}
            text=String(text[text.index(after:line)..<last]).trimmingCharacters(in:ws)
        }
        guard text.first=="{",text.last=="}" else{throw LuobiError(syntaxMessage)}
        let bytes=Data(text.utf8)
        guard bytes.count<=maxBytes else{throw LuobiError(limitMessage)}
        guard (try? JSONSerialization.jsonObject(with:bytes)) is [String:Any] else{throw LuobiError(syntaxMessage)}
        return bytes
    }

    private static let instructions="""
    请根据我随附的实验要求、记录和实测值，整理一份可由「落笔」导入的中文手写实验报告。只输出一个合法 JSON 对象，不要解释、注释、Markdown 或工具调用。
    只采用我提供的实测值，保留单位、有效数字和尾零。不得编造读数、实验结果、身份、日期或签名。有实测表格时 data_kind 用 "measured"。没有实测数据时用 "no_data"，省略数据表和无依据的结论。表内个别缺项用空字符串保留列位置。若我明确要求模拟示例，才用 "example" 并标注示例。
    表格 rows 是按行排列的二维字符串数组，不要加序号、表头、全空行或单位。不要返回 null。正文简洁，换行在 JSON 内写成 \\n，公式优先用普通字符。
    """

    private static let general="""
    请使用 template 为 "custom" 的 A4 版式。每个页面只用 text 或 elements 二者之一。长正文可自动分页。按需要增删页面，表格与曲线放在另一页。下方给出结构，替换占位文字，删除不需要的区域。没有测量记录时只保留正文页。
    rect_mm 按纸张左上角起算，依次为左、上、宽、高，单位毫米。每个区域必须有唯一名称。表格列数、列名与数据列一致。曲线 graph.source 必须匹配数据表名称，x_column 和 y_column 从 1 开始。同一个表可关联多条曲线，按需增加图页，区域不能重叠。
    {"template":"custom","title":"实验报告","data_kind":"no_data","pages":[{"paper":"A4","title":"实验内容","text":"标题、目的、原理、步骤和有依据的结果分析"},{"paper":"A4","title":"数据与曲线","elements":[{"name":"测量记录","type":"table","rect_mm":[20,20,170,90],"table":{"columns":2,"labels":["横轴量","纵轴量"],"headings":true,"rules":true},"rows":[]},{"name":"变化曲线","type":"plot","rect_mm":[24,130,162,120],"graph":{"source":"测量记录","x_column":1,"y_column":2,"x_label":"横轴量","y_label":"纵轴量","style":"line"}}]}]}
    """

    private static func quoted(_ value:String)->String {
        let short=String(value.prefix(180))
        guard let bytes=try? JSONEncoder().encode(short) else{return "\"\""}
        return String(decoding:bytes,as:UTF8.self)
    }

    static func prompt(_ original:Notebook)throws->String {
        let book:Notebook
        var source:String?
        switch (original.sample,original.templateKey) {
        case (true,"engine"):book=Templates.engine(sample:false);source="\"template\":\"engine\""
        case (true,"lab"):book=Templates.lab().clearEntries();source="\"template\":\"lab\""
        default:book=original.sample ? original.clearEntries():original
        }
        var lines=[String](), examples=[String]()
        var hasText=false,hasRows=false
        for (i,page) in book.pages.enumerated() {
            var entries=[String]()
            for (j,z) in page.zones.enumerated() where z.enabled && !z.isLegend && z.kind != .drawing && z.graph?.source==nil {
                let id="p\(i+1).\(j+1)"
                let label="\(id)  "+quoted(z.name)
                switch z.kind {
                case .table:
                    let t=z.table ?? TableSpec()
                    let maxRows=(t.rows==0 ? 100:t.rows)-(t.headings && !t.labels.isEmpty ? 1:0)
                    let count=t.columns==0 ? (t.labels.isEmpty ? "最多 40":"\(t.labels.count)"):"\(t.columns)"
                    let labels=t.labels.map(quoted).joined(separator:"、")
                    entries.append(label+"  rows，最多 \(maxRows) 行，每行 \(count) 列"+(labels.isEmpty ? "，按原始记录顺序":"，依次为 "+labels))
                case .plot:
                    let g=z.graph ?? GraphSpec()
                    entries.append(label+"  rows，最多 500 行，第 \(g.xColumn+1) 列为 "+quoted(g.xlabel)+"，第 \(g.yColumn+1) 列为 "+quoted(g.ylabel))
                case .text,.formula:
                    let size=max(z.size ?? page.style.size,2.5)
                    let gap=page.style.gap
                    let cols=max(1,Int((z.area.w+gap)/(size+gap)))
                    let rows=max(1,Typesetter.capacity(z.area.h,size,max(size,z.pitch ?? page.style.pitch)))
                    entries.append(label+"  text，"+(z.kind == .formula ? "单行公式":"建议不超过 \(cols*rows) 个汉字"))
                case .drawing:continue
                }
                if z.kind == .table || z.kind == .plot {
                    if !hasRows {examples.append("{\"field\":\"\(id)\",\"rows\":[]}");hasRows=true}
                } else if !hasText {
                    examples.append("{\"field\":\"\(id)\",\"text\":\"\"}");hasText=true
                }
            }
            if !entries.isEmpty {lines.append("第 \(i+1) 页  "+quoted(page.title));lines.append(contentsOf:entries)}
        }
        if original.sample && !original.custom.isEmpty {
            source = "\"draft_id\":\""+(try Bridge.makeSnapshot(original.blankVersion()))+"\""
        }
        if lines.isEmpty {return instructions+"\n"+general}
        let identity=try source ?? ("\"draft_id\":\""+Bridge.makeSnapshot(book)+"\"")
        return instructions+"\n"+"""
        下面是现有报告的填写区。只使用列出的 field 编号，每个编号最多出现一次。按字段名对应内容，不重复印刷标题。曲线由原表自动更新，勿修改自动生成的曲线或说明标记。没有材料的区域整项省略，不清空原稿。若无任何可填内容则省略 fields。
        按以下结构返回，保留首个键和值原样，替换示意字段并补齐有材料的区域。
        {\(identity),"title":"实验报告","data_kind":"no_data","fields":[\(examples.joined(separator:","))]}
        """+"\n"+lines.joined(separator:"\n")
    }
}

extension Studio {
    func copyReportPrompt() {copyReportPrompt(to:.general)}
    func copyReportPrompt(to board:NSPasteboard) {
        guard canEdit else{return}
        var draft=book
        draft.preferred=current
        let old=board.changeCount
        loading="正在整理报告字段"
        DispatchQueue.global(qos:.userInitiated).async { [draft] in
            let result=Result{try ReportImport.prompt(draft)}
            DispatchQueue.main.async {
                self.loading=nil
                do {
                    let prompt=try result.get()
                    guard board.changeCount==old else{throw LuobiError("剪贴板内容已更改，请再复制一次报告指令。")}
                    board.clearContents()
                    guard board.setString(prompt,forType:.string) else{throw LuobiError("无法写入剪贴板，请重试。")}
                    self.toast("指令已复制。粘贴给 ChatGPT，附上实验材料，再粘贴返回的 JSON。")
                } catch {self.error(error.localizedDescription)}
            }
        }
    }

    func importReport(from url:URL?=nil) {
        guard canEdit else{return}
        var chosen=url
        if chosen==nil {
            let picker=NSOpenPanel()
            picker.title="打开 ChatGPT 报告"
            picker.allowedContentTypes=[.json]
            picker.allowsMultipleSelection=false
            picker.prompt="导入报告"
            guard picker.runModal() == .OK else{return}
            chosen=picker.url
        }
        guard let chosen else{return}
        composeReport {try ReportImport.file(chosen)}
    }
    func pasteReport() {pasteReport(from:.general)}
    func pasteReport(from board:NSPasteboard) {
        guard canEdit else{return}
        guard let value=board.string(forType:.string),!value.isEmpty else{error("剪贴板中没有报告。请先复制 ChatGPT 返回的完整 JSON。");return}
        composeReport {try ReportImport.content(value)}
    }
    private func composeReport(_ input:@escaping ()throws->Data) {
        loading="正在排版并检查报告"
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result{try Bridge.importReport(input())}
            DispatchQueue.main.async {
                self.loading=nil
                do {
                    let url=try result.get()
                    self.openProject(url)
                    if self.file==url {self.toast("已另存并打开新草稿，请核对数据、曲线和页码。")}
                    else if self.alertText.isEmpty {self.toast("报告已放入 Codex 收件箱，原手稿仍保留。")}
                } catch {self.error("未能导入报告。"+error.localizedDescription)}
            }
        }
    }
}

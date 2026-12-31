import Foundation
import FoundationModels

@available(macOS 26.0, *)
@Generable(description:"只提取用户明确指明的排版要求。不做补充或推测。")
struct FormatIntent {
    @Guide(description:"纸型。保持不变为0，A4为1，A5为2，B5为3，明信片为4。",.range(0...4))
    var sheet:Int
    @Guide(description:"版面方向，未提到为0，横向为1，竖向为2。",.range(0...2))
    var orientation:Int
    @Guide(description:"纸张的辅助线。保持不变0，空白1，横线2，方格3。",.range(0...3))
    var ruling:Int
    @Guide(description:"笔迹风格，保持不变0，端正书写1，自然手写2，比较潇洒、流畅连笔3。",.range(0...3))
    var script:Int
    @Guide(description:"字高毫米数。没有明确数值为0。") var size:Double
    @Guide(description:"行距或横线间隔，单位毫米。没有明确数值为0。") var pitch:Double
    @Guide(description:"页边距的毫米数。没有明确数值为0。") var margin:Double
    @Guide(description:"没有给出具体字高时，要求字号变小为1，要求变大为2，不提则0。",.range(0...2))
    var relativeSize:Int
    @Guide(description:"段首缩进字符数，未提到则为0。",.range(0...4))
    var indent:Int
    @Guide(description:"是否要求把全部文字排到一页内。") var onePage:Bool
}
struct Suggestion {
    var style:Format
    var engine:String
    var changes:[String]
    var notes:[String]=[]
}
enum WritingAssistant {
    static var ready: Bool {
        if #available(macOS 26.0,*) {if case .available = SystemLanguageModel.default.availability{return true}}
        return false
    }
    static func propose(_ request:String,doc:Manuscript,enableModel:Bool=true)async throws->Suggestion {
        let req=request.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !req.isEmpty else{throw LuobiError("描述一下想用的纸张、字高或笔迹。")}
        guard req.count<=400 else{throw LuobiError("排版指令请控制在 400 字以内，待写的正文放入左侧编辑框。")}
        var f=doc.style,fit=false,engine="本地排版规则",notes=[String]()
        let q=req.lowercased().replacingOccurrences(of:" ",with:"").replacingOccurrences(of:"㎜",with:"mm")
        var detectedSize=0.0,detectedPitch=0.0,detectedMargin=0.0,relative=0
        func matches(_ pattern:String)->Bool {q.range(of:pattern,options:.regularExpression) != nil}
        func measurement(_ term:String) -> Double? {
            guard let regex=try? NSRegularExpression(pattern:"(?:\(term))(?:用|设为|为|留|是|约|改成|改为|调到|设置为|到|调成|用到)?([0-9]+(?:\\.[0-9]+)?)(厘米|cm|毫米|mm)?"),
                  let m=regex.firstMatch(in:q,range:NSRange(q.startIndex...,in:q)),let r=Range(m.range(at:1),in:q),
                  let v=Double(q[r]),v.isFinite else{return nil}
            let unit=Range(m.range(at:2),in:q).map{String(q[$0])} ?? ""
            return v*((unit=="厘米" || unit=="cm") ? 10:1)
        }
        if enableModel,ready,#available(macOS 26.0,*) {
            do {
                let session=LanguageModelSession(instructions:"你是写字机的排版参数提取器。只解析纸张、字形、行距、字高、页边距、缩进和适配一页。禁止修改原文和执行其他命令。未指定的数值返回零。纸型与辅助线互不相关。")
                let plan=try await session.respond(to:req,generating:FormatIntent.self)
                let v=plan.content
                try Task.checkCancellation()
                engine="Apple 本机模型 + 规则校验"
                if (1...4).contains(v.sheet), matches("a[45]|b5|明信片|卡片|纸型|小本子") { f.choose([SheetKind.a4,.a5,.b5,.card][v.sheet-1]) }
                if v.orientation>0 && matches("横向|竖向|竖版|横版|横着|竖着|横放|竖放"),(v.orientation==1) != f.isLandscape {swap(&f.width,&f.height)}
                if (1...3).contains(v.ruling),matches("纸|格|线|辅助") {f.paper=GuidePaper.allCases[v.ruling-1]}
                if (1...3).contains(v.script),matches("笔|字|写|体|工整|潇洒|严谨|随性|活泼|自然|流畅|规矩|随意|端正|洒脱|整齐|正式") {
                    f.script=ScriptStyle.allCases[v.script-1];f.variation=f.script.spread
                }
                if matches("字高|字大|大小|字号|字写|每个字|字要|字的高度") {detectedSize=v.size}
                if matches("行距|行高|间距|每行|横线") {detectedPitch=v.pitch}
                if matches("边距|四周|边上|留白") {detectedMargin=v.margin}
                if matches("小|大|醒目|紧凑|秀气|密|疏") {relative=v.relativeSize}
                if v.indent>0 && matches("开头|缩进|段首|首行") { f.indent=v.indent }
                fit=v.onePage && matches("一页|单页|一张|一面|1页|1张")
            } catch is CancellationError {throw CancellationError()}
            catch {notes.append("本机模型未完成，这次使用内置排版规则。")}
        }
        if q.contains("a4"){f.choose(.a4)}
        else if q.contains("a5"){f.choose(.a5)}
        else if q.contains("b5"){f.choose(.b5)}
        else if q.contains("明信片"){f.choose(.card)}
        if matches("横向|横版|横着|横放") && !f.isLandscape {swap(&f.width,&f.height)}
        if matches("竖向|竖版|竖着|竖放") && f.isLandscape {swap(&f.width,&f.height)}
        if matches("空白|白纸|无线纸|去掉横线|不要横线") {f.paper = .blank}
        else if matches("横线|横格|单线本") {f.paper = .ruled}
        else if matches("方格|网格|格子") {f.paper = .grid}
        if matches("工整|端正|规整|规矩|整齐|楷书|正式|清清楚楚") {f.script = .formal;f.variation=0}
        else if matches("洒脱|连笔|潇洒|流畅|行楷|行书|随性") {f.script = .flowing;f.variation=0.76}
        else if matches("自然|随意|手写感") {f.script = .natural;f.variation=0.52}
        if matches("不要连笔|不连笔"){f.script = .natural;f.variation=0.22}
        if matches("不要随机|取消随机|无随机|不抖") {f.variation=0}
        if matches("缩进两|缩进二|空两格|空两个字|空2格|空2个字") {f.indent=2}
        if matches("不缩进|顶格") {f.indent=0}
        if let n=measurement("缩进|空"){f.indent=Int(n.clamped(0,4))}
        if matches("字小一点|字小点|小一点|小一号|字再小|字写小|字缩小|字号小"){relative=1}
        else if matches("大一点|大一号|字大点|字再大|字写大|字放大|字号大"){relative=2}
        let size=measurement("字高|字号|字体大小|字的高度|字大小|每个字|字写|字") ?? detectedSize
        let pitch=measurement("行距|行高|横线间隔|横线间距|每行|行间距") ?? detectedPitch
        let margin=measurement("页边距|边距|四周|留白") ?? detectedMargin
        if size>0 && matches("[0-9一二三四五六七八九十]") {
            guard (2.5...22).contains(size) else {throw LuobiError("字高请设在 2.5–22 毫米之间。")};f.size=size
        } else if relative>0 {f.size+=(relative==1 ? -0.5:0.5)}
        if pitch>0 && matches("[0-9一二三四五六七八九十]") {guard (2.5...40).contains(pitch) else {throw LuobiError("行距请设在 2.5–40 毫米之间。")};f.pitch=pitch}
        if margin>0 && matches("[0-9一二三四五六七八九十]") {
            guard margin*2+max(5,f.size)<min(f.width,f.height) else{throw LuobiError("指定的页边距太大，剩余空间放不下正文。")}
            f.top=margin;f.bottom=margin;f.left=margin;f.right=margin
        }
        if let n=measurement("字距|字间距") {f.gap=n}
        if let n=measurement("左边距|左边|左侧|左留") {f.left=n}
        if let n=measurement("右边距|右边|右侧|右留") {f.right=n}
        if let n=measurement("上边距|上边|上方|顶部|上留") {f.top=n}
        if let n=measurement("下边距|下边|下方|底部|下留") {f.bottom=n}
        if matches("稀疏|宽松|松一点|松一些|疏一点|松点"){f.gap+=0.35;if pitch==0 {f.pitch+=0.8}}
        if matches("紧凑|紧一点|密一点|密一些"){f.gap=max(0,f.gap-0.2);if pitch==0 {f.pitch=max(f.size+0.6,f.pitch-0.8)}}
        if f.pitch<f.size {notes.append("行距已提高到字高，避免上下行叠在一起。")}
        f.normalize()
        if matches("一页|单页|一张|一面|1页|1张") && !matches("不.*(一页|单页|一张)|每一页") {fit=true}
        if matches("不要.*一页|不用.*一页|多页") {fit=false}
        if fit && doc.zones.isEmpty {
            if let g=Typesetter.fit(doc.text,f.body,f,keepPitch:pitch>0) {
                if size>0 && abs(g.size-size)>0.01 {notes.append("为了适配一页，字高会缩到 \(decimal(g.size)) mm。")}
                f=g
            } else {notes.append("按当前内容无法放入一页，将继续自动分页。")}
        }
        if !doc.zones.isEmpty {notes.append("填写模式使用各区域的边界和缩放设置。")}
        let old=doc.style
        var list=[String]()
        if f.width != old.width || f.height != old.height {list.append("纸张 \(f.kind.rawValue) · \(decimal(f.width)) × \(decimal(f.height)) mm")}
        if f.paper != old.paper {list.append("辅助线 · "+f.paper.rawValue)}
        if f.size != old.size || f.pitch != old.pitch || f.gap != old.gap {list.append("字高 \(decimal(f.size))   行距 \(decimal(f.pitch))   字距 \(decimal(f.gap,2)) mm")}
        if f.left != old.left || f.right != old.right || f.top != old.top || f.bottom != old.bottom {
            list.append("页边距　上 \(decimal(f.top))　下 \(decimal(f.bottom))　左 \(decimal(f.left))　右 \(decimal(f.right)) mm")
        }
        if f.script != old.script || f.variation != old.variation {list.append("笔迹 · \(f.script.rawValue)　变化 \(Int(f.variation*100))%")}
        if f.indent != old.indent {list.append("段首缩进 \(f.indent) 字")}
        if list.isEmpty {notes.append("当前没有可应用的改动。可以指定纸型、字高、行距或笔迹。")}
        if doc.background != nil && (f.width != old.width || f.height != old.height) {notes.append("纸型变化会同步缩放底图和填写区，请核对纸张实物。")}
        return Suggestion(style:f,engine:engine,changes:list,notes:notes)
    }
}

import AppKit
import SwiftUI

/// A short scratch line uses exactly the same variant selection, deformation,
/// nib, and geometry simplification as the manuscript. Colour is preview only.
private struct PersonalLine:View {
    let text:String
    let f:Format
    let glyphs:Personal
    let showSource:Bool
    var body:some View {
        Canvas { ctx,size in
            let chars=Array(text.prefix(22))
            let gap=f.gap/f.size
            let length=chars.reduce(0.0){$0+relativeWidth($1)+gap}
            let k=min(35,(size.width-10)/max(length,1))
            let top=(size.height-k)/2-1
            let box=Area(x:0,y:0,w:max(1,length*f.size),h:f.size)
            var start=0.0,seen=[Character:Int]()
            var line=Path()
            line.move(to:.init(x:0,y:size.height-3));line.addLine(to:.init(x:size.width,y:size.height-3))
            ctx.stroke(line,with:.color(InkUI.stroke),lineWidth:0.8)
            ctx.translateBy(x:4,y:top);ctx.scaleBy(x:k/f.size,y:k/f.size)
            for (i,c) in chars.enumerated() {
                let width=relativeWidth(c)*f.size
                let slot=GlyphSlot(char:c,at:Pt(start,0),width:width,size:f.size,index:i,box:box)
                let n=seen[c,default:0]
                if !c.isWhitespace,let ink=renderSlot(slot,style:f,personal:glyphs,variantIndex:n) {
                    seen[c]=n+1
                    let generated=f.useTraits != false && f.usePersonal != false && f.hand?.base == (f.face ?? .kai) && f.hand?.alternatives?.chosen(c) != nil
                    let color:Color = !showSource ? InkUI.ink : glyphs[String(c)] != nil ? InkUI.blue : generated ? InkUI.green : InkUI.ink
                    ctx.stroke(Path(PlotDrawing.inkPath(ink)),with:.color(color),style:StrokeStyle(lineWidth:f.nib,lineCap:.round,lineJoin:.round))
                } else if !c.isWhitespace {
                    let r=CGRect(x:start+0.1*width,y:f.size*0.08,width:0.8*width,height:0.84*f.size)
                    ctx.stroke(Path(r),with:.color(InkUI.orange),lineWidth:0.18)
                }
                start+=width+f.gap
            }
        }.frame(height:48)
    }
}

struct WriterPanel:View {
    @ObservedObject var s:Studio
    @State private var text="记录水温变化，分析转速对功率的影响。"
    @State private var candidate:HandTraits?
    @State private var working=false
    @State private var task:Task<Void,Never>?
    @State private var showSource=true
    @State private var status=""
    @State private var reviewingAI=false
    @State private var font:PenFace
    private let summary:WritingCoverage
    private let count:Int
    private let variants:Int
    init(s:Studio) {
        self.s=s
        _font=State(initialValue:s.doc.style.hand?.base ?? s.doc.style.face ?? .kai)
        summary=WritingCoverage(s.book)
        count=s.book.custom.keys.filter{$0.first.map(WritingCoverage.chinese)==true}.count
        variants=s.book.custom.values.reduce(0){$0+$1.count}
    }
    private var existing:HandTraits? {s.doc.style.hand}
    private var active:HandTraits? {candidate ?? (existing?.base==font ? existing:nil)}
    private func style(_ personal:Bool)->Format {
        var f=s.doc.style
        f.face=font;f.usePersonal=personal;f.useTraits=personal;f.hand=personal ? active:nil
        if !personal {f.variation=0;f.script = .formal}
        return f
    }
    private func stat(_ name:String,_ value:String,_ detail:String)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(name).font(.system(size:11.5,weight:.medium)).foregroundStyle(InkUI.muted)
            Text(value).font(.system(size:23,weight:.semibold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.8)
            Text(detail).font(.system(size:11.5)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(InkUI.muted)
        }.padding(.horizontal,14).frame(maxWidth:.infinity,minHeight:86,alignment:.leading)
            .background(InkUI.wash,in:RoundedRectangle(cornerRadius:10))
    }
    private var coverage:some View {
        HStack(spacing:12){
            stat("我的原字","\(s.book.custom.count) 字","共 \(variants) 种写法，含 \(count) 个汉字")
            stat("本册正文可用原字","\(summary.matched) / \(summary.total)","按出现次数统计，不含表格和公式")
            stat("优先补字","\(summary.proposed.count) 字",summary.extra>0 ? "本册可多用 \(summary.extra) 次原字":"有新正文时会重新统计")
        }
    }
    private var proof:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack{
                Text("试写对比").font(.system(size:14,weight:.semibold))
                if let options=active?.alternatives {
                    LButton("sparkles","挑选 AI 补字",boxed:true,compact:true){reviewingAI=true}
                        .disabled(working).help("共 \(options.forms.count) 个字有候选，已选 \(options.picks.count) 个。")
                }
                Spacer()
                Toggle("标出原字",isOn:$showSource).font(.system(size:12))
                Picker("",selection:$font) {
                    ForEach(PenFace.allCases,id:\.self){f in Text(f.title).tag(f)}
                }.labelsHidden().frame(width:132).disabled(working).onChange(of:font){_,_ in candidate=nil;status=""}
            }
            TextField("输入一句想试写的话",text:$text).textFieldStyle(.roundedBorder)
                .onChange(of:text){_,v in text=String(v.filter{!$0.isNewline}.prefix(22))}
            Text("基础字体").font(.system(size:11.5)).foregroundStyle(InkUI.muted)
            PersonalLine(text:text,f:style(false),glyphs:[:],showSource:false)
            Text(showSource ? ((active?.alternatives?.picks.isEmpty ?? true) ? "蓝色为本人原字，黑色为补字与标点":"蓝色为本人原字，绿色为选用的 AI 字，其余为补字与标点") : candidate != nil ? "应用前预览":active?.adjustment != nil ? "个人原字与模型补字":"个人原字与基础字体")
                .font(.system(size:11.5)).foregroundStyle(InkUI.muted)
            PersonalLine(text:text,f:style(true),glyphs:s.book.custom,showSource:showSource)
            NoteLine(active?.adjustment == nil ? "优先用个人原字。收录 24 个可配对的汉字后，可在本机学习其他字的写法。":"模型从 \(active?.count ?? 0) 个不同的汉字学习。每次补字后，可以重新学习，满意再应用。")
        }
    }
    private var plan:some View {
        VStack(alignment:.leading,spacing:9) {
            Subhead("建议手写这几行")
            if summary.proposed.isEmpty {
                NoteLine(summary.total==0 ? "填写报告正文后，这里会按使用频率推荐要补的汉字。":"已有原字覆盖了这份报告的全部正文汉字。")
            }else{
                Text(summary.transcript).font(.system(size:19,weight:.medium)).tracking(4).lineSpacing(9)
                    .fixedSize().textSelection(.enabled).padding(11).frame(maxWidth:.infinity,alignment:.leading)
                    .background(InkUI.sky,in:RoundedRectangle(cornerRadius:9))
                NoteLine("按平时的字迹写在白纸上。每行最多八个字，写完拍照收录。")
                LButton("doc.on.doc","复制这几行",boxed:true,compact:true){
                    let pb=NSPasteboard.general;pb.clearContents();pb.setString(summary.transcript,forType:.string)
                    status="可在采集照片时粘贴原文。"
                }
            }
            Spacer(minLength:5)
            PrimaryAction("从照片收录","photo.on.rectangle"){s.panel = .handwriting}
            PrimaryAction("手动补字","pencil.tip"){s.seedGlyph=String(summary.proposed.prefix(1));s.panel = .glyphs}
        }.frame(width:220)
    }
    private func train() {
        let data=s.book.custom,base=font,old=active ?? existing
        working=true;status=""
        task=Task { @MainActor in
            let job=Task.detached(priority:.userInitiated){try WriterFit.train(data,base:base,prior:old)}
            defer {working=false}
            do {
                let result=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()})
                if Task.isCancelled{return}
                candidate=result;status="已学好。先看预览，手稿尚未修改。"
            } catch {if !Task.isCancelled {status=error.localizedDescription}}
        }
    }
    private func commit() {
        guard s.canEdit else{return}
        let model=active
        s.thumbnails.removeAll()
        s.mutate(refreshNow:true){b in
            for i in b.pages.indices {
                b.pages[i].style.usePersonal=true;b.pages[i].style.useTraits=true
                b.pages[i].style.face=font
                if let model {b.pages[i].style.hand=model}
            }
        }
        s.panel=nil;s.toast("个人笔迹已应用到整本。可在「笔迹」菜单保存档案。")
    }
    var body:some View {
        if reviewingAI, let model=active, let choices=model.alternatives {
            AIReview(s:s,choices:choices,model:model,onCancel:{reviewingAI=false},onApply:{result in
                guard result.valid else {reviewingAI=false;status="候选字形无效，保留原有设置。";return}
                var updated=model
                updated.alternatives=result;candidate=updated;reviewingAI=false
                status=result.picks.isEmpty ? "已恢复拟合补字，应用到整本后生效。":"已选 \(result.picks.count) 个 AI 补字，应用到整本后生效。"
            })
        }else{
            mainPanel
        }
    }
    private var mainPanel:some View {
        VStack(alignment:.leading,spacing:18) {
            DialogTitle(symbol:"signature",text:"个人笔迹与补字建议",detail:"\(String(s.book.name.prefix(28)))  ·  笔迹学习只在这台 Mac 上运行。"){s.panel=nil}
            coverage
            HStack(alignment:.top,spacing:19) {
                proof
                Hairline(vertical:true)
                plan.disabled(working)
            }.frame(height:316,alignment:.top)
            Hairline()
            HStack(spacing:10) {
                if working {ProgressView().controlSize(.small)}
                Text(working ? "正在学习字形…":status.isEmpty ? "原字优先，数字和公式保持清晰。":status)
                    .font(.system(size:12)).foregroundStyle(InkUI.muted).lineLimit(2)
                Spacer(minLength:1)
                LButton("arrow.clockwise","本机重新学习",boxed:true){train()}.disabled(count<24 || working)
                LButton("checkmark","应用到整本",strong:true){commit()}.disabled(s.book.custom.isEmpty || working || (existing?.adjustment != nil && active==nil))
                    .help(existing?.adjustment != nil && active==nil ? "更换基础字体后请先重新学习，或选回原字体。":"保留原字并应用预览效果")
            }
        }.padding(24).frame(width:806).onDisappear{task?.cancel()}
    }
}

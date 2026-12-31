import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Per-sheet state. Photos, OCR text, rejected cuts and in-progress corrections
/// live only here. Study.apply receives the final selection and its paths.
final class HandSession:ObservableObject {
    @Published var image:CGImage?
    @Published var original:CGImage?
    @Published var filename=""
    @Published var transcript=""
    @Published var corrected=false
    @Published var cuts=[HandCut]()
    @Published var paths=[Int:Glyph]()
    @Published var kept=Set<Int>()
    @Published var manual=Set<Int>()
    @Published var focus:Int?
    @Published var reviewing=false
    @Published var reframe=false
    @Published var zoom=1.0
    @Published var status=""
    @Published var problem=""
    @Published var progress=""
    @Published var recognizing=false
    private var recognition=UUID()
    private var revision=UUID()
    private var analyzed=""
    static let threshold=0.65
    var current:HandCut? {cuts.first{$0.id==focus}}
    var busy:Bool {!progress.isEmpty}
    var count:Int {transcript.filter{!$0.isWhitespace}.count}
    var canResume:Bool {analyzed==transcript && !cuts.isEmpty}
    var selected:[HandCut] {cuts.filter{kept.contains($0.id) && paths[$0.id] != nil}}
    var distinct:Int {
        Set(selected.map(\.char).filter {ch in
            guard let n=ch.unicodeScalars.first?.value else{return false}
            return (0x3400...0x9fff).contains(n) || (0x20000...0x323af).contains(n)
        }).count
    }
    var uncertain:[HandCut] {cuts.filter{!manual.contains($0.id) && ($0.confidence<Self.threshold || paths[$0.id]==nil)}}
    var safeIDs:Set<Int> {Set(cuts.filter{($0.confidence>=Self.threshold || manual.contains($0.id)) && paths[$0.id] != nil}.map(\.id))}
    func cancelRecognition() {
        if recognizing {status=""}
        recognition=UUID();recognizing=false
    }
    func cancel() {cancelRecognition();revision=UUID();progress="";reframe=false}
    private func clearCuts() {
        cuts=[];paths=[:];kept=[];manual=[];focus=nil;reviewing=false;reframe=false;analyzed=""
    }
    private func run<T>(_ name:String,work:@escaping ()throws->T,done:@escaping (HandSession,T)->Void) {
        guard !busy else{return}
        let key=UUID()
        revision=key;progress=name;status="";problem=""
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let output=Result{try work()}
            DispatchQueue.main.async { [weak self] in
                guard let self,self.revision==key else{return}
                self.progress=""
                do {done(self,try output.get())}
                catch {self.problem=error.localizedDescription}
            }
        }
    }
    func load(_ url:URL) {
        guard url.isFileURL else{problem="请选择本机上的笔记照片或 PDF。";return}
        cancelRecognition()
        run("正在载入照片") {try PaperScan.image(url)} done:{model,source in
            model.clearCuts()
            model.original=source;model.image=source;model.corrected=false;model.zoom=1
            model.filename=url.lastPathComponent+(url.pathExtension.lowercased()=="pdf" ? " · 第 1 页":"")
            model.transcript=""
            model.recognize()
        }
    }
    func perspective() {
        guard let original else{return}
        cancelRecognition()
        if corrected {
            clearCuts();image=original;zoom=1;corrected=false;status="已恢复原图，原文已保留。";return
        }
        run("正在校正透视") {try PaperScan.straighten(original)} done:{model,img in
            model.clearCuts();model.image=img;model.corrected=true;model.zoom=1
            model.status="已校正透视，可按需重新识别。"
            if model.transcript.isEmpty {model.recognize()}
        }
    }
    // Vision can take time on its first run. Show the photo immediately and
    // never let a late result replace text the user has already corrected.
    func recognize() {
        guard let image,!recognizing else{return}
        let key=UUID(),before=transcript
        recognition=key;recognizing=true
        status="正在本机识别，也可以直接输入原文。"
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let text=(try? PaperScan.recognize(image)) ?? ""
            DispatchQueue.main.async { [weak self] in
                guard let self,self.recognition==key else{return}
                self.recognizing=false
                guard self.transcript==before,!self.reviewing else{self.status="";return}
                guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{
                    self.status="未识别出原文，请手动输入。";return
                }
                self.transcript=text;self.status="已在本机识别，请逐行校对。"
            }
        }
    }
    func analyze() {
        guard let image,!busy else{return}
        cancelRecognition()
        if canResume {reviewing=true;return}
        let text=transcript
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{problem="请按照片中的顺序输入原文。";return}
        run("正在切分并提取笔迹") {
            let cuts=try HandSample.analyze(image,text:text)
            guard !cuts.isEmpty else{throw LuobiError("没有切出文字，请核对照片中的行数与原文。")}
            var paths=[Int:Glyph]()
            for cut in cuts {
                if let glyph=autoreleasepool(invoking:{HandTrace.glyph(cut.bitmap)}),!glyph.isEmpty {
                    paths[cut.id]=glyph
                }
            }
            return (cuts,paths)
        } done:{model,result in
            model.setCuts(result.0,result.1)
        }
    }
    func setCuts(_ list:[HandCut],_ strokes:[Int:Glyph]) {
        cuts=list;paths=strokes;manual=[];kept=safeIDs;analyzed=transcript
        focus=uncertain.first?.id ?? cuts.first?.id
        reframe=false;reviewing=true;status=""
    }
    func select(_ id:Int) {focus=id;reframe=false}
    func toggle(_ id:Int) {
        guard paths[id] != nil else{return}
        if kept.contains(id){kept.remove(id)}else{kept.insert(id)}
    }
    func crop(_ box:CGRect) {
        guard let image,let id=focus else{return}
        let rect=box.standardized.intersection(.init(x:0,y:0,width:1,height:1))
        guard !rect.isNull,rect.width*Double(image.width)>=4,rect.height*Double(image.height)>=4 else{problem="请拖出能覆盖一个完整字的方框。";return}
        run("正在提取这个字") {
            let bit=try HandSample.crop(image,box:rect)
            guard let glyph=HandTrace.glyph(bit),!glyph.isEmpty else{throw LuobiError("没有找到清晰的笔画。请放大后重新框选。")}
            return (bit,glyph)
        } done:{model,result in
            guard let i=model.cuts.firstIndex(where:{$0.id==id}) else{return}
            model.cuts[i].bitmap=result.0;model.cuts[i].box=rect
            model.paths[id]=result.1;model.manual.insert(id);model.kept.insert(id)
            model.reframe=false
        }
    }
}

private struct HandTraceCard:View {
    var glyph:Glyph?
    var body:some View {
        ZStack {
            if let glyph {
                Canvas {ctx,size in
                    var line=Path()
                    for stroke in glyph {
                        for (i,p) in stroke.enumerated(){
                            let pt=CGPoint(x:p.x*size.width,y:p.y*size.height)
                            if i==0 {line.move(to:pt)}else{line.addLine(to:pt)}
                        }
                    }
                    ctx.stroke(line,with:.color(InkUI.ink),style:.init(lineWidth:max(1.1,size.width*0.027),lineCap:.round,lineJoin:.round))
                }
            } else {
                Image(systemName:"questionmark").foregroundStyle(InkUI.orange)
            }
        }
    }
}

/// SwiftUI's scrollTo on a positioned subview may use the entire photograph
/// as its target. Resolve the selected character in the document's own space.
private struct HandZoomTarget:NSViewRepresentable {
    let center:CGPoint?
    let zoom:Double
    final class Marker:NSView {
        var previous:CGPoint?
        var factor=0.0
        override var isFlipped:Bool {true}
        override func hitTest(_ point:NSPoint)->NSView? {nil}
    }
    func makeNSView(context:Context)->Marker {Marker(frame:.zero)}
    func updateNSView(_ marker:Marker,context:Context) {
        guard marker.previous != center || marker.factor != zoom else{return}
        marker.previous=center;marker.factor=zoom
        guard let center,zoom>1 else{return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.035) { [weak marker] in
            guard let marker,marker.previous==center,marker.factor==zoom,
                  let scroll=marker.enclosingScrollView,let doc=scroll.documentView else{return}
            let point=marker.convert(CGPoint(x:marker.bounds.width*center.x,y:marker.bounds.height*center.y),to:doc)
            let clip=scroll.contentView
            let size=clip.bounds.size
            let desired=NSRect(x:point.x-size.width/2,y:point.y-size.height/2,width:size.width,height:size.height)
            clip.scroll(to:clip.constrainBoundsRect(desired).origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}

private struct HandImageBoard:View {
    @ObservedObject var m:HandSession
    let image:CGImage
    @State private var draft:CGRect?
    @State private var magnify=1.0
    private func box(_ a:CGPoint,_ b:CGPoint,_ size:CGSize)->CGRect {
        let x0=(a.x/size.width).clamped(0,1),y0=(a.y/size.height).clamped(0,1)
        let x1=(b.x/size.width).clamped(0,1),y1=(b.y/size.height).clamped(0,1)
        return .init(x:min(x0,x1),y:min(y0,y1),width:abs(x1-x0),height:abs(y1-y0))
    }
    private func drawMarks(_ ctx:inout GraphicsContext,_ size:CGSize) {
        guard m.reviewing else{return}
        let affine=CGAffineTransform(scaleX:size.width,y:size.height)
        for c in m.cuts {
            let focus=c.id==m.focus
            let color=focus ? InkUI.blue:m.kept.contains(c.id) ? InkUI.green:InkUI.orange
            let p=Path(c.box.applying(affine))
            if focus{ctx.fill(p,with:.color(color.opacity(0.12)))}
            ctx.stroke(p,with:.color(color.opacity(focus ? 1:0.8)),style:.init(lineWidth:focus ? 2.3:1.1,dash:focus || m.kept.contains(c.id) ? []:[4,2]))
        }
        if let draft {
            let path=Path(draft.applying(affine))
            ctx.fill(path,with:.color(InkUI.blue.opacity(0.13)))
            ctx.stroke(path,with:.color(InkUI.blue),style:.init(lineWidth:2,dash:[5,3]))
        }
    }
    private func picture(_ size:CGSize)->some View {
        ZStack(alignment:.topLeading) {
            Image(decorative:image,scale:1).resizable().interpolation(.high)
            Canvas{ctx,size in drawMarks(&ctx,size)}
        }.frame(width:size.width,height:size.height)
            .background(HandZoomTarget(center:m.reviewing ? m.current.map{CGPoint(x:$0.box.midX,y:$0.box.midY)}:nil,zoom:m.zoom))
            .background(.white)
            .shadow(color:.black.opacity(0.14),radius:5,y:3)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local).onChanged {v in
                if m.reframe {draft=box(v.startLocation,v.location,size)}
            }.onEnded {v in
                defer{draft=nil}
                guard m.reviewing else{return}
                if m.reframe {m.crop(box(v.startLocation,v.location,size));return}
                let x=v.location.x/size.width,y=v.location.y/size.height
                let hit=m.cuts.filter{$0.box.insetBy(dx:-2/size.width,dy:-2/size.height).contains(CGPoint(x:x,y:y))}
                if let c=hit.min(by:{a,b in hypot(a.box.midX-x,a.box.midY-y)<hypot(b.box.midX-x,b.box.midY-y)}) {m.select(c.id)}
            })
    }
    var body:some View {
        GeometryReader {g in
            let iw=Double(image.width),ih=Double(image.height)
            let k=max(0.001,min((g.size.width-26)/iw,(g.size.height-26)/ih))*(m.zoom*magnify).clamped(1,9)
            let size=CGSize(width:iw*k,height:ih*k)
            ScrollView([.horizontal,.vertical]) {
                picture(size).frame(width:max(g.size.width,size.width+26),height:max(g.size.height,size.height+26))
            }
            .simultaneousGesture(MagnifyGesture().onChanged{v in magnify=v.magnification}.onEnded{v in
                m.zoom=(m.zoom*v.magnification).clamped(1,9);magnify=1
            })
        }
        .clipped().background(InkUI.surface)
    }
}

private struct HandStart:View {
    let choose:()->Void
    var body:some View {
        VStack(spacing:18) {
            ZStack {
                RoundedRectangle(cornerRadius:8).fill(.white)
                    .shadow(color:InkUI.ink.opacity(0.14),radius:8,y:5)
                VStack(alignment:.leading,spacing:10){
                    ForEach(["观察实验现象","记录测量结果","分析误差来源"],id:\.self){title in
                        HStack(spacing:5){
                            ForEach(Array(title.enumerated()),id:\.offset) {i,c in
                                Text(String(c)).font(.custom("Kaiti SC",size:21)).frame(width:23,height:23)
                                    .foregroundStyle(i==2 ? InkUI.blue:InkUI.ink.opacity(0.75))
                                    .overlay{if i==2 {Rectangle().stroke(InkUI.blue.opacity(0.7),lineWidth:1)}}
                            }
                        }.padding(.bottom,3).overlay(alignment:.bottom){Hairline()}
                    }
                }
            }.frame(width:212,height:145).rotationEffect(.degrees(-5)).padding(.bottom,8)
            VStack(spacing:7){
                Text("拖入几行本人的手写笔记").font(.system(size:17,weight:.semibold))
                Text("PNG、JPEG、HEIC 或 PDF 首页").font(.system(size:12)).foregroundStyle(InkUI.muted)
            }
            LButton("photo.on.rectangle","选择照片",strong:true,action:choose)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(InkUI.wash)
    }
}

private struct HandReview:View {
    @ObservedObject var m:HandSession
    private let columns=Array(repeating:GridItem(.flexible(),spacing:6),count:5)
    func cell(_ c:HandCut)->some View {
        let focused=m.focus==c.id,included=m.kept.contains(c.id)
        let weak=m.paths[c.id]==nil || (c.confidence<HandSession.threshold && !m.manual.contains(c.id))
        return Button{m.select(c.id)} label:{
            VStack(spacing:3){
                HandTraceCard(glyph:m.paths[c.id]).frame(width:29,height:29)
                HStack(spacing:3){
                    Text(String(c.char)).font(.system(size:12,weight:.medium))
                    Image(systemName:included ? "checkmark.circle.fill":weak ? "exclamationmark.circle":"minus.circle")
                        .font(.system(size:10)).foregroundStyle(included ? InkUI.green:weak ? InkUI.orange:InkUI.dim)
                }
            }.frame(maxWidth:.infinity).frame(height:58)
                .background(focused ? InkUI.sky:InkUI.side,in:RoundedRectangle(cornerRadius:7))
                .overlay{RoundedRectangle(cornerRadius:7).stroke(focused ? InkUI.blue:InkUI.stroke,lineWidth:focused ? 1.4:0.65)}
                .contentShape(Rectangle())
        }.buttonStyle(.plain).id(c.id)
            .help((included ? "已收录":"已排除")+" · 点击核对「"+String(c.char)+"」")
    }
    func sample<Content:View>(_ label:String,@ViewBuilder _ content:()->Content)->some View {
        VStack(spacing:5){
            content().frame(width:69,height:69).padding(4).background(.white,in:RoundedRectangle(cornerRadius:7))
                .overlay{RoundedRectangle(cornerRadius:7).stroke(InkUI.stroke)}
            Text(label).font(.system(size:11)).foregroundStyle(InkUI.muted)
        }
    }
    @ViewBuilder func comparison(_ c:HandCut)->some View {
        let added=m.kept.contains(c.id),exists=m.paths[c.id] != nil
        HStack(alignment:.top,spacing:8) {
            sample("原始笔迹"){Image(decorative:c.bitmap,scale:1).resizable().interpolation(.high).scaledToFit()}
            sample("单线预览"){HandTraceCard(glyph:m.paths[c.id])}
            VStack(alignment:.leading,spacing:5){
                HStack(spacing:6){
                    Text(String(c.char)).font(.system(size:20,weight:.semibold))
                    Text(!exists ? "未提取":m.manual.contains(c.id) ? "已重框":c.confidence<HandSession.threshold ? "需核对":"已识别")
                        .font(.system(size:11)).foregroundStyle(!exists || (c.confidence<HandSession.threshold && !m.manual.contains(c.id)) ? InkUI.orange:InkUI.muted)
                }
                LButton(added ? "minus.circle":"plus.circle",added ? "排除此字":"收录此字",boxed:true,compact:true){m.toggle(c.id)}.disabled(!exists)
                LButton("crop",m.reframe ? "取消重框":"重新框选",selected:m.reframe,boxed:true,compact:true){m.reframe.toggle()}
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.leading,6)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("逐字核对").font(.system(size:15,weight:.semibold))
                Text("\(m.kept.count) / \(m.cuts.count)").font(.system(size:12)).foregroundStyle(InkUI.muted)
                Spacer()
                LButton("text.alignleft","修改原文",compact:true){m.reviewing=false;m.reframe=false}
            }
            if let c=m.current {comparison(c)}
            Hairline()
            HStack(spacing:6){
                Text("点选查看笔画").font(.system(size:12,weight:.medium))
                Spacer()
                LButton("checkmark.shield","恢复推荐",compact:true){m.kept=m.safeIDs}
                LButton("minus.circle","全不选",compact:true){m.kept=[]}
            }
            ScrollViewReader {proxy in
                ScrollView {
                    LazyVGrid(columns:columns,spacing:6) {
                        ForEach(m.cuts){c in cell(c)}
                    }.padding(2)
                }
                .onChange(of:m.focus,initial:true) {_,id in if let id{proxy.scrollTo(id,anchor:.center)}}
            }
            NoteLine(m.uncertain.isEmpty ? "照片仅能近似提取笔画中心线，笔顺可能和原图不同。":"低置信字默认排除。点选后可重框，核对后再收录。",warn:!m.uncertain.isEmpty)
        }
    }
}

private enum HandDecision:String,Identifiable {
    case discard,ocr,change,recut,perspective
    var id:String {rawValue}
    var title:String {
        switch self {
        case .discard:return "放弃本次笔迹采集？"
        case .ocr:return "用识别结果替换已校对的原文？"
        case .change:return "换一张笔记照片？"
        case .recut:return "重新切分全部文字？"
        case .perspective:return "切换透视校正并重新核对？"
        }
    }
    var action:String {
        switch self {
        case .discard:return "放弃"
        case .ocr:return "重新识别"
        case .change:return "换照片"
        case .recut:return "重新切分"
        case .perspective:return "切换"
        }
    }
}

struct HandPanel:View {
    @ObservedObject var s:Studio
    @StateObject private var m:HandSession
    @State private var ask:HandDecision?
    @State private var replacement:URL?
    @State private var over=false

    init(s:Studio,session:HandSession?=nil) {
        self.s=s;self._m=StateObject(wrappedValue:session ?? HandSession())
    }
    private func close() {
        if m.busy {m.cancel();return}
        if m.image != nil {ask = .discard}else{s.panel=nil}
    }
    private func receive(_ url:URL) {
        guard !m.busy else{return}
        if m.image != nil {replacement=url;ask = .change}
        else {m.load(url)}
    }
    private func choose() {
        let p=NSOpenPanel()
        p.title="选择本人的手写笔记"
        p.allowedContentTypes=[.jpeg,.png,.heic,.heif,.pdf]
        p.allowsMultipleSelection=false
        if p.runModal() == .OK,let url=p.url {receive(url)}
    }
    private func save() {
        guard s.canEdit,!m.busy,!m.reframe else{return}
        let cuts=m.selected
        guard !cuts.isEmpty else{return}
        let ids=Set(cuts.map(\.id))
        do {
            let message=try Study.apply(to:s,cuts:cuts,strokes:m.paths.filter{ids.contains($0.key)})
            s.panel=nil;s.toast(message)
        }catch {m.problem=error.localizedDescription}
    }
    private func hint(_ index:String,_ title:String,_ text:String)->some View {
        HStack(alignment:.top,spacing:11){
            Text(index).font(.system(size:12,weight:.semibold,design:.rounded)).foregroundStyle(InkUI.blue)
                .frame(width:24,height:24).background(InkUI.sky,in:Circle())
            VStack(alignment:.leading,spacing:6){
                Text(title).font(.system(size:13.5,weight:.semibold))
                NoteLine(text)
            }.padding(.top,3)
        }
    }
    private var guide:some View {
        VStack(alignment:.leading,spacing:23){
            Text("怎样采集更像我的字？").font(.system(size:16,weight:.semibold))
            hint("1","拍下两三行常用字","用平时的笔在浅色纸上自然书写。尽量横平、清晰，避开阴影和密集格线。")
            hint("2","逐行校对原文","选图后自动识别中文。对照照片补齐错漏字、换行和标点，特别留意数字。")
            hint("3","核对字形后收录","已采集的字采用本人笔迹。收录至少 6 个不同常用汉字，再将书写特征用于其他字。")
            Hairline()
            NoteLine("照片只能近似还原笔画中心线，笔顺可能不同。使用前请在同样的纸上试写。")
            Spacer(minLength:0)
        }.padding(.top,10)
    }
    private var transcript:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("核对原文").font(.system(size:15,weight:.semibold))
                Spacer()
                if m.recognizing {
                    ProgressView().controlSize(.small)
                    LButton("","停止识别",compact:true){m.cancelRecognition()}
                } else {LButton("text.viewfinder","重新识别",compact:true){if m.transcript.isEmpty {m.recognize()}else{ask = .ocr}}}
            }
            NoteLine("一行对应照片里的一行。请逐字补齐换行、标点和数字，删去照片里没有的内容。")
            PaperPad(text:Binding(get:{m.transcript},set:{value in m.cancelRecognition();m.transcript=value}),placeholder:"在此输入照片上的文字…",minH:125).frame(maxHeight:.infinity)
            HStack {
                Text("\(m.transcript.split(whereSeparator:{$0.isNewline}).count) 行  ·  \(m.count) 字")
                Spacer()
                Text("最多 40 行、600 字").foregroundStyle(m.count>600 ? InkUI.orange:InkUI.dim)
            }.font(.system(size:12)).foregroundStyle(InkUI.muted)
            Hairline()
            NoteLine("照片倾斜时先校正透视。原文越准确，逐字切分越可靠。")
        }
    }
    private var viewer:some View {
        VStack(spacing:0) {
            if let image=m.image {
                HStack(spacing:8) {
                    LButton("photo","换照片",boxed:true,compact:true,action:choose)
                    Text(m.filename).font(.system(size:11.5)).lineLimit(1).truncationMode(.middle).foregroundStyle(InkUI.muted)
                    Spacer(minLength:0)
                    if !m.reviewing {
                        LButton("skew",m.corrected ? "恢复原图":"校正透视",selected:m.corrected,boxed:true,compact:true){
                            if !m.cuts.isEmpty {ask = .perspective}else{m.perspective()}
                        }
                    }
                }.padding(.horizontal,13).frame(height:48)
                Hairline()
                HandImageBoard(m:m,image:image)
                Hairline()
                HStack(spacing:5) {
                    if m.reframe {
                        Label("拖框包住「"+String(m.current?.char ?? "字")+"」的全部笔画",systemImage:"crop")
                            .font(.system(size:12,weight:.medium)).foregroundStyle(InkUI.blue)
                    }else if m.reviewing {
                        key(InkUI.green,"收录");key(InkUI.orange,"排除");key(InkUI.blue,"当前")
                    }else{
                        Text("\(image.width) × \(image.height) px").font(.system(size:11.5)).foregroundStyle(InkUI.muted)
                    }
                    Spacer()
                    LButton("minus",compact:true){m.zoom=max(1,m.zoom/1.5)}.disabled(m.zoom<=1)
                    Button(m.zoom<=1.001 ? "适合窗口":"\(Int((m.zoom*100).rounded()))%"){m.zoom=1}
                        .buttonStyle(.plain).font(.system(size:11.5).monospacedDigit()).frame(width:61)
                    LButton("plus",compact:true){m.zoom=min(9,m.zoom*1.5)}.disabled(m.zoom>=9)
                }.padding(.horizontal,12).frame(height:41)
            } else {HandStart(choose:choose)}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .clipShape(RoundedRectangle(cornerRadius:11))
            .overlay{RoundedRectangle(cornerRadius:11).stroke(over ? InkUI.blue:InkUI.stroke,lineWidth:over ? 2:1)}
            .dropDestination(for:URL.self){urls,_ in
                guard let url=urls.first,urls.count==1,!m.busy else{return false}
                receive(url);return true
            } isTargeted:{over=$0}
    }
    private func key(_ color:Color,_ title:String)->some View {
        HStack(spacing:4){Circle().fill(color).frame(width:7,height:7);Text(title).font(.system(size:11.5)).foregroundStyle(InkUI.muted)}.padding(.trailing,5)
    }
    private var footer:some View {
        HStack(spacing:9){
            if m.reviewing {
                let n=m.distinct
                Text(n>=6 ? "已选 \(n) 个不同汉字，可估计其他字的笔形。":"已选 \(n) 个不同汉字，满 6 个可迁移风格。")
                    .font(.system(size:12.5,weight:.medium))
                Text("本次同字最多 5 种写法。").font(.system(size:11.5)).foregroundStyle(InkUI.muted)
            } else {
                Label(m.status.isEmpty ? "照片仅在本机处理，收录的笔迹保存在本册。":m.status,systemImage:"lock")
                    .font(.system(size:12)).foregroundStyle(InkUI.muted)
            }
            Spacer()
            LButton("","取消",boxed:true,action:close)
            if m.reviewing {
                LButton("checkmark","收录 \(m.kept.count) 个字",strong:true,action:save)
                    .disabled(m.selected.isEmpty || !s.canEdit || m.reframe)
            } else if m.image != nil {
                LButton("viewfinder",m.canResume ? "继续核对":"逐字切分",strong:true){
                    if !m.cuts.isEmpty && !m.canResume {ask = .recut}else{m.analyze()}
                }.disabled(m.count==0)
            }
        }.padding(.horizontal,22).frame(height:63)
    }
    var body:some View {
        VStack(spacing:0) {
            DialogTitle(symbol:"signature",text:"从笔记采集笔迹",detail:"\(String(s.book.name.prefix(35)))  ·  个人字库",onClose:close)
                .padding(.horizontal,22).frame(height:73)
            Hairline()
            HStack(spacing:23) {
                viewer
                Group {
                    if m.image==nil {guide}
                    else if m.reviewing {HandReview(m:m)}
                    else {transcript}
                }.frame(width:315)
            }.padding(.horizontal,22).padding(.vertical,18).frame(maxHeight:.infinity)
            Hairline()
            footer
        }
        .frame(width:925,height:615).background(.white).foregroundStyle(InkUI.ink)
        .disabled(m.busy)
        .overlay {
            if m.busy {
                ZStack {
                    Color.white.opacity(0.64)
                    HStack(spacing:13){
                        ProgressView().controlSize(.small)
                        Text(m.progress).font(.system(size:13,weight:.medium))
                        LButton("","取消",boxed:true,compact:true){m.cancel()}
                    }.padding(17).background(.regularMaterial,in:RoundedRectangle(cornerRadius:13))
                }
            }
        }
        .interactiveDismissDisabled(m.image != nil || m.busy)
        .alert(item:$ask){action in
            Alert(title:Text(action.title),message:Text(action == .ocr ? "识别失败时保留原文。":"未收录的选字和手动框选将丢失，原始照片保持不变。"),
                  primaryButton:.destructive(Text(action.action)){
                    switch action {
                    case .discard:s.panel=nil
                    case .ocr:m.recognize()
                    case .change:if let url=replacement {m.load(url)};replacement=nil
                    case .recut:m.analyze()
                    case .perspective:m.perspective()
                    }
                  },secondaryButton:.cancel(Text("返回")))
        }
        .alert("笔迹采集",isPresented:Binding(get:{!m.problem.isEmpty},set:{if !$0{m.problem=""}})){
            Button("好"){m.problem=""}
        }message:{Text(m.problem)}
        .onDisappear{m.cancel()}
    }
}

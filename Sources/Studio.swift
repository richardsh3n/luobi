import Combine
import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers

enum Panel:String,Identifiable {
    case faces,writer,handwriting,device,codexEdit,assistant,glyphs,spreadsheet,importer,newBook,codex,health,guide,paperTools
    var id:String{rawValue}
}
enum PaperTool:String,CaseIterable {
    case pointer="选择", text="文字",table="表格",plot="曲线",formula="公式",reference="对纸点",pencil="手绘"
    var image:String {
        switch self {
        case .pointer:return "cursorarrow"
        case .text:return "text.cursor"
        case .table:return "tablecells"
        case .plot:return "chart.xyaxis.line"
        case .formula:return "function"
        case .reference:return "scope"
        case .pencil:return "pencil.tip"
        }
    }
    var kind:FieldKind {
        switch self {case .table:return .table;case .plot:return .plot;case .formula:return .formula;case .pencil:return .drawing;default:return .text}
    }
}

struct HistoryItem {
    let book:Notebook
    let current:Int
    let focus:UUID?
}

final class RenderFlag: @unchecked Sendable {
    private let lock=NSLock()
    private var value=false
    func cancel(){lock.lock();value=true;lock.unlock()}
    var cancelled:Bool {lock.lock();defer{lock.unlock()};return value}
}
final class Studio:ObservableObject {
    var codexRequest=""
    @Published var chatVisible=false
    @Published var liveEnabled=false
    @Published var liveNote="仅本机编辑"
    @Published var showInk=true
    var liveID:String?
    let chat=ChatHistory()
    @Published private(set) var book:Notebook {didSet {liveID=nil}}
    // A registration belongs to one displayed sheet, even when two pages are both A4.
    @Published var alignedRevision:Int?
    @Published private(set) var current=0 {didSet {if current != oldValue {alignedRevision=nil}}}
    @Published var sub=0 {didSet {if sub != oldValue {alignedRevision=nil;referenceA=nil}}}
    @Published var focus:UUID?
    @Published var panel:Panel?
    @Published var tool:PaperTool = .pointer
    @Published var tab=0
    @Published var result=LayoutResult()
    @Published var background:CGImage?
    @Published var overlaps=[Pt]()
    var overlapNote:String? {
        guard let pt=overlaps.first else{return nil}
        return "笔迹可能盖住印刷内容。首处距纸张左边 \(decimal(pt.x,1)) mm、上边 \(decimal(pt.y,1)) mm。打开底图查看橙圈，核对后可继续。"
    }
    @Published var thumbnails=[Int:CGImage]()
    @Published var computing=false
    @Published var checkingPrint=false
    @Published var markingStart=false
    @Published var loading:String?
    @Published var dirty=false
    @Published var file:URL?
    @Published var zoom=1.0
    @Published var showBackdrop=true
    @Published var displayZones=false
    @Published var showTravel=false
    @Published var notice=""
    @Published var alertText=""
    @Published var history=[HistoryItem]()
    @Published var redoList=[HistoryItem]()
    @Published var referenceA:Pt?
    @Published var analysis:ScanResult?
    @Published var seedGlyph=""
    @Published var assistantText=""
    @Published var dragOver=false
    @Published private(set) var pendingRecoveries:[URL]=[]
    var restoreAvailable:Bool {!pendingRecoveries.isEmpty}
    private(set) var sessionRecovery=Studio.newRecovery()
    static func newRecovery()->URL {support.appendingPathComponent("自动恢复-"+UUID().uuidString+".luobi")}
    func resumeRecovery(_ url:URL) {
        sessionRecovery=url
        pendingRecoveries.removeAll{$0==url}
    }
    @Published var showSidebar=true
    @Published var showInspector=true
    var timeline=Timeline(.init(),.demo)
    var ink=CGMutablePath() as CGPath
    var trail=CGMutablePath() as CGPath
    var progress=Playback()
    let controller=Controller()
    var doc:Manuscript {book.pages[current.clamped(0,book.pages.count-1)]}
    var page:PagePlan {result.pages[sub.clamped(0,result.pages.count-1)]}
    var activeIndex:Int? {doc.zones.firstIndex{$0.id==focus}}
    var zone:Zone? {if let i=activeIndex{return doc.zones[i]};return nil}
    var canEdit:Bool {!controller.phase.busy && loading==nil && !controller.checkingB}
    var ready:Bool {!computing && !checkingPrint && loading==nil && result.issue==nil}
    var blocked:String? {
        if let error=result.issue {return error}
        if let e=page.warnings.first {return e}
        if !page.missing.isEmpty {return "缺字  "+String(result.missingList.prefix(8))}
        return nil
    }
    var totalMarks:Int {doc.zones.count}
    var pageLabel:String {"第 \(current+1) 页 · \(doc.title)"+(result.pages.count>1 ? "  \(sub+1)/\(result.pages.count)":"")}
    var test:Bool
    private var lastEdit=0.0
    private var lastKey=""
    private var toastTag=UUID()
    private var revision=UUID()
    private var ioRevision=UUID()
    private var flag:RenderFlag?
    private var drawingWork:DispatchWorkItem?
    private var allWork:DispatchWorkItem?
    private let drawQueue=DispatchQueue(label:"Luobi.Layout",qos:.userInitiated)
    private let thumbQueue=DispatchQueue(label:"Luobi.Thumbnails",qos:.utility)
    private let archiveQueue=DispatchQueue(label:"Luobi.Drafts",qos:.utility)
    private var saveWork:DispatchWorkItem?
    private var watch:AnyCancellable?
    private var displayedDocumentID=UUID()
    private var previewDone=false
    static var support:URL {FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Luobi",isDirectory:true)}
    static var recovery:URL {support.appendingPathComponent("自动恢复.luobi")}
    init(test:Bool=false) {
        self.test=test
        let b=Templates.engine(sample:true)
        book=b;current=b.preferred
        if !test {
            let files=(try? FileManager.default.contentsOfDirectory(at:Self.support,includingPropertiesForKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey])) ?? []
            pendingRecoveries=files.compactMap { url -> (URL,Date)? in
                let name=url.deletingPathExtension().lastPathComponent
                guard url.pathExtension=="luobi", name=="自动恢复" || (name.hasPrefix("自动恢复-") && UUID(uuidString:String(name.dropFirst(5))) != nil),
                      let info=try? url.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]),
                      info.isRegularFile==true,info.isSymbolicLink != true else{return nil}
                return (url,info.contentModificationDate ?? .distantPast)
            }.sorted{$0.1 > $1.1}.map{$0.0}
        }
        watch=controller.$profile.dropFirst().sink{[weak self] p in
            if let self {self.timeline=Timeline(self.page,p,anchor:self.doc.defaultRef.a);self.objectWillChange.send()}
        }
        refresh()
    }
    func toast(_ text:String) {
        notice=text;let id=UUID();toastTag=id
        DispatchQueue.main.asyncAfter(deadline:.now()+3.4) {[weak self] in if self?.toastTag==id {self?.notice=""}}
    }
    func error(_ s:String){alertText=s}
    // Single source for the clean path-only preview. It never promotes a
    // backdrop or an empty field's guide to a mark on paper.
    func viewInkOnly() {
        selectZone(nil);showInk=true;showBackdrop=false
        displayZones=false;showTravel=false;progress.reset()
    }
    var firstInkField:String {
        doc.zones.first{page.ranges[$0.id]?.contains(0)==true}?.name ?? "正文"
    }
    @discardableResult func showFirstInk()throws->String {
        guard ready else {throw LuobiError(result.issue ?? "正在检查页面，请稍候。")}
        if let issue=blocked {throw LuobiError(issue)}
        guard let p=page.strokes.first?.first else {throw LuobiError("本页还没有要写的笔迹。")}
        let ref=doc.defaultRef
        let d=p-ref.a
        func delta(_ value:Double,_ positive:String,_ negative:String)->String? {
            guard abs(value)>=0.05 else{return nil}
            return (value<0 ? negative:positive)+" "+decimal(abs(value),1)+" mm"
        }
        let offset=[delta(d.x,"向右","向左"),delta(d.y,"向下","向上")].compactMap{$0}.joined(separator:"，")
        selectZone(nil);progress.reset();zoom=1;displayZones=false;showTravel=false
        showInk=true;showBackdrop=true;markingStart=true
        let location=offset.isEmpty ? "与 A 点重合":"相对 A 点"+offset
        return "用\(ref.name)对准 A 点。第一笔在「\(firstInkField)」，\(location)。\n这里只标位置，机器没有移动。"
    }
    func toggleBackdrop() {
        markingStart=false
        if showBackdrop && showInk {viewInkOnly()}
        else {showBackdrop=true;showInk=true;progress.reset()}
    }
    func show(_ p:Panel) {
        guard !controller.phase.busy else{return}
        if p == .device && !ready {toast("正在检查页面，请稍候。");return}
        if p == .glyphs {seedGlyph=String(result.missingList.prefix(1))}
        progress.reset();panel=p
    }
    var snapshot:HistoryItem {HistoryItem(book:book,current:current,focus:focus)}
    private func load(_ item:HistoryItem) {
        alignedRevision=nil;referenceA=nil
        book=item.book;current=item.current;focus=item.focus;showInk=true
        sub=0;thumbnails=[:];lastKey="";dirty=true;analysis=nil
        refresh();scheduleSave()
    }
    func undo(){
        guard canEdit,let last=history.popLast() else{return}
        redoList.append(snapshot);load(last)
    }
    func redo(){
        guard canEdit,let next=redoList.popLast() else{return}
        history.append(snapshot);load(next)
    }
    func mutate(_ key:String="",refreshNow:Bool=false,_ body:(inout Notebook)->Void) {
        guard canEdit else{return}
        let old=snapshot,when=ProcessInfo.processInfo.systemUptime
        var updated=book;body(&updated)
        guard !updated.pages.isEmpty,updated != book else{return}
        if key.isEmpty || lastKey != key || when-lastEdit>0.85 {
            history.append(old)
            if history.count>45 {history.removeFirst()}
        }
        lastEdit=when;lastKey=key;redoList.removeAll()
        if updated.pages.count != book.pages.count || updated.pages[current].reference != doc.reference ||
            updated.pages[current].background != doc.background || updated.pages[current].paperSize != doc.paperSize {alignedRevision=nil}
        book=updated;dirty=true;showInk=true
        if current>=book.pages.count {current=book.pages.count-1}
        if focus != nil && zone==nil {focus=nil}
        if old.book.pages.count != book.pages.count || old.book.custom != book.custom {thumbnails.removeAll()}
        if old.book.pages[old.current].background != doc.background {analysis=nil}
        refresh(debounce:!refreshNow);scheduleSave()
    }
    func edit(_ key:String="",_ body:(inout Manuscript)->Void) {
        let i=current
        mutate(key){body(&$0.pages[i])}
    }
    func editStyle(_ key:String="",_ body:(inout Format)->Void) {
        edit(key) {p in var f=p.style;body(&f);f.normalize();p.resize(f)}
    }
    func editZone(_ key:String="",_ body:(inout Zone)->Void) {
        guard let i=activeIndex else{return}
        edit(key.isEmpty ? "":key+String(i)){p in if p.zones.indices.contains(i) {body(&p.zones[i])}}
    }
    func replace(_ b:Notebook,file:URL?=nil) {
        guard canEdit else{return}
        saveWork?.cancel()
        setLive(false);chat.reset();codexRequest="";showInk=true
        alignedRevision=nil
        book=b;current=b.preferred.clamped(0,b.pages.count-1);sub=0;focus=nil;tab=0
        tool = .pointer;referenceA=nil;zoom=1;showBackdrop=true;displayZones=false;showTravel=false
        history=[];redoList=[];dirty=false;lastKey="";self.file=file
        thumbnails.removeAll();background=nil;analysis=nil;panel=nil
        refresh()
    }
    func selectPage(_ i:Int) {
        guard canEdit,book.pages.indices.contains(i) else{return}
        current=i;sub=0;focus=nil;tab=0;zoom=1;tool = .pointer;referenceA=nil;lastKey=""
        analysis=nil;background=nil;result = .init();ink=CGMutablePath();trail=CGMutablePath()
        refresh()
    }
    func turn(_ by:Int) {
        if result.pages.indices.contains(sub+by) {sub+=by;rebuildInk();controller.forgetBounds()}
        else {selectPage(current+by)}
    }
    func selectZone(_ id:UUID?) {
        markingStart=false
        focus=id;tab=0;tool = .pointer;referenceA=nil;lastKey=""
        if id != nil {showInspector=true;showInk=true}
    }
    func refresh(debounce:Bool=false) {
        let tag=UUID();revision=tag
        progress.reset();computing=true;checkingPrint=false;markingStart=false;overlaps=[]
        controller.forgetBounds()
        if controller.origin != nil && controller.registration.size != doc.paperSize {controller.pageReferenceChanged()}
        let b=book,n=current
        drawingWork?.cancel();allWork?.cancel()
        let flag=RenderFlag(); self.flag?.cancel();self.flag=flag
        let op=DispatchWorkItem { [weak self] in
            let p=b.resolved(n)
            let result=Typesetter.make(p,cancelled:{flag.cancelled})
            let back=PlotDrawing.background(p)
            let thumb=PlotDrawing.thumb(result.pages[0],page:p,maxEdge:165,backdrop:true)
            DispatchQueue.main.async {
                guard let self,self.revision==tag else{return}
                self.result=result;self.sub=self.sub.clamped(0,result.pages.count-1)
                self.background=back;self.computing=false
                self.thumbnails[n]=thumb;self.rebuildInk()
                self.updateThumbnails(b,except:n,revision:tag)
            }
        }
        drawingWork=op
        drawQueue.asyncAfter(deadline:.now()+(debounce ? 0.11:0),execute:op)
    }
    private func updateThumbnails(_ b:Notebook,except:Int,revision tag:UUID) {
        let rem=b.pages.indices.filter{$0 != except && (thumbnails[$0]==nil || b.pages[$0].zones.contains{$0.graph?.source != nil})}
        let operation=DispatchWorkItem{ [weak self] in
            for j in rem {
                let valid=DispatchQueue.main.sync{self?.revision==tag}
                if !valid {return}
                autoreleasepool {
                    let p=b.resolved(j)
                    let result=Typesetter.make(p)
                    if let img=PlotDrawing.thumb(result.pages[0],page:p,maxEdge:165,backdrop:true) {
                        DispatchQueue.main.async{ [weak self] in if self?.revision==tag {self?.thumbnails[j]=img} }
                    }
                }
            }
        }
        allWork=operation;thumbQueue.asyncAfter(deadline:.now()+0.16,execute:operation)
    }
    private func rebuildInk(){
        progress.reset()
        markingStart=false;checkingPrint=false
        timeline=Timeline(page,controller.profile,anchor:doc.defaultRef.a)
        ink=PlotDrawing.inkPath(page.strokes)
        let path=CGMutablePath()
        var last=doc.defaultRef.a
        for line in page.strokes {
            if let a=line.first,let b=line.last {path.move(to:last.cg);path.addLine(to:a.cg);last=b}
        }
        if !page.strokes.isEmpty {path.move(to:last.cg);path.addLine(to:doc.defaultRef.a.cg)}
        trail=path;objectWillChange.send()
        overlaps=[]
        if let image=background,!page.strokes.isEmpty {
            checkingPrint=true
            let sheet=sub,tag=revision,plan=page,paper=doc,work=flag
            drawQueue.async { [weak self] in
                if work?.cancelled==true{return}
                let hits=PrintedOverlap.check(plan,paper:paper,background:image,cancelled:{work?.cancelled==true})
                DispatchQueue.main.async {
                    guard let self,self.sub==sheet,self.revision==tag else{return}
                    self.overlaps=hits;self.checkingPrint=false
                }
            }
        }
    }
    func scheduleSave() {
        if test{return}
        saveWork?.cancel()
        let location=sessionRecovery
        var b=book;b.preferred=current
        let op=DispatchWorkItem { [weak self] in
            do {
                try FileManager.default.createDirectory(at:Self.support,withIntermediateDirectories:true)
                try b.save(to:location)
            } catch {DispatchQueue.main.async{ [weak self] in self?.toast("自动恢复未写入，请手动保存。")}}
        }
        saveWork=op;archiveQueue.asyncAfter(deadline:.now()+1.1,execute:op)
    }
    func clearRecovery() {
        if test{return}
        saveWork?.cancel()
        let location=sessionRecovery
        archiveQueue.sync {if FileManager.default.fileExists(atPath:location.path){try? FileManager.default.removeItem(at:location)}}
        sessionRecovery=Self.newRecovery()
    }
    func addZone(_ area:Area,kind:FieldKind,manual:Glyph?=nil) {
        if doc.zones.count>=100 {toast("一页最多 100 个区域。");return}
        let index=doc.zones.filter{$0.kind==kind}.count+1
        var z=Zone(name:kind.rawValue+" \(index)",text:"",area:area,kind:kind)
        if kind == .plot {
            let source=doc.zones.first(where:{$0.kind == .table && !$0.text.isEmpty})
            z.graph=GraphSpec(caption:"",xlabel:"",ylabel:"",source:source?.id)
        }
        if kind == .table {z.table=TableSpec(rows:4,columns:3,rules:doc.template == .none && doc.background==nil,headings:false)}
        if kind == .drawing {z.paths=manual}
        edit {p in
            if p.zones.isEmpty && !p.text.isEmpty {
                if kind == .text {z.text=p.text}
                else {
                    // Retain the existing free-flow text and flag any overlap.
                    p.zones.append(.init(name:"原正文",text:p.text,area:p.style.body))
                }
                p.text=""
            }
            p.zones.append(z)
        }
        selectZone(z.id)
        if kind == .table || (kind == .plot && z.graph?.source==nil) {show(.spreadsheet)}
    }
    func moveZone(_ id:UUID,_ rect:Area) {
        guard let i=doc.zones.firstIndex(where:{$0.id==id}) else{return}
        let s=doc.style
        var a=rect
        a.w=a.w.clamped(3,s.width);a.h=a.h.clamped(3,s.height)
        a.x=a.x.clamped(0,s.width-a.w);a.y=a.y.clamped(0,s.height-a.h)
        edit("move-\(id)"){$0.zones[i].area=a}
    }
    func deleteZone() {
        guard let z=zone else{return}
        edit{$0.zones.removeAll{$0.id==z.id}};selectZone(nil)
    }
    func setTool(_ mode:PaperTool){
        markingStart=false
        if mode == .reference {showBackdrop=true}
        tool=mode;referenceA=nil
        if mode != .pointer {selectZone(nil);tool=mode}
    }
    private func singleReference(at p:Pt)->ReferencePair {
        let w=doc.style.width
        let dx=max(12.0,min(60.0,w*0.25))
        let bx=p.x+dx <= w ? p.x+dx : max(0,p.x-dx)
        return ReferencePair(name:"自选参照点",a:p,b:Pt(bx,p.y))
    }
    func moveReferenceA(_ p:Pt) {
        let ref=singleReference(at:p)
        guard ref.checked(doc.paperSize) else{return}
        edit{$0.reference=ref}
        referenceA=p
        controller.pageReferenceChanged()
        toast("已移动 A 点，可继续拖动或点「完成」。")
    }
    func setReference(_ p:Pt) {
        if let a=referenceA {
            if a.dist(p)<10 {toast("两点距离不足 10 mm，可点「完成」只用 A 点，或选更远的 B 点。");return}
            edit{$0.reference=ReferencePair(name:"自选线左端",a:a,b:p)}
            controller.pageReferenceChanged();setTool(.pointer);toast("已保存 A/B 两个对纸点。")
        } else {
            let ref=singleReference(at:p)
            edit{$0.reference=ref}
            referenceA=p
            controller.pageReferenceChanged()
            toast("已设参照点 A（可点「完成」直接用，或再点 B 校偏）")
        }
    }
    func finishSingleReference() {
        setTool(.pointer)
        toast("已保存自选参照点 A。")
    }
    func addPage() {
        guard book.pages.count<100 else{toast("一本报告最多 100 页。");return}
        var p=Manuscript(title:"空白页");p.style=doc.style
        mutate{$0.pages.insert(p,at:current+1)};selectPage(current+1)
    }
    func removePage() {
        guard book.pages.count>1 else{return}
        let n=current;mutate{$0.pages.remove(at:n)};selectPage(min(n,book.pages.count-1))
    }
    func fitPage() {
        if !doc.zones.isEmpty {
            edit{p in for i in p.zones.indices where p.zones[i].kind == .text {p.zones[i].fit=true}}
            toast("文字区已开启自动缩小，无法容纳的内容会单独提示。");return
        }
        if let f=Typesetter.fit(doc.text,doc.style.body,doc.style) {
            editStyle{$0=f};toast("已按一页排版，字高 \(decimal(f.size)) mm。")
        } else {toast("缩到 2.5 mm 仍写不下，保留自动分页。")}
    }
    @discardableResult func autoFillZones(from rawText:String)->Int {
        guard canEdit else{return 0}
        let segments=Typesetter.text(rawText)
            .components(separatedBy:"\n")
            .map{$0.trimmingCharacters(in:.whitespaces)}
            .filter{!$0.isEmpty}
        guard !segments.isEmpty else{toast("没有可排入的文字内容。");return 0}
        let textIndices=doc.zones.indices.filter{doc.zones[$0].enabled && doc.zones[$0].kind == .text && !doc.zones[$0].isLegend}
        var filled=0
        edit {p in
            p.style.face=p.style.face ?? .pen
            p.style.penRhythm=true
            p.style.script = .natural
            if !textIndices.isEmpty {
                let targets=textIndices.filter{p.zones[$0].text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
                let slots=targets.isEmpty ? textIndices:targets
                for (offset,idx) in slots.enumerated() {
                    guard offset<segments.count else{break}
                    if offset==slots.count-1 && segments.count>slots.count {
                        p.zones[idx].text=segments[offset...].joined(separator:"\n")
                    } else {
                        p.zones[idx].text=segments[offset]
                    }
                    p.zones[idx].fit=true
                    filled+=1
                }
            } else {
                p.text=segments.joined(separator:"\n")
                filled=segments.count
            }
        }
        if textIndices.isEmpty {fitPage()}
        toast("已排入 \(filled) 处自然手写内容。")
        return filled
    }
    func autoDetectZones() {
        guard canEdit,let bg=background,loading==nil else{return}
        loading="正在识别底图空位"
        DispatchQueue.global(qos:.userInitiated).async {
            let scan=PaperScan.analyze(bg)
            DispatchQueue.main.async {
                self.loading=nil
                self.analysis=scan
                if !scan.cells.isEmpty {
                    let zones=scan.zones(style:self.doc.style)
                    self.edit {p in
                        if p.zones.isEmpty {p.zones=zones}
                        if let ref=scan.header {
                            let r=ReferencePair(name:ref.name,a:Pt(ref.a.x*p.style.width,ref.a.y*p.style.height),b:Pt(ref.b.x*p.style.width,ref.b.y*p.style.height))
                            if r.checked(p.paperSize){p.reference=r}
                        }
                    }
                    self.displayZones=true
                    self.chat.receipt("已识别 \(zones.count) 个填写区。")
                } else if let r=scan.ruling {
                    self.editStyle{$0=r.apply($0)}
                    self.chat.receipt("未检测到独立表格框，已按 \(r.lines) 条横线适配排版。")
                } else {
                    self.chat.receipt("未自动识别到空位，可直接点画布左侧「文字」工具拖框。")
                }
            }
        }
    }
    func chooseSample(_ key:String) {
        if !askToReplace() {return}
        switch key {
        case "engine":replace(Templates.engine(sample:false))
        case "demo":replace(Templates.engine(sample:true))
        case "lab":replace(Templates.lab())
        case "calibrate":replace(Templates.calibration())
        case "notes":replace(Notebook(name:"山路手记",pages:[.example]))
        default:replace(.plain())
        }
    }
}
final class Playback:ObservableObject {
    @Published var playing=false
    @Published var fraction=1.0
    @Published var rate=40.0
    private var clock:Timer?
    func reset(){stop();fraction=1}
    func stop(){clock?.invalidate();clock=nil;playing=false}
    func toggle(_ duration:Double) {
        if playing {stop();return}
        if duration<=0{return}
        if fraction>=0.999999 {fraction=0}
        playing=true;var last=ProcessInfo.processInfo.systemUptime
        let t=Timer(timeInterval:1.0/30,repeats:true){[weak self] t in
            guard let self else{t.invalidate();return}
            let now=ProcessInfo.processInfo.systemUptime
            self.fraction=min(1,self.fraction+(now-last)*self.rate/duration);last=now
            if self.fraction>=1 {self.stop()}
        }
        RunLoop.main.add(t,forMode:.common);clock=t
    }
}

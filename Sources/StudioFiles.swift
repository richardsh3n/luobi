import SwiftUI
import PDFKit
import UniformTypeIdentifiers

extension Studio {
    func askToReplace()->Bool {
        guard canEdit else{return false}
        if !dirty{return true}
        let a=NSAlert()
        a.messageText="保存「\(book.name)」的更改？"
        a.informativeText="未保存的编辑可能丢失。"
        a.addButton(withTitle:"保存");a.addButton(withTitle:"取消");a.addButton(withTitle:"放弃更改")
        let r=a.runModal()
        if r == .alertFirstButtonReturn {return save()}
        if r == .alertThirdButtonReturn {clearRecovery();return true}
        return false
    }
    func openProject(_ external:URL?=nil) {
        guard canEdit,panel != .device else{NSSound.beep();return}
        var url=external
        if url==nil {
            let dialog=NSOpenPanel();dialog.allowedContentTypes=[ManuscriptFiles.projectType]
            dialog.prompt="打开手稿";dialog.allowsMultipleSelection=false
            guard dialog.runModal() == .OK else{return};url=dialog.url
        }
        guard let url else{return}
        do {
            let restore=pendingRecoveries.contains(url)
            if !restore,dirty,let file,file.resolvingSymlinksInPath()==url.resolvingSymlinksInPath() {
                toast("这份手稿已打开，当前修改尚未保存。");return
            }
            var b=try Notebook.read(url)
            let wasDirty=dirty
            guard askToReplace() else{return}
            // Save As can have replaced the very file we are opening.
            if wasDirty && !dirty && file==url {b=try Notebook.read(url)}
            if restore {resumeRecovery(url)}
            replace(b,file:restore ? nil:url)
            dirty=restore
            if !restore{NSDocumentController.shared.noteNewRecentDocumentURL(url)}
        } catch { self.error("无法打开手稿。"+error.localizedDescription) }
    }
    @discardableResult func save(as saveAs:Bool=false)->Bool {
        guard canEdit else{return false}
        var target=file
        if saveAs || file==nil {
            target=destination(book.name,ext:"luobi",title:"保存手稿")
        }
        guard let target else{return false}
        do {
            var b=book;b.preferred=current
            try b.save(to:target)
            file=target;dirty=false;clearRecovery()
            NSDocumentController.shared.noteNewRecentDocumentURL(target);toast("已保存  "+target.lastPathComponent)
            return true
        } catch { self.error("保存失败。"+error.localizedDescription);return false }
    }
    func destination(_ name:String,ext:String,title:String)->URL? {
        let p=NSSavePanel()
        p.nameFieldStringValue=name.replacingOccurrences(of:"/",with:"-")+"."+ext
        p.allowedContentTypes=[UTType(filenameExtension:ext) ?? .data];p.prompt=title;p.canCreateDirectories=true
        return p.runModal() == .OK ? p.url:nil
    }
    func export(_ ext:String,backdrop:Bool) {
        guard ready else{toast("请先处理排版问题。");return}
        let suffix=ext=="pdf" ? " · 仅笔迹":" · 第\(current+1)页"+(ext=="png" && backdrop ? " · 套写对照图（仅供预览）":" · 仅笔迹")
        guard let url=destination(book.name+suffix,ext:ext,title:"导出") else{return}
        let b=book,p=doc,plan=page
        loading="正在导出"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let bytes:Data
                if ext=="pdf" {bytes=try PlotDrawing.pdf(b,backdrop:false)}
                else if ext=="svg"{bytes=try Data(ManuscriptFiles.svg(plan,format:p.style).utf8)}
                else {bytes=try PlotDrawing.preview(plan,page:p,maxEdge:2800,backdrop:backdrop)}
                try bytes.write(to:url,options:.atomic)
                DispatchQueue.main.async{self.loading=nil;self.toast("已导出  "+url.lastPathComponent)}
            }catch{DispatchQueue.main.async{self.loading=nil;self.error(error.localizedDescription)}}
        }
    }
    func getSource(_ forPaper:Bool) {
        guard canEdit else{return}
        let p=NSOpenPanel()
        p.title=forPaper ? "导入印刷底图（只用于定位）":"提取正文"
        p.allowedContentTypes=forPaper ? [.pdf,.image]:ManuscriptFiles.inputTypes
        p.prompt=forPaper ? "用作底图":"导入文字"
        guard p.runModal() == .OK,let url=p.url else{return}
        if forPaper {paperFrom(url)} else {textFrom(url)}
    }
    func textFrom(_ url:URL) {
        guard canEdit else{return}
        let active=zone
        let inZone=active?.kind == .text || active?.kind == .formula
        if !inZone && !askToReplace(){return}
        if inZone && active?.text.isEmpty==false {
            let a=NSAlert();a.messageText="替换「\(active?.name ?? "")」的文字？";a.addButton(withTitle:"替换");a.addButton(withTitle:"取消")
            if a.runModal() != .alertFirstButtonReturn{return}
        }
        loading="正在提取正文"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let (str,ocr)=try ManuscriptFiles.loadText(url)
                DispatchQueue.main.async {
                    self.loading=nil
                    if inZone {self.editZone{$0.text=str}}
                    else {self.replace(.plain(str,name:url.deletingPathExtension().lastPathComponent));self.dirty=true;self.scheduleSave()}
                    self.toast(ocr ? "已用本机 OCR 识别，请核对数字、单位和上下标。":"已提取文字，建议核对段落和分页。")
                }
            }catch {DispatchQueue.main.async{self.loading=nil;self.error(error.localizedDescription)}}
        }
    }
    func paperFrom(_ url:URL) {
        guard canEdit,askToReplace() else{return}
        loading="正在分析底图和对纸点"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let isPDF=url.pathExtension.lowercased()=="pdf"
                let pdf=isPDF ? PDFDocument(url:url):nil
                let count=pdf?.pageCount ?? 1
                guard (1...40).contains(count) else{throw LuobiError("一份底图最多导入 40 页，请分段导入。")}
                var b=Notebook(name:url.deletingPathExtension().lastPathComponent,pages:[],templateKey:"paper")
                var first:ScanResult?
                var size=0
                for i in 0..<count {
                    let p=try autoreleasepool{()throws->Manuscript in
                        let image=try PaperScan.image(url,page:i)
                        var doc=Manuscript(title:"第 \(i+1) 页")
                        doc.style=Format.handwrittenA4()
                        if let page=pdf?.page(at:i) {
                            let dim=page.bounds(for:.cropBox)
                            let swapped=abs(page.rotation/90)%2==1
                            let w=(swapped ? dim.height:dim.width)*25.4/72,h=(swapped ? dim.width:dim.height)*25.4/72
                            guard (40...600).contains(w),(40...600).contains(h) else{throw LuobiError("底图纸张尺寸需在 40–600 mm 之间，检查 PDF 比例。")}
                            doc.style.width=(w*10).rounded()/10;doc.style.height=(h*10).rounded()/10
                            if abs(w-210)<0.6 && abs(h-297)<0.6 {doc.style.choose(.a4)}
                        } else if image.width>image.height {doc.style.width=297;doc.style.height=210}
                        doc.style.normalize()
                        guard let encoded=PaperScan.jpeg(image) else{throw LuobiError("无法保存此页底图。")}
                        doc.background=encoded;size+=encoded.count
                        guard size<84*1024*1024 else{throw LuobiError("底图较大，请按章节拆分 PDF 再导入。")}
                        doc.backgroundName=url.lastPathComponent
                        let scan=PaperScan.analyze(image)
                        if i==0 {first=scan}
                        if let line=scan.header {
                            let f=doc.style
                            let r=ReferencePair(name:line.name,a:Pt(line.a.x*f.width,line.a.y*f.height),b:Pt(line.b.x*f.width,line.b.y*f.height))
                            if r.checked(doc.paperSize){doc.reference=r}
                        }
                        if !scan.cells.isEmpty {
                            doc.zones=scan.zones(style:doc.style)
                        } else if let ruling=scan.ruling {
                            doc.style=ruling.apply(doc.style)
                        }
                        return doc
                    }
                    b.pages.append(p)
                }
                let compiled=b,scan=first,totalZones=b.pages.reduce(0){$0+$1.zones.count}
                DispatchQueue.main.async{
                    self.loading=nil;self.replace(compiled);self.dirty=true;self.analysis=scan;self.scheduleSave()
                    self.showBackdrop=true;self.displayZones=true;self.showInspector=true;self.chatVisible=true
                    self.chat.receipt("已导入底图「\(url.lastPathComponent)」共 \(compiled.pages.count) 页，自动识别 \(totalZones) 个填写区。已默认开启自然手写（清松行楷），原 PDF 底图仅作视觉对齐、绝不发给写字机。可点「剪贴板排入空位」或直接发指令让 AI 排版。")
                }
            } catch{DispatchQueue.main.async{self.loading=nil;self.error(error.localizedDescription)}}
        }
    }
    func analyzePaper() {
        guard let bg=background,analysis==nil,loading==nil else{return}
        loading="正在查找表格和横线"
        DispatchQueue.global(qos:.userInitiated).async {
            let result=PaperScan.analyze(bg)
            DispatchQueue.main.async{self.loading=nil;self.analysis=result}
        }
    }
    func rectify() {
        guard let bg=background else{return}
        loading="正在校正照片";panel=nil
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let adjusted=try PaperScan.straighten(bg)
                guard let data=PaperScan.jpeg(adjusted) else{throw LuobiError("无法生成校正底图。")}
                let scan=PaperScan.analyze(adjusted)
                DispatchQueue.main.async{
                    self.loading=nil
                    self.edit{p in
                        p.background=data;p.reference=nil
                        if let r=scan.header {
                            let w=p.style.width,h=p.style.height
                            let ref=ReferencePair(name:r.name,a:Pt(w*r.a.x,h*r.a.y),b:Pt(w*r.b.x,h*r.b.y))
                            if ref.checked(p.paperSize){p.reference=ref}
                        }
                    }
                    self.analysis=scan;self.controller.pageReferenceChanged();self.toast("底图已校正，请核对纸边。可以撤销。")
                }
            } catch{DispatchQueue.main.async{self.loading=nil;self.error(error.localizedDescription)}}
        }
    }
    func drop(_ list:[NSItemProvider])->Bool {
        guard canEdit,let first=list.first(where:{$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)}) else{return false}
        first.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil){data,_ in
            guard let d=data as? Data,let url=URL(dataRepresentation:d,relativeTo:nil) else{return}
            DispatchQueue.main.async {
                guard self.canEdit,self.panel==nil else{return}
                if url.pathExtension.lowercased()=="luobi"{self.openProject(url);return}
                if url.pathExtension.lowercased()=="luobipen"{self.importHandwriting(url);return}
                if url.pathExtension.lowercased()=="json"{self.importReport(from:url);return}
                if url.pathExtension.lowercased()=="pdf" {self.paperFrom(url);return}
                if UTType(filenameExtension:url.pathExtension).map({ $0.conforms(to:.image) }) == true {
                    let a=NSAlert();a.messageText="怎样使用「\(url.lastPathComponent)」？"
                    a.informativeText="底图只用于对照和落点。提取正文会把识别出的字转成单线笔画。"
                    a.addButton(withTitle:"用作底图");a.addButton(withTitle:"提取正文");a.addButton(withTitle:"取消")
                    let r=a.runModal()
                    if r == .alertFirstButtonReturn {self.paperFrom(url)}
                    if r == .alertSecondButtonReturn {self.textFrom(url)}
                } else {self.textFrom(url)}
            }
        }
        return true
    }
}

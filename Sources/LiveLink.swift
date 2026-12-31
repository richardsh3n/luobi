import Foundation
import AppKit
import CoreFoundation
import Darwin

/// An explicitly enabled, per-login local message port. There is no HTTP
/// listener, credential store, generic script executor, or motor RPC here.
/// The only two messages are snapshot and a schema-validated editor action.
enum LiveLink {
    typealias Object=[String:Any]
    private static var port:CFMessagePort?
    private static weak var owner:Studio?
    // A fresh address on each opt-in prevents CFMessagePort's remote
    // cache from reconnecting an old client to a different manuscript.
    // A per-user advisory lock permits only one shared window at a time.
    private static var lock:Int32 = -1
    private static var address:URL {Bridge.inbox.appendingPathComponent(".codex-live")}
    private static var portName:CFString? {
        let fd=Darwin.open(address.path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK)
        guard fd>=0 else{return nil}
        defer{Darwin.close(fd)}
        var t=stat()
        guard fstat(fd,&t)==0,(t.st_mode & S_IFMT)==S_IFREG,t.st_nlink==1,t.st_size==36,
              (t.st_mode & 0o077)==0,t.st_uid==geteuid() else{return nil}
        var bytes=[UInt8](repeating:0,count:36)
        guard Darwin.read(fd,&bytes,36)==36,let id=UUID(uuidString:String(decoding:bytes,as:UTF8.self)) else{return nil}
        return ("studio.luobi.live."+id.uuidString) as CFString
    }
    private static func reserve()throws->Int32 {
        try FileManager.default.createDirectory(at:Bridge.inbox,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let attrs=try FileManager.default.attributesOfItem(atPath:Bridge.inbox.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory else {throw LuobiError("无法访问本机工作区。")}
        let fd=Darwin.open(address.path,O_RDWR|O_CREAT|O_NONBLOCK|O_CLOEXEC|O_NOFOLLOW,0o600)
        var t=stat()
        guard fd>=0,fstat(fd,&t)==0,(t.st_mode & S_IFMT)==S_IFREG,t.st_uid==geteuid(),
              (t.st_mode & 0o077)==0,t.st_nlink==1,flock(fd,LOCK_EX|LOCK_NB)==0 else {
            if fd>=0 {Darwin.close(fd)}
            throw LuobiError("另一个窗口正在共享手稿，或本机连接目录不可用。")
        }
        return fd
    }
    private static var unavailable:String {
        "在落笔中打开手稿，点「对话」并开启「Codex 实时连接」。换稿或退出时会自动断开。"
    }
    static func enable(_ s:Studio)throws {
        if let port,CFMessagePortIsValid(port) {
            guard owner === s else {throw LuobiError("已有其他手稿连接了 Codex。")}
            return
        }
        let fd=try reserve()
        let id=UUID().uuidString,name=("studio.luobi.live."+id) as CFString
        guard let local=CFMessagePortCreateLocal(nil,name,receive,nil,nil),!CFMessagePortIsRemote(local) else {
            Darwin.close(fd);throw LuobiError("无法建立本机连接。")
        }
        CFMessagePortSetDispatchQueue(local,.main)
        let advertised=ftruncate(fd,0)==0 && id.withCString{Darwin.pwrite(fd,$0,36,0)==36}
        guard advertised else {
            CFMessagePortInvalidate(local);Darwin.close(fd)
            throw LuobiError("无法保存当前窗口连接。")
        }
        lock=fd;owner=s;port=local
    }
    static func disable(_ s:Studio) {
        guard owner === s else{return}
        if let p=port {CFMessagePortInvalidate(p)}
        if lock>=0 {_=ftruncate(lock,0);Darwin.close(lock);lock = -1}
        port=nil;owner=nil
    }
    private static let receive:CFMessagePortCallBack={ receiving,code,bytes,_ in
        autoreleasepool {
            var result:Object
            do {
                guard let bytes,CFDataGetLength(bytes)<=4096,let args=try JSONSerialization.jsonObject(with:bytes as Data) as? Object else {
                    throw LuobiError("连接请求格式不正确。")
                }
                guard Thread.isMainThread,let receiving,let port,CFEqual(receiving,port),let s=owner,s.liveEnabled else {throw LuobiError(unavailable)}
                switch code {
                case 1 where args.isEmpty:result=try s.liveSummary()
                case 2:result=try s.livePerform(Bridge.focusArguments(args))
                default:throw LuobiError("不支持的连接请求。")
                }
            } catch {result=["error":error.localizedDescription]}
            guard let data=try? JSONSerialization.data(withJSONObject:result) else{return nil}
            return Unmanaged.passRetained(data as CFData)
        }
    }
    private static func send(_ code:Int32,_ args:Object)throws->Object {
        guard let name=portName,let peer=CFMessagePortCreateRemote(nil,name) else {
            if code==1 {return ["connected":false,"hardware_control":false,"note":unavailable]}
            throw LuobiError(unavailable)
        }
        let bytes=try JSONSerialization.data(withJSONObject:args)
        guard bytes.count<=4096 else{throw LuobiError("对话命令过长。")}
        var data:Unmanaged<CFData>?
        let status=CFMessagePortSendRequest(peer,code,bytes as CFData,2,12,CFRunLoopMode.defaultMode.rawValue,&data)
        guard status==kCFMessagePortSuccess,let bytes=data?.takeRetainedValue() else {
            throw LuobiError("落笔未及时回应。请关闭弹窗后重新读取手稿，先确认上次操作是否生效。")
        }
        guard CFDataGetLength(bytes)<=256*1024,let result=try JSONSerialization.jsonObject(with:bytes as Data) as? Object else {
            throw LuobiError("无法读取应用回执。")
        }
        if let message=result["error"] as? String {throw LuobiError(message)}
        return result
    }
    static func current()throws->Object {try send(1,[:])}
    static func focus(_ args:Object)throws->Object {try send(2,args)}
}

extension Studio {
    func toggleChat(){
        if chatVisible && showInspector {chatVisible=false}
        else {showInspector=true;chatVisible=true}
    }
    func setLive(_ on:Bool) {
        if !on {
            LiveLink.disable(self)
            liveID=nil;liveEnabled=false;liveNote="仅本机编辑"
            return
        }
        guard canEdit,panel==nil,alertText.isEmpty else{toast("请先结束当前操作。");return}
        do {
            try LiveLink.enable(self)
            liveEnabled=true;liveNote="已连接当前手稿"
            showInspector=true;chatVisible=true
        } catch {liveEnabled=false;liveNote="未连接";toast(error.localizedDescription)}
    }
    func clearPaperOnly(){
        if !showInk {showInk=true}
    }
    // This is an editor-state summary, never a serialized document or a
    // device identifier. Contents may be requested via the normal draft tools.
    fileprivate func liveSummary()throws->[String:Any] {
        guard liveEnabled else{throw LuobiError("未连接。")}
        let available=canEdit && panel==nil && alertText.isEmpty && NSApp.modalWindow==nil
        if !available {
            return ["connected":true,"editable":false,"hardware_control":false,"note":"落笔正在进行其他操作，暂时不能改稿。"]
        }
        if liveID==nil {
            var b=book;b.preferred=current
            liveID=try Bridge.saveSessionDraft(b)
        }
        guard let id=liveID else{throw LuobiError("请重试。")}
        let f=doc.style
        var summary:[String:Any]=[
            "connected":true,"editable":true,"draft_id":id,"name":book.name,"page":current+1,"pages":book.pages.count,
            "sheet":sub+1,"page_title":doc.title,"sample":book.sample,"dirty":dirty,
            "rendering":computing || checkingPrint,"playing":progress.playing,"zoom":zoom,
            "view":showInk ? (showBackdrop ? "compare":"ink"):"original",
            "history":["undo":!history.isEmpty,"redo":!redoList.isEmpty],
            "hardware_control":false,"output_layer":"ink_only","backdrop_is_guide":true,"actions":Bridge.focusActions,
            "page_format":["face":(f.face ?? .kai).rawValue,"style":(f.script == .formal ? "formal":f.script == .flowing ? "flowing":"natural"),
                           "pen_rhythm":f.penRhythm==true,"use_personal":f.usePersonal != false,
                           "use_traits":f.useTraits != false,"nib":f.nib,"size":f.size,"gap":f.gap,"pitch":f.pitch,
                           "variation":f.variation],
            "note":"改稿请从 draft_id 生成一个副本，预检后用 apply 应用。每次编辑后重新读取当前编号。"
        ]
        if let zone {summary["selected_field"]=["name":zone.name,"id":zone.id.uuidString]}
        let ref=doc.defaultRef
        summary["reference_mm"]=["name":ref.name,"a":[ref.a.x,ref.a.y],"b":[ref.b.x,ref.b.y]] as [String:Any]
        summary["start_markers"]=markingStart && showBackdrop && showInk && progress.fraction>=1
        if !computing && !checkingPrint {
            if let p=page.strokes.first?.first,blocked==nil {
                summary["first_ink_mm"]=["paper":[p.x,p.y],"from_a":[p.x-ref.a.x,p.y-ref.a.y],"field":firstInkField] as [String:Any]
            }
            let missing=String(result.missingList.prefix(40))
            summary["page_status"]=["characters":page.count,"strokes":page.strokes.count,"missing":missing,
                                    "valid":blocked==nil && overlaps.isEmpty,"warnings":Array(page.warnings.prefix(6)),
                                    "printed_overlaps":overlaps.count,"sheets":result.pages.count]
            if let blocked {summary["issue"]=blocked}
            let fields=doc.zones.filter{$0.enabled && $0.kind == .text && !$0.text.isEmpty}.prefix(80)
            summary["text_zones"]=fields.map{z -> [String:Any] in
                ["id":z.id.uuidString,"name":z.name,"size":z.size ?? f.size,
                 "drawn_size":page.fitSizes[z.id] ?? z.size ?? f.size,"pitch":z.pitch ?? f.pitch]
            }
        }
        return summary
    }
    fileprivate func livePerform(_ args:[String:Any])throws->[String:Any] {
        guard liveEnabled,canEdit,panel==nil,alertText.isEmpty,NSApp.modalWindow==nil else{
            throw LuobiError("当前有弹窗、对纸或书写任务，请完成后重试。")
        }
        guard let id=args["draft_id"] as? String,liveID==id,let action=args["action"] as? String else{
            throw LuobiError("手稿有新改动。请重新读取当前版本，再继续操作。")
        }
        let requested=(args["page"] as? Int).map{$0-1}
        let index=requested ?? current
        guard book.pages.indices.contains(index) else{throw LuobiError("页码超出手稿范围。")}
        if ["undo","redo"].contains(action),let requested,requested != current {
            throw LuobiError("撤销与重做作用于整本手稿的最近编辑，不能指定其他页。")
        }
        if action=="first_ink" {
            guard ready,index==current else{throw LuobiError("先切到目标页，等排版完成再查看第一笔。")}
        }
        if action=="replay" {
            guard ready,index==current else{throw LuobiError("先切到目标页，等当前页排版完成再预演。")}
            guard !page.strokes.isEmpty,blocked==nil else{throw LuobiError(blocked ?? "本页没有可预演的笔迹。")}
        }
        if action=="apply" {
            guard let target=args["target_id"] as? String else{throw LuobiError("未提供修改稿。")}
            let candidate=try Bridge.readRevision(target,of:id)
            var original=try Bridge.readDraft(id)
            original.preferred=book.preferred
            guard original==book else{liveID=nil;throw LuobiError("当前手稿与草稿不一致，请重新读取。")}
            guard candidate.pages.count==book.pages.count,
                  candidate.pages.indices.contains(index),candidate.custom==book.custom else{
                throw LuobiError("请采用当前手稿的直接修改稿。")
            }
            let preflight=try Bridge.checkDraft(candidate)
            guard preflight["layout_ok"] as? Bool == true else {throw LuobiError("修改稿存在排版问题，请预检并修正后再应用。")}
            guard candidate != book else {throw LuobiError("修改稿没有变化。")}
            var changed=[String]()
            for (a,b) in zip(book.pages,candidate.pages) {
                if a.text != b.text {changed.append(b.title)}
                for (z,t) in zip(a.zones,b.zones) where z.text != t.text {changed.append(t.name)}
                if a.style != b.style || zip(a.zones,b.zones).contains(where:{$0.0.size != $0.1.size || $0.0.pitch != $0.1.pitch}) {changed.append(b.title+"的排版")}
            }
            mutate(refreshNow:true){$0=candidate}
            liveID=target
            if index != current {selectPage(index)}
            showInk=true;displayZones=false;showTravel=false
            let names=changed.isEmpty ? "手稿":changed.prefix(4).joined(separator:"、")
            chat.receipt("已更新"+names+"。可撤销，原文件未覆盖。")
            toast("Codex 已更新手稿 · 可撤销")
        } else if action=="undo" || action=="redo" {
            guard action=="undo" ? !history.isEmpty:!redoList.isEmpty else{throw LuobiError("没有可\(action=="undo" ? "撤销":"重做")的修改。")}
            if action=="undo" {undo()} else {redo()}
            showInk=true
            chat.receipt(action=="undo" ? "已撤销上次编辑。":"已重做上次编辑。")
        } else {
            if index != current {selectPage(index)}
            switch action {
            case "page":showInk=true
            case "fit":zoom=1
            case "zoom":guard let factor=args["zoom"] as? Double,(0.5...4).contains(factor) else{throw LuobiError("缩放范围为 0.5 至 4 倍。")};zoom=factor
            case "first_ink":try showFirstInk()
            case "replay":markingStart=false;showInk=true;progress.reset();progress.toggle(timeline.total)
            case "compare","ink","original":
                showInk=action != "original";showBackdrop=action != "ink"
                displayZones=false;showTravel=false;selectZone(nil);progress.reset()
            case "inspect":
                markingStart=false;showInspector=true;chatVisible=false;tab=0;showInk=true;showBackdrop=true
            default:throw LuobiError("未知编辑操作。")
            }
        }
        var summary=try liveSummary()
        summary["action"]=action
        return summary
    }
}

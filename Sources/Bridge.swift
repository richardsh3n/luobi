// 落笔 / Local, offline document bridge. This file never imports a serial
// library or exposes a motion tool. A draft is a document, not a command.
import AppKit
import Foundation
import Darwin
import CryptoKit

enum Bridge {
    typealias Object = [String: Any]
    // The executable injects a live link at launch. Library-only builds and
    // tests do not instantiate Studio, NSApplication or a device controller.
    private static var liveCurrent:(() throws -> Object)?
    private static var liveFocus:((Object) throws -> Object)?
    static func registerLive(current:@escaping () throws -> Object,focus:@escaping (Object) throws -> Object) {
        liveCurrent=current
        liveFocus=focus
    }
    static let focusActions=["page","replay","undo","redo","fit","zoom","ink","original","compare","first_ink","inspect","apply"]
    struct Reply {
        var body: Object
        var png: Data?
        init(_ body: Object, _ png: Data? = nil) { self.body = body; self.png = png }
    }
    static var inbox: URL {
        #if BRIDGE_TEST
        if let target = ProcessInfo.processInfo.environment["LUOBI_TEST_INBOX"] {
            return URL(fileURLWithPath:target, isDirectory:true)
        }
        #endif
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Luobi/Inbox", isDirectory:true)
    }
    static let templates = ["engine","engine_demo","lab","lab_demo","plain","custom","calibration"]
    private static let maxBytes = 4 * 1024 * 1024
    private static let supported = ["2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
    static func runIfRequested(_ args:[String]) -> Bool {
        guard let flag = args.dropFirst().first else { return false }
        switch flag {
        case "--mcp":
            while let line = readLine() {
                if line.isEmpty {continue}
                autoreleasepool { if let reply=rpc(line) {write(reply)} }
            }
            return true
        case "--cli":
            do {
                guard args.count==3 else { throw LuobiError("用法 --cli current|focus|templates|compose|preflight|preview|export|open，参数是标准输入中的 JSON 对象。") }
                let command = args[2].hasPrefix("luobi_") ? args[2] : "luobi_"+args[2]
                var body=Data()
                if isatty(STDIN_FILENO)==0 {
                    while let part=try FileHandle.standardInput.read(upToCount:65536), !part.isEmpty {
                        body.append(part)
                        if body.count>maxBytes {throw LuobiError("请求过大，请拆成多个草稿。")}
                    }
                }
                let input = body.isEmpty ? Object() : try object(body)
                var r=try perform(command,input)
                if let image=r.png {r.body["path"]=try persist(image,ext:"png").path}
                write(r.body)
            } catch {
                write(["error":error.localizedDescription]);exit(1)
            }
            return true
        default:return false
        }
    }
    private static func object(_ bytes:Data)throws->Object {
        guard bytes.count<=maxBytes, let value=try JSONSerialization.jsonObject(with:bytes) as? Object else {
            throw LuobiError("请求应为单个 JSON 对象，最长 4 MB。")
        }
        return value
    }
    private static func json(_ data:Object)throws->Data {
        try JSONSerialization.data(withJSONObject:data,options:[.sortedKeys,.withoutEscapingSlashes])
    }
    private static func write(_ body:Object) {
        var data=(try? json(body)) ?? Data(#"{"error":"输出序列化失败"}"#.utf8)
        data.append(10);FileHandle.standardOutput.write(data)
    }
    static func rpc(_ raw:String)->Object? {
        var id:Any=NSNull()
        func err(_ code:Int,_ message:String)->Object {
            ["jsonrpc":"2.0","id":id,"error":["code":code,"message":message] as Object]
        }
        func result(_ value:Object)->Object {["jsonrpc":"2.0","id":id,"result":value]}
        let message:Object
        do {message=try object(Data(raw.utf8))}
        catch {return err(-32700,"JSON 无效或请求过大")}
        guard message["jsonrpc"] as? String=="2.0",let method=message["method"] as? String else{return err(-32600,"无效的 JSON-RPC 请求")}
        guard let rawID=message["id"] else{return nil} // Notifications are side-effect free.
        guard rawID is String || number(rawID) != nil else{return err(-32600,"无效的请求编号")}
        id=rawID
        let params=message["params"] as? Object ?? [:]
        switch method {
        case "initialize":
            let requested=params["protocolVersion"] as? String ?? ""
            let v=supported.contains(requested) ? requested:supported[0]
            return result(["protocolVersion":v,"capabilities":["tools":["listChanged":false]],
                          "serverInfo":["name":"luobi","version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.2.2"],
                          "instructions":"操作已打开的手稿时先用 luobi_current 取最新 draft_id。用 luobi_focus 切页、预演或调整视图。用 luobi_templates 查看当前草稿内容和字段签名，luobi_compose 从该编号改出副本，luobi_preflight 和 luobi_preview 检查，再以原编号为 draft_id 和副本编号为 target_id 调用 luobi_focus apply。若原稿已改，重新读取，避免覆盖。页码、行号、列号从 1 开始，单位毫米，页面左上角为原点。示例数据标记 example。无实测值时保留空白。仅输出新增笔迹，印刷底图只在明确要求的 PNG 对照图里显示。绝不控制串口或自动开始书写。"])
        case "ping":return result([:])
        case "tools/list":return result(["tools":schemas])
        case "tools/call":
            guard let name=params["name"] as? String, schemas.contains(where:{$0["name"] as? String==name}),
                  params["arguments"]==nil || params["arguments"] is Object else{return err(-32602,"未知工具或无效参数")}
            do {
                let output=try perform(name,params["arguments"] as? Object ?? [:])
                var content=[Object]()
                content.append(["type":"text","text":String(decoding:try json(output.body),as:UTF8.self)])
                if let b=output.png {content.append(["type":"image","mimeType":"image/png","data":b.base64EncodedString()])}
                return result(["content":content,"isError":false])
            } catch {
                return result(["content":[["type":"text","text":error.localizedDescription]],"isError":true])
            }
        default:return err(-32601,"方法不存在")
        }
    }
    // Names are generated internally. Never use a title, path or text from a
    // document as a file name, URL, shell statement, or executable argument.
    private static func ensureInbox()throws {
        let fm=FileManager.default
        try fm.createDirectory(at:inbox,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        for dir in [inbox,inbox.deletingLastPathComponent()] {
            let attrs=try fm.attributesOfItem(atPath:dir.path)
            guard attrs[.type] as? FileAttributeType == .typeDirectory else {throw LuobiError("收件箱目录异常，拒绝访问。")}
        }
    }
    private static let maxFile=125*1024*1024
    // The caller supplies a file name built only from a validated UUID or
    // an internal constant. Publish in one exclusive rename so concurrent
    // sessions and the inbox never observe a half-written book or local key.
    private static func create(_ data:Data,at url:URL)throws {
        guard !data.isEmpty,data.count<=maxFile else {throw LuobiError("无法保存空文件或超过 125 MB 的文件。")}
        let staged=inbox.appendingPathComponent(".\(UUID().uuidString).pending")
        let fd=Darwin.open(staged.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else{throw LuobiError("无法在落笔收件箱中新建文件。")}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        do {
            try handle.write(contentsOf:data);try handle.close()
            guard Darwin.renamex_np(staged.path,url.path,UInt32(RENAME_EXCL))==0 else{
                throw LuobiError("无法发布新文件，现有文件均已保留。")
            }
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at:staged)
            throw error
        }
    }
    private static func persist(_ data:Data,ext:String)throws->URL {
        try ensureInbox()
        let url=inbox.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try create(data,at:url)
        return url
    }
    private static func readRegular(_ url:URL,limit:Int,privateOnly:Bool=false)throws->Data {
        let fd=Darwin.open(url.path,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else {throw LuobiError("未找到该草稿，或已失去访问权限。请重新获取草稿编号。")}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer {try? handle.close()}
        var st=stat()
        guard fstat(fd,&st)==0,(st.st_mode & S_IFMT)==S_IFREG,st.st_nlink==1,
              st.st_uid==geteuid(),!privateOnly || (st.st_mode & 0o077)==0,
              st.st_size>0,st.st_size<=limit else{throw LuobiError("拒绝读取非常规、过大或权限异常的文件。")}
        // Do not use readToEnd on a file whose size might change during import.
        var bytes=Data()
        let size=Int(st.st_size)
        while bytes.count<size,let chunk=try handle.read(upToCount:min(256*1024,size-bytes.count)),!chunk.isEmpty {
            bytes.append(chunk)
        }
        guard bytes.count==size,(try handle.read(upToCount:1))?.isEmpty != false else{throw LuobiError("文件在读取时发生更改，请重试。")}
        return bytes
    }
    private static func canonicalID(_ id:String)throws->String {
        guard id.utf8.count==36,let uuid=UUID(uuidString:id),uuid.uuidString==id.uppercased() else {
            throw LuobiError("编号必须是落笔返回的 UUID，不能是路径。")
        }
        return uuid.uuidString
    }
    static func draftData(_ id:String)throws->(URL,Data) {
        let key=try canonicalID(id)
        try ensureInbox()
        let url=inbox.appendingPathComponent(key).appendingPathExtension("luobi")
        return (url,try readRegular(url,limit:maxFile))
    }
    private static func validated(_ book:Notebook)throws->Notebook {
        let doc=try book.checked()
        // Validate the merged graph, including edits to an existing draft.
        // An empty source table must not defer guessing a preprinted scale.
        for page in doc.pages {
            for z in page.zones where z.kind == .plot {
                guard let g=z.graph,g.printedAxes==true else{continue}
                guard g.hasFixedRanges else {
                    throw LuobiError("「\(z.name)」套用预印坐标轴时须明确给出 x_range 和 y_range 的上下限，每个跨度需大于 1e-10。")
                }
            }
        }
        for (i,p) in doc.pages.enumerated() where p.background != nil {
            guard autoreleasepool(invoking:{PlotDrawing.background(p) != nil}) else {
                throw LuobiError("第 \(i+1) 页底图无法读取，请重新导入。")
            }
        }
        return doc
    }
    private static func decodeDraft(_ data:Data)throws->Notebook {
        try validated(JSONDecoder().decode(Notebook.self,from:data))
    }
    private static func load(_ id:String)throws->(URL,Notebook) {
        let (url,data)=try draftData(id)
        return (url,try decodeDraft(data))
    }
    static func readDraft(_ id:String)throws->Notebook {try load(id).1}
    static func saveSessionDraft(_ book:Notebook)throws->String {
        let data=try JSONEncoder().encode(validated(book))
        return try persist(data,ext:"luobi").deletingPathExtension().lastPathComponent
    }
    static func checkDraft(_ book:Notebook,page:Int?=nil)throws->Object {
        let doc=try validated(book)
        if let page,!(1...doc.pages.count).contains(page){throw LuobiError("报告页码超出范围。")}
        return try preflight(doc,selected:page)
    }
    private static func isPrivate(_ book:Notebook)->Bool {
        !book.custom.isEmpty || book.pages.contains{!$0.personal.isEmpty || $0.style.hand != nil || $0.background != nil}
    }

    // A revision is authorized only for its direct source. The detached tag
    // binds the two UUIDs and the exact bytes read/written, even across
    // separate CLI and GUI processes. Deleting a tag simply prevents apply.
    private static func revisionKey(createIfMissing:Bool)throws->SymmetricKey {
        let url=inbox.appendingPathComponent(".revision-key")
        if createIfMissing,!FileManager.default.fileExists(atPath:url.path) {
            let key=SymmetricKey(size:.bits256)
            do {try create(key.withUnsafeBytes{Data($0)},at:url)}
            catch {if !FileManager.default.fileExists(atPath:url.path){throw error}}
        }
        let bytes=try readRegular(url,limit:32,privateOnly:true)
        guard bytes.count==32 else{throw LuobiError("本机版本校验资料不可用。")}
        return SymmetricKey(data:bytes)
    }
    private static func revisionMessage(_ source:String,_ sourceHash:Data,_ target:String,_ payload:Data)->Data {
        Data("Luobi/1/\(source)/\(target)/".utf8)+sourceHash+Data(SHA256.hash(data:payload))
    }
    private static func receipt(_ target:String)->URL {inbox.appendingPathComponent(".\(target).revision")}
    private static func saveRevision(_ bytes:Data,source:String,hash:Data)throws->URL {
        let key=try revisionKey(createIfMissing:true)
        let url=try persist(bytes,ext:"luobi")
        let target=url.deletingPathExtension().lastPathComponent
        let sign=HMAC<SHA256>.authenticationCode(for:revisionMessage(source,hash,target,bytes),using:key)
        do {try create(Data(sign),at:receipt(target))}
        catch {try? FileManager.default.removeItem(at:url);throw error}
        return url
    }
    static func readRevision(_ targetID:String,of sourceID:String)throws->Notebook {
        let target=try canonicalID(targetID),source=try canonicalID(sourceID)
        let invalid=LuobiError("修改稿与当前手稿不匹配，或内容已变更。请重新读取当前稿，用该编号直接生成修改稿。")
        guard target != source else {throw invalid}
        let original=try draftData(source).1
        let payload=try draftData(target).1
        let message=revisionMessage(source,Data(SHA256.hash(data:original)),target,payload)
        guard let stamp=try? readRegular(receipt(target),limit:32,privateOnly:true),
              let key=try? revisionKey(createIfMissing:false),
              HMAC<SHA256>.isValidAuthenticationCode(stamp,authenticating:message,using:key) else{throw invalid}
        return try decodeDraft(payload)
    }
    // The GUI accepts report content only. Tool names, RPC envelopes and
    // device instructions are never interpreted here.
    static func importReport(_ data:Data)throws->URL {
        let a=try object(data)
        guard !a.isEmpty, a["text"] != nil || a["template"] != nil || a["pages"] != nil || a["draft_id"] != nil else {
            throw LuobiError("请只粘贴一份落笔报告，必须包含正文、模板或页面。")
        }
        let v=try perform("luobi_compose",a)
        guard let id=v.body["draft_id"] as? String else {throw LuobiError("生成手稿失败。")}
        return try draftData(id).0
    }
    static func makeSnapshot(_ book:Notebook)throws->String {
        try saveSessionDraft(book)
    }
    // Validate the command before reaching the live IPC handler. In
    // particular, a field from another action cannot be silently ignored.
    static func focusArguments(_ args:Object)throws->Object {
        guard let schema=schemas.first(where:{$0["name"] as? String=="luobi_focus"})?["inputSchema"] as? Object else {
            throw LuobiError("未找到视图命令。")
        }
        try validate(args,schema,path:"参数")
        guard let id=args["draft_id"] as? String,let action=args["action"] as? String else{throw LuobiError("缺少操作或手稿编号。")}
        guard (action=="zoom") == (args["zoom"] != nil) else {throw LuobiError("只有 zoom 操作需要并接受 zoom 倍率。")}
        guard (action=="apply") == (args["target_id"] != nil) else {throw LuobiError("只有 apply 操作需要并接受 target_id。")}
        let source=try canonicalID(id)
        var result=args;result["draft_id"]=source
        if let target=args["target_id"] as? String {
            let key=try canonicalID(target)
            guard key != source else {throw LuobiError("修改稿编号与原稿相同。")}
            result["target_id"]=key
        }
        return result
    }
    private static func perform(_ call:String,_ args:Object)throws->Reply {
        guard let tool=schemas.first(where:{$0["name"] as? String==call}),
              let schema=tool["inputSchema"] as? Object else{throw LuobiError("未知工具。可用 current、focus、templates、compose、preflight、preview、export、open。")}
        try validate(args,schema,path:"参数")
        switch call {
        case "luobi_current":
            guard let liveCurrent else{throw LuobiError("请先在落笔应用中打开对话控制。")}
            return Reply(try liveCurrent())
        case "luobi_focus":
            let command=try focusArguments(args)
            guard let liveFocus else{throw LuobiError("请先在落笔应用中打开对话控制。")}
            return Reply(try liveFocus(command))
        case "luobi_templates":
            if let draft=args["draft_id"] as? String {
                guard args["template"]==nil else {throw LuobiError("draft_id 与 template 请二选一。")}
                return Reply(describe(try load(draft).1,includeContent:true))
            }
            if let name=args["template"] as? String{return Reply(describe(try template(name),includeContent:false))}
            return Reply(["templates":[
                ["key":"engine","name":"发动机原理 · 七页空白报告"],
                ["key":"engine_demo","name":"发动机原理 · 七页示例，非实测"],
                ["key":"lab","name":"通用实验报告 · 待填"],
                ["key":"lab_demo","name":"通用实验报告 · 示例，非实测"],
                ["key":"plain","name":"自由正文 · 自动分页"],
                ["key":"custom","name":"自定义页面与填写区"],
                ["key":"calibration","name":"对纸与比例校准卡"]
            ],"units":"mm","origin":"top-left","numbering":"one-based","hardware_control":false])
        case "luobi_compose":
            let source=try (args["draft_id"] as? String).map{try canonicalID($0)}
            let raw=try source.map{try draftData($0).1}
            let doc=try validated(compose(args,original:try raw.map(decodeDraft)))
            var status=try preflight(doc,selected:nil)
            let bytes=try JSONEncoder().encode(doc)
            let url:URL
            if let raw,let source {
                url=try saveRevision(bytes,source:source,hash:Data(SHA256.hash(data:raw)))
                status["source_id"]=source
            } else {
                url=try persist(bytes,ext:"luobi")
            }
            status["draft_id"]=url.deletingPathExtension().lastPathComponent
            if !isPrivate(doc){status["path"]=url.path}
            return Reply(status)
        default:break
        }
        guard let id=args["draft_id"] as? String else {throw LuobiError("缺少 draft_id。")}
        let (url,doc)=try load(id)
        let p=args["page"] as? Int
        if let p, !doc.pages.indices.contains(p-1) {throw LuobiError("报告页码超出范围。")}
        if call=="luobi_open" {return try openDraft(url,privateDraft:isPrivate(doc))}
        if call=="luobi_preflight" {return Reply(try preflight(doc,selected:p))}
        // Machine and printable exports are always ink-only. Underlays
        // require an explicit request for a PNG proof.
        let backdrop=call=="luobi_preview" && (args["backdrop"] as? Bool == true)
        let format=args["format"] as? String ?? ""
        if call=="luobi_export" && format=="pdf" {
            guard p==nil && args["sheet"]==nil else{throw LuobiError("PDF 导出整册，页码只适用于 SVG。")}
            try demandClean(doc)
            let pdf=try PlotDrawing.pdf(doc,backdrop:backdrop)
            return Reply(["draft_id":id,"path":try persist(pdf,ext:"pdf").path,"sample":doc.sample,"backdrop":false,"output_layer":"ink_only"])
        }
        let index=(p ?? (doc.preferred+1))-1,page=doc.resolved(index)
        let layout=Typesetter.make(page), sheet=(args["sheet"] as? Int ?? 1)-1
        if let issue=layout.issue {throw LuobiError(issue)}
        guard layout.pages.indices.contains(sheet) else{throw LuobiError("分页编号超出范围。本页包含 \(layout.pages.count) 张纸。")}
        let plan=layout.pages[sheet]
        var summary=details(plan)
        summary["page"]=index+1;summary["sheet"]=sheet+1;summary["sheets"]=layout.pages.count
        summary["draft_id"]=id;summary["sample"]=doc.sample
        if call=="luobi_preview" {
            if backdrop && (page.template != .none || page.background != nil) && PlotDrawing.background(page)==nil {throw LuobiError("模板底图未载入。")}
            let image=try PlotDrawing.preview(plan,page:page,maxEdge:args["max_edge"] as? Int ?? 1350,backdrop:backdrop)
            summary["backdrop"]=backdrop;summary["output_layer"]=backdrop ? "proof_only":"ink_only"
            return Reply(summary,image)
        }
        guard call=="luobi_export" && format=="svg" else{throw LuobiError("未知导出格式。")}
        let svg=try ManuscriptFiles.svg(plan,format:page.style)
        summary["path"]=try persist(Data(svg.utf8),ext:"svg").path;summary["backdrop"]=false;summary["output_layer"]="ink_only"
        return Reply(summary)
    }
    private static func openDraft(_ url:URL,privateDraft:Bool)throws->Reply {
        let app=Bundle.main.bundleURL
        guard app.pathExtension=="app" else{throw LuobiError("从已构建的落笔 App 启动此工具即可在 GUI 打开草稿。")}
        let config=NSWorkspace.OpenConfiguration()
        config.activates=true
        let result=LaunchResult()
        NSWorkspace.shared.open([url],withApplicationAt:app,configuration:config){ value,error in
            result.finish(value != nil,error)
        }
        let end=Date().addingTimeInterval(6)
        while !result.finished && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.03))}
        guard result.success else {throw LuobiError(result.message ?? "启动请求尚未确认，请在落笔中查看收件箱。")}
        var launch:Object=["draft_id":url.deletingPathExtension().lastPathComponent,"launched":true,"message":"已交给 macOS 打开草稿。本次请求未向设备发送指令。"]
        if !privateDraft {launch["path"]=url.path}
        return Reply(launch)
    }
    private final class LaunchResult:@unchecked Sendable {
        private let lock=NSLock()
        private var done=false,ok=false
        private var error:String?
        func finish(_ success:Bool,_ issue:Error?) {
            lock.lock();defer{lock.unlock()}
            done=true;ok=success;error=issue?.localizedDescription
        }
        var finished:Bool {lock.lock();defer{lock.unlock()};return done}
        var success:Bool {lock.lock();defer{lock.unlock()};return ok}
        var message:String? {lock.lock();defer{lock.unlock()};return error}
    }
}

// A single JSON schema describes and validates both the stdio and CLI inputs.
// In particular, nested unknown fields (URLs, raw programs, file names) fail.
private extension Bridge {
    static func number(_ value:Any)->Double? {
        guard let n=value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else{return nil}
        return n.doubleValue
    }
    static func validate(_ value:Any,_ schema:Object,path:String)throws {
        func fail(_ detail:String)throws->Never {throw LuobiError("\(path) \(detail)")}
        if let variants=schema["anyOf"] as? [Object] {
            for v in variants {if (try? validate(value,v,path:path)) != nil {return}}
            try fail("需为字符串或数值。")
        }
        switch schema["type"] as? String {
        case "boolean":
            guard let n=value as? NSNumber, CFGetTypeID(n)==CFBooleanGetTypeID() else{try fail("需为 true 或 false。")}
        case "integer","number":
            guard let d=number(value),d >= (schema["minimum"] as? Double ?? -1e12),d <= (schema["maximum"] as? Double ?? 1e12) else{try fail("数值超出范围。")}
            if schema["type"] as? String=="integer" && (d.rounded() != d || value as? Int == nil) {try fail("需为整数。")}
        case "string":
            guard let text=value as? String, text.count<=(schema["maxLength"] as? Int ?? 50000), !text.contains("\u{0}") else{try fail("需为有效字符串，且不超过允许长度。")}
            if schema["format"] as? String=="uuid" {_ = try canonicalID(text)}
            if let list=schema["enum"] as? [String],!list.contains(text){try fail("只能选择 "+list.joined(separator:" / "))}
        case "object":
            guard let obj=value as? Object,let props=schema["properties"] as? Object else{try fail("应为 JSON 对象。")}
            for key in schema["required"] as? [String] ?? [] where obj[key]==nil {try fail("缺少 \(key)。")}
            for (key,v) in obj {
                guard let rule=props[key] as? Object else{try fail("无效字段 \(key)。")}
                try validate(v,rule,path:path+"."+key)
            }
        case "array":
            guard let list=value as? [Any],let sub=schema["items"] as? Object,
                  list.count>=(schema["minItems"] as? Int ?? 0),list.count<=(schema["maxItems"] as? Int ?? 1000) else{try fail("数组长度不符。")}
            for (i,v) in list.enumerated() {try validate(v,sub,path:"\(path)[\(i+1)]")}
        default:try fail("无效参数类型。")
        }
    }
    static let schemas:[Object] = {
        func obj(_ props:Object,_ req:[String]=[])->Object {
            ["type":"object","properties":props,"required":req,"additionalProperties":false]
        }
        func str(_ note:String,_ n:Int=50000)->Object { ["type":"string","description":note,"maxLength":n] }
        func choice(_ values:[String],_ note:String)->Object {["type":"string","enum":values,"description":note]}
        func num(_ a:Double,_ b:Double,_ note:String="",int:Bool=false)->Object {
            ["type":int ? "integer":"number","minimum":a,"maximum":b,"description":note]
        }
        func array(_ rule:Object,_ a:Int,_ b:Int,_ note:String="")->Object {
            ["type":"array","items":rule,"minItems":a,"maxItems":b,"description":note]
        }
        func tool(_ name:String,_ description:String,_ input:Object,readOnly:Bool=true)->Object {
            ["name":"luobi_"+name,"description":description,"inputSchema":input,
             "annotations":["readOnlyHint":readOnly,"destructiveHint":false,"idempotentHint":readOnly,"openWorldHint":false]]
        }
        var id=str("落笔收件箱中的草稿 UUID，不接受路径。",36)
        id["format"]="uuid"
        let template=choice(templates,"先用 luobi_templates 查询实际字段和列顺序。_demo 是非实测示例。")
        let page=num(1,100,"逻辑页码，从 1 起。",int:true)
        let sheet=num(1,500,"逻辑页内的实际分页，从 1 起。",int:true)
        let bool:Object=["type":"boolean"]
        let point=array(num(0,1),2,2)
        let pair=array(num(0,600),2,2)
        let rawCell:Object=["anyOf":[str("保留小数位请传字符串。",256),num(-1e11,1e11)]]
        let rows=array(array(rawCell,1,40),0,500,"行列矩阵。请用空字符串表示空格，不要隐去中间的空列。已印表格不传表头。")
        let graph=obj([
            "source":str("关联表格的唯一名称、p3.1 等编号或 UUID。可跨页。",200),
            "x_column":num(1,40,"从 1 起",int:true),"y_column":num(1,40,"从 1 起",int:true),
            "caption":str("标题",100),"x_label":str("横轴标注",100),"y_label":str("纵轴标注",100),
            "x_range":array(num(-1e11,1e11),2,2,"横轴 [下限,上限]。使用预印坐标轴时须明确指定，可沿用原图已有范围。"),
            "y_range":array(num(-1e11,1e11),2,2,"纵轴 [下限,上限]。使用预印坐标轴时须明确指定，可沿用原图已有范围。"),
            "style":choice(["smooth","line","scatter"],"保形曲线、折线、散点"),
            "points":bool,"axes":["type":"boolean","description":"普通图是否画轴。仅关闭此项仍有内边距。"],
            "printed_axes":["type":"boolean","description":"原纸已有轴时设为 true。rect_mm 就是实际绘图区，无内边距，省略轴、刻度、标题和标签。必须有明确的 x_range 和 y_range，不推算印刷量程。"],
            "x_ticks":num(2,12,int:true),"y_ticks":num(2,12,int:true)
        ])
        let tab=obj(["rows":num(0,100,"0 为自动",int:true),"columns":num(0,40,"0 为自动",int:true),
                     "widths":array(num(0.01,999),1,40,"各列相对宽度"),"labels":array(str("列标题",60),1,40),
                     "rules":bool,"headings":bool])
        let pick=obj(["char":str("本稿已收录候选写法的一个汉字。",1),
                      "choice":choice(["clear","joined","reset"],"清晰、连写或恢复原先拟合。本人原字始终优先。")],["char","choice"])
        let fmt=obj(["face":choice(["kai","line","pen","cursive"],"落笔楷体、龙藏手写、清松行楷或志莽行书。"),"style":choice(["formal","natural","flowing"],"工整、自然、流畅"),"variation":num(0,1),
                     "use_personal":bool,"use_traits":bool,"pen_rhythm":bool,
                     "ai_picks":array(pick,1,512,"选择预存写法。先查 luobi_templates 的 draft_id，按页选择 ai_available 列出的字。不能上传字库。"),
                     "size":num(2.5,22),"pitch":num(2.5,40),"gap":num(0,8),"nib":num(0.15,1.5),
                     "indent":num(0,4,int:true),"margins":array(num(0,590),4,4,"上、右、下、左，毫米。")])
        let pageEdit=obj(["page":page,"format":fmt,"text":str("仅用于没有填写区的整页正文。")],["page"])
        var props:Object=[
            "text":str("正文、Unicode 公式或单个 LaTeX 分式。表格、独立曲线也可传 TSV/CSV/Markdown。"),
            "rows":rows,"size":num(2.5,22),"pitch":num(2.5,40),"fit":bool,"center":bool,
            "graph":graph,"table":tab,
            "paths":array(array(point,2,4000),1,1000,"单线线稿，每笔由 0 至 1 的相对 [x,y] 点组成。")
        ]
        props["field"]=str("稳定编号 p3.1、字段名或 UUID。名称重复时传 page。",200)
        props["page"]=page
        var fillProps=props
        fillProps["signature"]=str("建议原样传回 luobi_templates 的字段签名，拒绝修改已改变或错位的区域。",64)
        let fill=obj(fillProps,["field"])
        props.removeValue(forKey:"field");props.removeValue(forKey:"page")
        props["name"]=str("本区域唯一名称。",120)
        props["type"]=choice(["text","formula","table","plot","drawing"],"填写区类型")
        props["rect_mm"]=array(num(0,600),4,4,"纸张左上角起 [x,y,宽,高]，单位毫米。")
        let element=obj(props,["name","type","rect_mm"])
        let customPage=obj([
            "title":str("页面名",120),"paper":choice(["A4","A5","B5","card"],"默认 A4"),
            "size_mm":array(num(40,600),2,2,"[宽,高] 毫米，与 paper 二选一。"),
            "reference_mm":array(pair,2,2,"纸上已有标记的左右端点，例如页眉线。"),
            "format":fmt,"text":str("整页自动分页正文，与 elements 二选一。"),
            "elements":array(element,1,100)
        ])
        return [
            tool("current","获取落笔实时状态、当前草稿编号、页码与可用操作。无参数，不返回字库或文件路径。",obj([:])),
            tool("focus","按 luobi_current 返回的最新编号操作原生画面。replay 仅屏幕预演，zoom 需倍率，apply 需由该编号直接 compose 的 target_id。仅编辑视图和文稿，不控制机器。",
                 obj(["draft_id":id,"page":page,"action":choice(focusActions,"page 切页，replay 屏幕预演，undo 撤销，redo 重做，fit 适配，zoom 缩放，ink 笔迹，original 原纸，compare 对照，first_ink 在纸面标出对纸点与第一笔，inspect 检查，apply 应用副本。"),
                      "zoom":num(0.5,4,"仅 zoom，1 为适配纸张。"),"target_id":id],["draft_id","action"]),readOnly:false),
            tool("templates","查询落笔离线模板。无参数列出模板；传 template 获取字段 ID、毫米位置、列顺序、曲线绑定及对纸点；传 draft_id 查看指定草稿。",obj(["template":template,"draft_id":id])),
            tool("compose","按模板或草稿副本创建全新 .luobi，返回 draft_id 和检查结果。示例数值标记 example，不得编造实测。仅对用户给出的测量值使用 measured。custom 可按毫米布局。不会启动写字机。",
                 obj(["template":template,"draft_id":id,"title":str("草稿标题",180),
                      "data_kind":choice(["example","measured","no_data"],"含表格或曲线数据时明确指定 example 或 measured。"),
                      "text":str("仅适用于 plain。"),"pages":array(customPage,1,100,"仅适用于 custom。"),
                      "fields":array(fill,1,1000),"format":fmt,"preferred_page":page,
                      "page_edits":array(pageEdit,1,100,"仅对 draft_id 使用。按页改字号、行距、笔宽、个人风格、预存写法或自由正文。每页最多出现一次。")]),readOnly:false),
            tool("preflight","按真实笔画检查缺字、重叠、越界和曲线数据；不代表进行了硬件测试。",obj(["draft_id":id,"page":page],["draft_id"])),
            tool("preview","返回指定草稿的 PNG。默认只显示新增笔迹。仅需套写对照时明确设 backdrop=true。",obj(["draft_id":id,"page":page,"sheet":sheet,"backdrop":bool,"max_edge":num(480,2400,int:true)],["draft_id"])),
            tool("export","PDF 和单线 SVG 仅含手写内容。旧参数 backdrop 已忽略，底图只用于 PNG 对照。",obj(["draft_id":id,"format":choice(["pdf","svg"],"格式"),"page":page,"sheet":sheet,"backdrop":bool],["draft_id","format"]),readOnly:false),
            tool("open","在原生落笔中打开已创建的草稿供用户预览。不会发送指令、连接设备或开始运动。",obj(["draft_id":id],["draft_id"]),readOnly:false)
        ]
    }()
}

private extension Bridge {
    static func template(_ name:String)throws->Notebook {
        switch name {
        case "engine","engine_demo":return Templates.engine(sample:name=="engine_demo")
        case "lab":
            var lab=Templates.lab().clearEntries()
            // Never infer the range of physical readings from illustrative data.
            for i in lab.pages.indices {
                for j in lab.pages[i].zones.indices where lab.pages[i].zones[j].kind == .plot &&
                    lab.pages[i].zones[j].graph?.printedAxes != true {
                    lab.pages[i].zones[j].graph?.lowerX=nil
                    lab.pages[i].zones[j].graph?.upperX=nil
                    lab.pages[i].zones[j].graph?.lowerY=nil
                    lab.pages[i].zones[j].graph?.upperY=nil
                }
            }
            return lab
        case "lab_demo":return Templates.lab()
        case "calibration":return Templates.calibration()
        case "plain","custom":
            var b=Notebook.plain();b.pages[0].style.choose(.a4);b.templateKey=name
            return b
        default:throw LuobiError("未知模板。")
        }
    }
    static func address(_ i:Int,_ j:Int)->String {"p\(i+1).\(j+1)"}
    static func locate(_ id:String,page:Int?=nil,book:Notebook)throws->(Int,Int) {
        // Reserved addresses and UUIDs are never aliases for a field name
        // on a different page, even if a custom label looks like "p3.1".
        let addr=id.lowercased()
        let reserved=UUID(uuidString:id) != nil || addr.range(of:#"^p[0-9]+\.[0-9]+$"#,options:.regularExpression) != nil
        var matches=[(Int,Int)]()
        for (i,p) in book.pages.enumerated() where page==nil || page==i+1 {
            for (j,z) in p.zones.enumerated() {
                if addr==address(i,j) || z.id.uuidString==id.uppercased(){return (i,j)}
                if !reserved && !id.isEmpty && z.name==id {matches.append((i,j))}
            }
        }
        guard matches.count==1 else {throw LuobiError("无法唯一匹配区域「\(id)」。请先用 luobi_templates 查询并使用 p3.1 这类区域编号。")}
        return matches[0]
    }
    static func signature(_ z:Zone,_ page:Int,_ field:Int)->String {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        guard let bytes=try? encoder.encode(z) else{return ""}
        let key=Data((address(page,field)+"/").utf8)+bytes
        return SHA256.hash(data:key).map{String(format:"%02x",$0)}.joined()
    }
    static func numbers(_ value:Any?)->[Double] {(value as? [Any] ?? []).compactMap(number)}
    static func apply(_ input:Object?,to format:inout Format,originals:Personal)throws {
        guard let data=input else{return}
        if let face=data["face"] as? String {format.face=PenFace(rawValue:face)}
        if let flag=data["use_personal"] as? Bool {format.usePersonal=flag}
        if let flag=data["use_traits"] as? Bool {format.useTraits=flag}
        if let flag=data["pen_rhythm"] as? Bool {format.penRhythm=flag}
        if let choices=data["ai_picks"] as? [Object] {
            guard let hand=format.hand,var list=hand.alternatives else {
                throw LuobiError("这页没有预存的 AI 写法。请先在落笔中载入笔迹档案。")
            }
            var seen=Set<String>()
            for item in choices {
                guard let c=item["char"] as? String,c.unicodeScalars.count==1,
                      let n=c.unicodeScalars.first?.value,(0x3400...0x9fff).contains(n),
                      list.forms[c]?.count==2,let pick=item["choice"] as? String else {
                    throw LuobiError("只能选择档案中已预存的单个汉字写法。")
                }
                guard seen.insert(c).inserted else{throw LuobiError("「\(c)」的写法重复设置。")}
                if pick=="reset" {list.picks[c]=nil;continue}
                guard originals[c]==nil else{throw LuobiError("「\(c)」已有本人原字，会优先使用原字。")}
                guard format.usePersonal != false,format.useTraits != false,(format.face ?? .kai)==hand.base else {
                    throw LuobiError("选用 AI 写法时请同时启用本人字库和个人风格，字体需为 \(hand.base.rawValue)。")
                }
                list.picks[c]=pick=="clear" ? 0:1
            }
            format.hand?.alternatives=list
        }
        if let style=data["style"] as? String {
            format.script=style=="formal" ? .formal:style=="natural" ? .natural:.flowing
            format.variation=format.script.spread
        }
        if let n=data["variation"] as? Double{format.variation=n}
        if let n=data["size"] as? Double{format.size=n}
        if let n=data["pitch"] as? Double{format.pitch=n}
        if let n=data["gap"] as? Double{format.gap=n}
        if let n=data["nib"] as? Double{format.nib=n}
        if let n=data["indent"] as? Int{format.indent=n}
        let m=numbers(data["margins"])
        if m.count==4 {(format.top,format.right,format.bottom,format.left)=(m[0],m[1],m[2],m[3])}
        if format.pitch<format.size && data["pitch"]==nil {format.pitch=format.size}
        var check=format;check.normalize()
        guard format==check else{throw LuobiError("纸张、边距、行距与字高不兼容。")}
    }
    static func customPage(_ item:Object,_ index:Int)throws->Manuscript {
        var d=Manuscript(title:item["title"] as? String ?? "第 \(index+1) 页")
        d.style.paper = .blank
        guard item["paper"]==nil || item["size_mm"]==nil else{throw LuobiError("paper 与 size_mm 请二选一。")}
        switch item["paper"] as? String {
        case "card":d.style.choose(.card)
        case "B5":d.style.choose(.b5)
        case "A5":d.style.choose(.a5)
        default:d.style.choose(.a4)
        }
        let size=numbers(item["size_mm"])
        if size.count==2 {d.style.width=size[0];d.style.height=size[1];d.style.normalize()}
        if let refs=item["reference_mm"] as? [Any] {
            let a=numbers(refs[0]),b=numbers(refs[1])
            d.reference=ReferencePair(name:"自定义参考线",a:Pt(a[0],a[1]),b:Pt(b[0],b[1]))
        }
        if let text=item["text"] as? String {
            guard item["elements"]==nil else{throw LuobiError("整页正文与指定位置的填写区不能同时使用。")}
            d.text=text
        }
        if let elements=item["elements"] as? [Object] {
            for e in elements {
                let rect=numbers(e["rect_mm"])
                guard rect.count==4,let name=e["name"] as? String,!name.isEmpty else{throw LuobiError("缺少填写区名称或尺寸。")}
                var z=Zone(name:name,text:"",area:Area(x:rect[0],y:rect[1],w:rect[2],h:rect[3]))
                switch e["type"] as? String {
                case "table":z.kind = .table;z.table=TableSpec()
                case "plot":z.kind = .plot;z.graph=GraphSpec()
                case "formula":z.kind = .formula
                case "drawing":z.kind = .drawing
                default:z.kind = .text
                }
                d.zones.append(z)
            }
        }
        return d
    }
    static func rowText(_ raw:[[Any]])throws->String {
        let rows=try raw.map { row in
            try row.map { cell -> String in
                if let n=cell as? NSNumber{return n.stringValue}
                guard let s=cell as? String,!s.contains(where:{"\t\r\n".contains($0)}) else{throw LuobiError("单个表格值不能包含换行或制表符。")}
                return s
            }
        }
        let text=LabData.serialize(rows)
        guard LabData.parse(text)==rows else{throw LuobiError("行列数据无法无损转换，请检查行首空格、空白行和分隔符。")}
        return text
    }
    static func fill(_ values:Object,_ zone:inout Zone,book:Notebook,declared:String?,fixed:Bool)throws {
        if zone.isLegend && book.sample {throw LuobiError("示例数据标记不可修改，请改用空白模板。")}
        let data=values["rows"] as? [[Any]]
        let content=values["text"] as? String
        if data != nil && content != nil {throw LuobiError("rows 与 text 请二选一。")}
        if values["table"] != nil && zone.kind != .table || values["graph"] != nil && zone.kind != .plot ||
            values["paths"] != nil && zone.kind != .drawing || (data != nil && ![.plot,.table].contains(zone.kind)) ||
            (content != nil && zone.kind == .drawing) {throw LuobiError("「\(zone.name)」的类型与传入数据不匹配。")}
        if let n=values["size"] as? Double {zone.size=n}
        if let n=values["pitch"] as? Double {zone.pitch=n}
        if let n=values["fit"] as? Bool {zone.fit=n}
        if let n=values["center"] as? Bool {zone.center=n}
        if let table=values["table"] as? Object {
            guard !fixed else{throw LuobiError("印刷表格的行列和表头固定，请只传数据。")}
            var t=zone.table ?? TableSpec()
            if let v=table["rows"] as? Int{t.rows=v}
            if let v=table["columns"] as? Int{t.columns=v}
            if let v=table["rules"] as? Bool{t.rules=v}
            if let v=table["headings"] as? Bool{t.headings=v}
            if let v=table["labels"] as? [String]{t.labels=v}
            if table["widths"] != nil{t.widths=numbers(table["widths"])}
            if !t.widths.isEmpty && t.columns != 0 && t.widths.count != t.columns {throw LuobiError("列宽数量与列数不一致。")}
            zone.table=t
        }
        if let plot=values["graph"] as? Object {
            var g=zone.graph ?? GraphSpec()
            if let key=plot["source"] as? String {
                let (p,j)=try locate(key,book:book)
                let src=book.pages[p].zones[j]
                guard src.kind == .table else {throw LuobiError("图表来源必须为数据表。")}
                g.source=src.id
            }
            if let v=plot["caption"] as? String{g.caption=v}
            if let v=plot["x_label"] as? String{g.xlabel=v}
            if let v=plot["y_label"] as? String{g.ylabel=v}
            if let v=plot["x_column"] as? Int{g.xColumn=v-1}
            if let v=plot["y_column"] as? Int{g.yColumn=v-1}
            if let v=plot["x_ticks"] as? Int{g.ticksX=v}
            if let v=plot["y_ticks"] as? Int{g.ticksY=v}
            if let v=plot["axes"] as? Bool{g.axes=v}
            if let v=plot["printed_axes"] as? Bool{g.printedAxes=v}
            if let v=plot["points"] as? Bool{g.showPoints=v}
            if let v=plot["style"] as? String{g.style=v=="line" ? .line:v=="scatter" ? .scatter:.smooth}
            let x=numbers(plot["x_range"]),y=numbers(plot["y_range"])
            if x.count==2 {(g.lowerX,g.upperX)=(x[0],x[1])}
            if y.count==2 {(g.lowerY,g.upperY)=(y[0],y[1])}
            zone.graph=g
        }
        if let lines=values["paths"] as? [[[Any]]] {
            zone.paths=lines.map{$0.map{point in let p=numbers(point);return Pt(p[0],p[1])}}
        }
        if data != nil || content != nil {
            guard zone.graph?.source==nil else {throw LuobiError("「\(zone.name)」会随原始表格更新，请修改关联数据表。")}
            zone.text=try data.map(rowText) ?? content ?? ""
            if [.table,.plot].contains(zone.kind) && !zone.text.isEmpty {
                if !book.sample && declared != "measured" {throw LuobiError("传入数据表或曲线时，请标明 data_kind 为 example 或 measured。没有实测值请保持空白。")}
                if fixed, let t=zone.table {
                    let parsed=LabData.parse(zone.text)
                    if t.columns>0 && parsed.contains(where:{$0.count != t.columns}) {
                        throw LuobiError("「\(zone.name)」每行需 \(t.columns) 列，按模板顺序填写，不含表头、序号。空项用空字符串。")
                    }
                }
            }
        }
    }
    static func compose(_ a:Object,original:Notebook?)throws->Notebook {
        let kind=a["data_kind"] as? String,source=a["draft_id"] as? String
        guard source==nil || a["template"]==nil else {throw LuobiError("template 与 draft_id 请二选一。")}
        let key=a["template"] as? String ?? (a["pages"] != nil ? "custom":"plain")
        var book=try original ?? template(key)
        guard !(book.sample && (kind=="measured" || kind=="no_data")) else{throw LuobiError("示例不能改标实测，请用 engine 或 lab 空白模板。")}
        if let title=a["title"] as? String,!title.isEmpty{book.name=title}
        if kind=="example" {book.sample=true}
        if book.sample && !book.name.contains("示例") {book.name+=" · 示例"}
        let pages=a["pages"] as? [Object]
        if let pages {
            guard key=="custom",source==nil else{throw LuobiError("pages 仅用于创建自定义模板。")}
            book.pages=try pages.enumerated().map{try customPage($0.element,$0.offset)}
        } else if key=="custom" && source==nil {throw LuobiError("自定义页面不能为空。")}
        if let text=a["text"] as? String {
            guard book.pages.count==1,book.pages[0].zones.isEmpty,pages==nil else{throw LuobiError("请传 fields 选择区域，整页 text 只适合自由正文。")}
            book.pages[0].text=text
        }
        if let p=a["preferred_page"] as? Int {
            guard book.pages.indices.contains(p-1) else {throw LuobiError("默认页超出报告范围。")}
            book.preferred=p-1
        }
        let structure=book
        var changes=[Int:Object]()
        for edit in a["page_edits"] as? [Object] ?? [] {
            guard original != nil,let n=edit["page"] as? Int,book.pages.indices.contains(n-1) else {
                throw LuobiError("page_edits 只接受已有草稿中的页码。")
            }
            let i=n-1
            guard changes[i]==nil else{throw LuobiError("第 \(n) 页重复修改，请合并请求。")}
            let local=edit["format"] as? Object ?? [:]
            guard !local.isEmpty || edit["text"] != nil else {throw LuobiError("请为第 \(n) 页指定正文或版式。")}
            if let text=edit["text"] as? String {
                guard book.pages[i].zones.isEmpty,a["text"]==nil else{throw LuobiError("第 \(n) 页已有填写区，或重复指定了正文。")}
                book.pages[i].text=text
            }
            if changes.isEmpty && a["preferred_page"]==nil {book.preferred=i}
            changes[i]=local
        }
        for i in book.pages.indices {
            var format=a["format"] as? Object ?? [:]
            let local=changes[i] ?? (pages?[i]["format"] as? Object ?? [:])
            guard local["ai_picks"]==nil || format["ai_picks"]==nil else{throw LuobiError("AI 写法请在整本或单页中选择一处设置。")}
            format.merge(local){_,page in page}
            if !format.isEmpty {
                let originals=format["ai_picks"]==nil ? [:]:book.custom.merging(book.pages[i].personal){_,page in page}
                try apply(format,to:&book.pages[i].style,originals:originals)
                // Existing report text boxes often have explicit type sizes.
                // A page edit reaches those too, while leaving numeric fields,
                // chart legends and formulas at their data-specific settings.
                if changes[i] != nil && (local["size"] != nil || local["pitch"] != nil) {
                    let f=book.pages[i].style
                    for j in book.pages[i].zones.indices {
                        var z=book.pages[i].zones[j]
                        guard z.kind == .text,!z.isLegend else {continue}
                        if local["size"] != nil,z.size != nil {z.size=f.size}
                        if local["pitch"] != nil,z.pitch != nil {z.pitch=f.pitch}
                        if (z.pitch ?? f.pitch)<(z.size ?? f.size) {
                            guard local["pitch"]==nil else{throw LuobiError("第 \(i+1) 页行距小于「\(z.name)」的字高。")}
                            z.pitch=z.size ?? f.size
                        }
                        book.pages[i].zones[j]=z
                    }
                }
            }
            if let page=pages?[i] {
                for (j,e) in (page["elements"] as? [Object] ?? []).enumerated(){
                    try fill(e,&book.pages[i].zones[j],book:structure,declared:kind,fixed:false)
                }
            }
        }
        var seen=Set<UUID>()
        for change in a["fields"] as? [Object] ?? [] {
            guard let key=change["field"] as? String else {throw LuobiError("请指定区域编号。")}
            let (p,j)=try locate(key,page:change["page"] as? Int,book:book)
            if let expected=change["signature"] as? String {
                guard expected.utf8.count==64,expected==signature(structure.pages[p].zones[j],p,j) else {
                    throw LuobiError("「\(key)」已发生变化或与签名不符，请重新查询 luobi_templates。")
                }
            }
            if seen.isEmpty && changes.isEmpty && a["preferred_page"]==nil {book.preferred=p}
            var z=book.pages[p].zones[j]
            guard seen.insert(z.id).inserted else{throw LuobiError("区域「\(z.name)」出现多次，请合并修改。")}
            try fill(change,&z,book:book,declared:kind,fixed:book.pages[p].template != .none)
            book.pages[p].zones[j]=z
        }
        if book.sample {try markExamples(&book)}
        return book
    }

    // Sample provenance must survive exporting ink alone. Reuse a reserved
    // label on printed worksheets. A custom plot needs an unoccupied strip.
    static func markExamples(_ book:inout Notebook)throws {
        let note="示例数据，非实测"
        for i in book.pages.indices {
            let d=book.resolved(i)
            if d.zones.isEmpty {
                if !d.text.isEmpty && !d.text.contains(note) {book.pages[i].text=note+"\n"+d.text}
                continue
            }
            let hasData=d.zones.contains { ($0.kind == .plot || $0.kind == .table) && $0.enabled && !$0.text.isEmpty }
            guard hasData else {continue}
            if let j=d.zones.firstIndex(where:{$0.isLegend}) {
                if !d.zones[j].text.contains("非实测") {book.pages[i].zones[j].text=note}
                book.pages[i].zones[j].enabled=true
                continue
            }
            if d.zones.contains(where:{$0.enabled && $0.kind == .text && $0.text.contains(note)}) {continue}
            let w=min(d.style.width-6,50)
            let x=(d.style.width-w)/2
            let candidates=[3.0,d.style.height-9.0]+d.zones.map{$0.area.bottom+1}
            let boxes=candidates.map{Area(x:x,y:$0,w:w,h:6)}
            guard d.zones.count<100,let area=boxes.first(where:{ box in
                box.bottom<=d.style.height-2 && !d.zones.contains(where:{$0.area.rect.intersects(box.rect)})
            }) else {throw LuobiError("示例图表请在页面上留出 50 × 6 mm 的标记区，或加上「示例数据，非实测」文字。")}
            let z=Zone(name:"数据来源说明",text:note,area:area,center:true,size:3.5,pitch:5,isLegend:true)
            book.pages[i].zones.append(z)
        }
    }
}

private extension Bridge {
    static func formatInfo(_ doc:Manuscript,_ book:Notebook)->Object {
        let f=doc.style
        let script=f.script == .formal ? "formal":f.script == .flowing ? "flowing":"natural"
        var item:Object=["face":(f.face ?? .kai).rawValue,"style":script,"variation":f.variation,
                         "size":f.size,"pitch":f.pitch,"gap":f.gap,"nib":f.nib,"indent":f.indent,
                         "margins":[f.top,f.right,f.bottom,f.left],"use_personal":f.usePersonal != false,
                         "use_traits":f.useTraits != false,"pen_rhythm":f.penRhythm == true]
        if let hand=f.hand {
            item["profile_base"]=hand.base.rawValue
            if let choices=hand.alternatives {
                // The MCP needs only choices relevant to the published prose.
                // Do not serialize the personal dictionary, unreferenced
                // characters, fitted coefficients, or normalized strokes.
                let prose=doc.zones.isEmpty ? doc.text:doc.zones.filter{$0.enabled && $0.kind == .text && !$0.isLegend}.map(\.text).joined()
                var seen=Set<String>(),available=[String](),picks=[Object]()
                for c in prose {
                    let key=String(c)
                    guard seen.insert(key).inserted,choices.forms[key] != nil,book.custom[key]==nil,doc.personal[key]==nil else{continue}
                    available.append(key)
                    if let n=choices.picks[key] {picks.append(["char":key,"choice":n==0 ? "clear":"joined"])}
                }
                item["ai_available"]=available.joined()
                item["ai_picks"]=picks
            }
        }
        return item
    }
    static func describe(_ book:Notebook,includeContent:Bool)->Object {
        let links=Dictionary(uniqueKeysWithValues:book.pages.enumerated().flatMap{i,p in p.zones.enumerated().map{j,z in (z.id,address(i,j))}})
        let pages=book.pages.enumerated().map { i,p -> Object in
            let fields=p.zones.enumerated().map { j,z -> Object in
                var item:Object=["field":address(i,j),"name":z.name,"id":z.id.uuidString,"kind":z.kind.rawValue,
                                 "rect_mm":[z.area.x,z.area.y,z.area.w,z.area.h],"enabled":z.enabled]
                if includeContent {item["signature"]=signature(z,i,j)}
                item["size"]=z.size ?? p.style.size
                item["pitch"]=z.pitch ?? p.style.pitch
                item["fit"]=z.fit
                if let t=z.table {item["table"]=["rows":t.rows,"columns":t.columns,"labels":t.labels,"draw_rules":t.rules,"draw_headings":t.headings] as Object}
                if let g=z.graph {
                    let printed=g.printedAxes==true
                    // Keep output-only metadata alongside graph, so graph
                    // itself can be read, edited and passed back as input.
                    item["rect_role"]=printed ? "plot_area":"chart_box"
                    item["draws_axes"]=g.axes && !printed
                    var graph:Object=["caption":g.caption,"x_column":g.xColumn+1,"y_column":g.yColumn+1,
                                      "x_label":g.xlabel,"y_label":g.ylabel,"x_ticks":g.ticksX,"y_ticks":g.ticksY,
                                      "style":g.style == .smooth ? "smooth":g.style == .scatter ? "scatter":"line",
                                      "points":g.showPoints,"axes":g.axes,"printed_axes":printed]
                    if let lo=g.lowerX,let hi=g.upperX {graph["x_range"]=[lo,hi]}
                    if let lo=g.lowerY,let hi=g.upperY {graph["y_range"]=[lo,hi]}
                    if let src=g.source {graph["source"]=links[src] ?? "missing"}
                    item["graph"]=graph
                }
                if includeContent && z.graph?.source==nil {item["text"]=z.text}
                return item
            }
            let ref=p.defaultRef
            var data:Object=["page":i+1,"title":p.title,"size_mm":[p.style.width,p.style.height],
                             "reference":ref.name,"reference_mm":[[ref.a.x,ref.a.y],[ref.b.x,ref.b.y]],"fields":fields]
            data["format"]=formatInfo(p,book)
            if includeContent && p.zones.isEmpty {data["text"]=p.text}
            return data
        }
        return ["name":book.name,"sample":book.sample,"pages":pages,"preferred_page":book.preferred+1,"numbering":"page, field and column start at 1"]
    }
    static func details(_ plan:PagePlan)->Object {
        var seen=Set<Character>()
        let missing=String(plan.missing.map(\.char).filter{seen.insert($0).inserted})
        var result:Object=["characters":plan.count,"strokes":plan.strokes.count,"ink_mm":(plan.ink*10).rounded()/10,
                          "empty":plan.strokes.isEmpty,"missing":missing,"warnings":plan.warnings,"valid":plan.valid]
        if let a=plan.bounds {result["bounds_mm"]=[a.x,a.y,a.w,a.h].map{($0*100).rounded()/100}}
        return result
    }
    static func preflight(_ book:Notebook,selected:Int?)throws->Object {
        var summaries=[Object](),ok=true,total=0,physical=0
        for i in book.pages.indices where selected==nil || i+1==selected {
            try autoreleasepool {
                let doc=book.resolved(i)
                let result=Typesetter.make(doc)
                let blanks=doc.zones.enumerated().compactMap{j,z -> String? in
                    if z.enabled && z.text.isEmpty && z.kind != .drawing && !z.isLegend{return address(i,j)}
                    return nil
                }
                var row:Object=["page":i+1,"title":doc.title,"unfilled":blanks,"sheets":result.pages.map(details)]
                let image=PlotDrawing.background(doc)
                if image==nil && (doc.template != .none || doc.background != nil) {
                    row["issue"]="纸张底图无法读取。";ok=false
                }
                if let image {
                    var marks=[Pt]()
                    for plan in result.pages where !plan.strokes.isEmpty && marks.count<40 {
                        marks.append(contentsOf:PrintedOverlap.check(plan,paper:doc,background:image).prefix(40-marks.count))
                    }
                    if !marks.isEmpty {
                        row["review_printed_overlap_mm"]=marks.map{[($0.x*10).rounded()/10,($0.y*10).rounded()/10]}
                        row["review_note"]="这些位置的笔迹可能覆盖底图印刷内容，请预览并核对。"
                    }
                }
                if let issue=result.issue {row["issue"]=issue;ok=false}
                if result.pages.contains(where:{!$0.warnings.isEmpty || !$0.missing.isEmpty}) {ok=false}
                total+=result.pages.reduce(0){$0+$1.strokes.count}
                physical+=result.pages.count
                guard total<900_000,physical<=1000 else{throw LuobiError("草稿过大，请按实验或章节拆分。")}
                summaries.append(row)
            }
        }
        return ["name":book.name,"sample":book.sample,"preferred_page":book.preferred+1,"sheets":physical,
                "strokes":total,"layout_ok":ok,"has_ink":total>0,"pages":summaries,"hardware_tested":false,
                "note":book.sample ? "示例数据，非实测。预检仅检查排版。":"未填区域保持空白，请逐页检查实测数据、落笔位置与纸张校准。"]
    }
    static func demandClean(_ book:Notebook)throws {
        let report=try preflight(book,selected:nil)
        guard report["layout_ok"] as? Bool==true else {throw LuobiError("报告存在缺字、溢出或无效数据，请先检查 luobi_preflight。")}
    }
}

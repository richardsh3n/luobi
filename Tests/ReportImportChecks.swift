import AppKit
import Foundation

@main struct ReportImportChecks {
    @MainActor static func main() throws {
        _=NSApplication.shared.setActivationPolicy(.accessory)
        let board=NSPasteboard.withUniqueName()
        defer{board.releaseGlobally()}
        guard let folder=ProcessInfo.processInfo.environment["LUOBI_TEST_INBOX"],
              Bridge.inbox.path==folder else{exit(2)}
        let here=URL(fileURLWithPath:folder).deletingLastPathComponent()
        let s=Studio(test:true)
        func awaitUI() {
            let timeout=Date().addingTimeInterval(25)
            while s.loading != nil && Date()<timeout {RunLoop.current.run(until:Date().addingTimeInterval(0.04))}
            precondition(s.loading==nil)
        }
        func example(_ prompt:String)throws -> [String:Any] {
            let json=String(prompt.split(separator:"\n").first{$0.first=="{"}!)
            let bytes=try ReportImport.content(json)
            _=try Bridge.importReport(bytes)
            return try JSONSerialization.jsonObject(with:bytes) as! [String:Any]
        }
        s.copyReportPrompt(to:board);awaitUI()
        let engine=board.string(forType:.string)!
        let e=try example(engine)
        precondition(e["template"] as? String=="engine")
        precondition(engine.contains("p3.1") && engine.contains("最多 10 行，每行 9 列") && engine.contains("最多 6 行，每行 7 列"))
        precondition(!engine.contains("p3.2") && !engine.contains("p3.3") && !engine.contains("实验二数据说明") && !engine.contains("2400"))
        let lab=try ReportImport.prompt(Templates.lab())
        let l=try example(lab)
        precondition(l["template"] as? String=="lab" && lab.contains("最多 5 行，每行 3 列") && !lab.contains("p1.9"))
        let custom=try example(ReportImport.prompt(.plain()))
        precondition(custom["template"] as? String=="custom")
        var b=Notebook.plain()
        b.pages[0].zones=[Zone(name:"实验结论",text:"原文不上剪贴板",area:Area(x:20,y:25,w:100,h:20))]
        let prompt=try ReportImport.prompt(b)
        let snap=try example(prompt)
        let id=snap["draft_id"] as! String
        precondition(!prompt.contains("原文不上剪贴板") && prompt.contains("实验结论"))
        let origin=try Notebook.read(Bridge.draftData(id).0)
        precondition(origin.pages[0].zones[0].text=="原文不上剪贴板")
        print("PASS blank engine/lab, custom graph, private local snapshot, usable JSON examples")
        let json=#"{"template":"lab","data_kind":"measured","fields":[{"field":"p1.8","rows":[["2","0.20","10"],["3","0.30","10"]]}]}"#
        let wrapped="\u{feff} ```JSON\r\n"+json+"\r\n```\n"
        let parsed=try ReportImport.content(wrapped)
        precondition(parsed==Data(json.utf8))
        board.clearContents();board.setString(wrapped,forType:.string)
        s.pasteReport(from:board);awaitUI()
        precondition(s.alertText.isEmpty && !s.book.sample && s.doc.zones[7].text.contains("0.20"))
        precondition(s.book.resolved(0).zones[8].text==s.doc.zones[7].text)
        let test=here.appendingPathComponent("report.json")
        try Data("{\"text\":\"实验报告\"}".utf8).write(to:test)
        s.importReport(from:test);awaitUI()
        precondition(s.alertText.isEmpty && s.doc.text=="实验报告")
        print("PASS fenced clipboard import, linked curve, trailing zeros, plain JSON file")
        let original=s.book
        let before=try FileManager.default.contentsOfDirectory(atPath:folder).count
        for bad in ["", "[]", "这里是结果 "+json, "{}{}", "```swift\n{}\n```", "```json\n{}\n```\n解释", "{\"method\":\"tools/call\"}", "{\"text\":\"data\",\"command\":\"hello\"}", "{\"template\":\"engine\",\"data_kind\":\"measured\",\"fields\":[{\"field\":\"p3.1\",\"rows\":[[1,2]]}]}"] {
            s.alertText=""
            board.clearContents();board.setString(bad,forType:.string)
            s.pasteReport(from:board);awaitUI()
            precondition(!s.alertText.isEmpty && s.book==original && !s.controller.isOpen)
        }
        let after=try FileManager.default.contentsOfDirectory(atPath:folder).count
        precondition(before==after)
        let huge=String(repeating:"0",count:4*1024*1024+150)
        precondition((try? ReportImport.content(huge))==nil)
        print("PASS malformed payloads, envelope, command, row mismatch and size rejected without writing a draft")
    }
}

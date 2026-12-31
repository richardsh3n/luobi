import AppKit
import Foundation
import UniformTypeIdentifiers

// Personal pen profiles are entirely optional. Only the shapes and fitted
// statistics are transferable. Blank forms, photographs and notes are excluded.
struct PersonalFile:Codable,Equatable {
    var version=1
    var glyphs:Personal
    var face:PenFace
    var traits:HandTraits?
    var gapRatio:Double?
    var style:ScriptStyle
    var variation:Double
    var penRhythm:Bool?=nil
    static func make(_ book:Notebook,current:Int)throws->Self {
        let f=book.pages[current.clamped(0,book.pages.count-1)].style
        guard !book.custom.isEmpty else {throw LuobiError("请先从照片收录笔迹，或在个人字库里写几个字。")}
        let result=Self(glyphs:book.custom,face:f.face ?? .kai,traits:f.hand,gapRatio:f.gap/f.size,style:f.script,variation:f.variation,penRhythm:f.penRhythm)
        return try result.validated()
    }
    private func validated()throws->Self {
        guard version==1,!glyphs.isEmpty,traits?.adjustment?.valid != false,traits?.alternatives?.valid != false else{throw LuobiError("无法读取这份笔迹档案。")}
        var page=Manuscript();page.personal=glyphs
        _=try page.checked()
        var a=self
        a.traits?.normalize();a.variation=variation.clamped(0,1)
        a.gapRatio=gapRatio?.clamped(0,0.4)
        return a
    }
    static func read(_ url:URL)throws->Self {
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=60*1024*1024 else{throw LuobiError("笔迹档案不得超过 60 MB。")}
        return try JSONDecoder().decode(Self.self,from:Data(contentsOf:url)).validated()
    }
    func write(_ url:URL)throws {
        let bytes=try JSONEncoder().encode(validated())
        guard bytes.count<=60*1024*1024 else{throw LuobiError("字库过大，请分开保存。")}
        try bytes.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }
    func using(_ before:Notebook)throws->Notebook {
        let profile=try validated()
        var next=before
        for (char,extras) in profile.glyphs {
            let prior=next.custom[char] ?? []
            let new=prior+extras.filter{!prior.contains($0)}
            guard new.count<=20 else{throw LuobiError("合并后「\(char)」超过 20 种写法，暂未修改手稿。")}
            next.custom[char]=new
        }
        for i in next.pages.indices {
            var f=next.pages[i].style
            f.hand=profile.traits;f.usePersonal=true;f.useTraits=true;f.face=profile.face
            if let g=profile.gapRatio {f.gap=min(8,f.size*g)}
            if let rhythm=profile.penRhythm {f.penRhythm=rhythm}
            f.script=style;f.variation=variation;f.normalize()
            next.pages[i].style=f
        }
        return try next.checked()
    }
}
extension Studio {
    func exportHandwriting() {
        do {
            let pen=try PersonalFile.make(book,current:current)
            guard let url=destination("我的笔迹",ext:"luobipen",title:"保存笔迹档案") else{return}
            try pen.write(url);toast("已保存 \(pen.glyphs.count) 个字和书写风格。档案不含照片或报告正文。")
        }catch {self.error(error.localizedDescription)}
    }
    func importHandwriting(_ source:URL?=nil) {
        guard canEdit,panel==nil else{return}
        var choice=source
        if source==nil {
            let picker=NSOpenPanel()
            picker.allowedContentTypes=[UTType(filenameExtension:"luobipen") ?? .data]
            picker.title="将笔迹档案应用到本册";picker.prompt="选取"
            guard picker.runModal() == .OK else{return}
            choice=picker.url
        }
        guard let choice else{return}
        do {
            let pen=try PersonalFile.read(choice)
            let confirm=NSAlert()
            confirm.messageText="把这份笔迹合并到当前手稿？"
            let note=pen.traits?.adjustment == nil ? "":"并应用在本机学到的字形参数"
            confirm.informativeText="档案包含 \(pen.glyphs.count) 个字，其他字以\(pen.face.title)为基础\(note)。将应用到整本手稿，原有字形会保留，可撤销。"
            confirm.addButton(withTitle:"应用到整本");confirm.addButton(withTitle:"取消")
            guard confirm.runModal() == .alertFirstButtonReturn else{return}
            let prepared=try pen.using(book)
            thumbnails.removeAll();mutate(refreshNow:true){$0=prepared}
            toast("已应用个人笔迹，请检查各页排版。")
        } catch {self.error("笔迹未导入。"+error.localizedDescription)}
    }
}

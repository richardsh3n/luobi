#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
dir="$(mktemp -d "${TMPDIR:-/tmp}/luobi-tests.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
export HOME="$dir/home" CFFIXED_USER_HOME="$dir/home" TMPDIR="$dir/tmp"
mkdir -p "$HOME" "$TMPDIR" "$dir/src"
ulimit -c 0
cat > "$dir/src/main.swift" <<'SWIFT'
import Foundation

// A fake current document only. No GUI process, real handwriting, serial
// controller or production IPC is linked into this executable.
var activeID:String?
func current()throws -> [String:Any] {
    if activeID==nil {
        let stroke:Glyph=[[Pt(0.20101,0.2),Pt(0.9,0.33)]]
        let second:Glyph=[[Pt(0.1,0.31),Pt(0.40404,0.8),Pt(0.9,0.8)]]
        let pair=[stroke,second]
        let choices=PenAlternatives(forms:["丁":pair,"十":pair,"测":pair,"甲":pair,"隐":pair],picks:["十":1])
        let hand=HandTraits(count:2,width:1,height:1,lean:0,slope:0,variation:0.3,base:.kai,
                            adjustment:.init(output:[Double](repeating:0.1415,count:32)),alternatives:choices)
        var book=Notebook.plain("测甲丁十")
        book.custom=["测":[stroke]]
        book.pages[0].personal=["甲":[second]]
        let box=Zone(name:"实验目的",text:"丁十",area:Area(x:12,y:14,w:64,h:19),size:4,pitch:6)
        let table=Zone(name:"实测",text:"",area:Area(x:10,y:40,w:118,h:32),kind:.table,table:TableSpec(rows:2,columns:2))
        let plot=Zone(name:"示图",text:"",area:Area(x:10,y:89,w:118,h:90),kind:.plot,graph:GraphSpec(source:table.id))
        book.pages.append(Manuscript(title:"测量",zones:[box,table,plot]))
        let template=Manuscript(text:"")
        book.pages[1].background=try PlotDrawing.preview(PagePlan(),page:template,maxEdge:512,backdrop:false)
        book.pages[1].backgroundName="private-fixture.png"
        for i in book.pages.indices {
            book.pages[i].style.hand=hand;book.pages[i].style.face = .kai
        }
        activeID=try Bridge.saveSessionDraft(book)
    }
    return ["draft_id":activeID!,"page":1,"available":true,"connected":false]
}
func focus(_ input:[String:Any])throws -> [String:Any] {
    let args=try Bridge.focusArguments(input)
    guard let source=args["draft_id"] as? String else{throw LuobiError("Missing source")}
    if let activeID,activeID != source {throw LuobiError("Stale live ID")}
    let book:Notebook
    if let target=args["target_id"] as? String {
        book=try Bridge.readRevision(target,of:source)
    } else {book=try Bridge.readDraft(source)}
    if let page=args["page"] as? Int,!(1...book.pages.count).contains(page){throw LuobiError("Wrong page")}
    var response=args
    if args["action"] as? String=="inspect" {
        response["report"]=try Bridge.checkDraft(book,page:args["page"] as? Int)
    }
    return response
}
guard ProcessInfo.processInfo.environment["LUOBI_TEST_INBOX"] != nil else {exit(2)}
Bridge.registerLive(current:current,focus:focus)
if !Bridge.runIfRequested(CommandLine.arguments) {exit(2)}
SWIFT
cp Sources/{Model,Ink,Layout,Toolpath,Registration,Lab,Files,PaperScan,Fields,Templates,PlotDrawing,Overlap,Bridge}.swift "$dir/src/"
xcrun swiftc -j 5 -swift-version 5 -D BRIDGE_TEST "$dir/src/"*.swift -o "$dir/bridge"
python3 Tests/BridgeChecks.py "$dir/bridge"

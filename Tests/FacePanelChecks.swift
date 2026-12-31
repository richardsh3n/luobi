import AppKit
import SwiftUI

@main struct FacePanelChecks {
    static func verify(_ value:Bool,_ note:String) {
        if !value {print("FAIL",note);exit(1)}
        print("PASS",note)
    }
    // The two legs of 大 must be at the bottom in page coordinates.
    // This catches a flipped Core Text to bitmap conversion at asset build time.
    static func upright(_ face:PenFace)->Bool {
        guard let glyph=PenLibrary.face(face).glyph("大") else{return false}
        let pts=glyph.flatMap{$0}
        guard let top=pts.map(\.y).min(),let bottom=pts.map(\.y).max() else{return false}
        let band=(bottom-top)*0.18
        func span(_ points:[Pt])->Double {
            let xs=points.map(\.x)
            return (xs.max() ?? 0)-(xs.min() ?? 0)
        }
        let upper=span(pts.filter{$0.y<=top+band})
        let lower=span(pts.filter{$0.y>=bottom-band})
        return lower > upper+0.18
    }
    @MainActor static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let s=Studio(test:true)
        let source=s.book
        let current=s.current
        let style=s.doc.style
        let proofs=FaceProof.make(FaceProof.example,style:style)
        verify(proofs.count==4 && proofs.values.allSatisfy{!$0.path.isEmpty && $0.missing.isEmpty},"four single-line vector proofs")
        verify(proofs.values.allSatisfy{$0.nib==style.nib && $0.size==style.size},"same size and nib as current page")
        let installed=PenFace.allCases.map{PenLibrary.face($0).chineseCount}
        print("Compiled handwriting libraries",installed)
        if !CommandLine.arguments.contains("--layout-only") {
            verify(installed.allSatisfy{$0>0},"four resources available")
            for face in PenFace.allCases {
                verify(upright(face),"upright glyph in "+face.title)
                print(face.title,"Kai fallback count",proofs[face]?.fallback ?? -1)
            }
            let paths=PenFace.allCases.compactMap{proofs[$0]?.path}
            verify(paths.indices.allSatisfy{i in paths.prefix(i).allSatisfy{$0 != paths[i]}},"four distinct handwriting paths")
        }
        verify(FaceProof.line(String(repeating:"试",count:40)).count==24 && FaceProof.line("试\n写")=="试 写","single-line input limit")
        let missing=FaceProof.make("试🛞",style:style)
        verify(missing.values.allSatisfy{$0.missing.contains("🛞") && $0.boxes.count==1},"unsupported marks are shown")
        verify(s.book==source && s.history.isEmpty,"preview never changes source")
        FacePanel.apply(style.face ?? .kai,to:s,whole:false)
        verify(s.history.isEmpty && s.book==source,"reapplying the initial face creates no changes or undo step")
        FacePanel.apply(.pen,to:s,whole:false)
        verify(s.doc.style.face == .pen && s.book.pages.indices.allSatisfy{$0==current || s.book.pages[$0]==source.pages[$0]},"current-page scope")
        let after=s.book
        if let thumbnail=PlotDrawing.background(s.doc) {s.thumbnails[0]=thumbnail}
        FacePanel.apply(.line,to:s,whole:true)
        verify(s.book.pages.allSatisfy{$0.style.face == .line} && s.thumbnails.isEmpty,"whole-book thumbnail invalidation")
        verify(zip(source.pages,s.book.pages).allSatisfy{$0.personal==$1.personal && $0.zones==$1.zones && $0.text==$1.text},"source content and personal strokes preserved")
        let daily=s.book,undoCount=s.history.count
        FacePanel.apply(.line,to:s,whole:true)
        verify(s.book==daily && s.history.count==undoCount,"reapplying Long Cang across the book remains a no-op")
        s.undo()
        verify(s.book==after,"one undo restores previous page selection")
        s.undo()
        verify(s.book==source,"undo to original")
        if CommandLine.arguments.contains("--no-window") {return}
        let showPen=CommandLine.arguments.contains("--pen")
        if showPen {FacePanel.apply(.pen,to:s,whole:false)}
        let hosting=NSHostingView(rootView:FacePanel(s:s).environment(\.colorScheme,.light))
        let window=NSWindow(contentRect:.init(x:0,y:0,width:864,height:560),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView=hosting;window.alphaValue=0.001;window.ignoresMouseEvents=true
        window.setFrameOrigin(NSPoint(x:-2000,y:-1200));window.orderBack(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+1.1) {
            hosting.layoutSubtreeIfNeeded()
            verify(hosting.bounds.size==CGSize(width:864,height:560),"sheet size")
            let image=hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds)!
            hosting.cacheDisplay(in:hosting.bounds,to:image)
            let path=URL(fileURLWithPath:showPen ? "../build/faces/panel-pen.png":"../build/faces/panel.png")
            try! image.representation(using:.png,properties:[:])!.write(to:path)
            print("PASS panel rendered",path.path)
            exit(0)
        }
        app.run()
    }
}

import Foundation
import CoreGraphics

// Advisory only. Compare the rendered pen footprint with local printed detail
// in page coordinates. Neither the background nor the document is modified.
enum PrintedOverlap {
    static func check(_ plan:PagePlan, paper:Manuscript, background:CGImage, cancelled:()->Bool = {false})->[Pt] {
        let f=paper.style
        guard !plan.strokes.isEmpty,!cancelled(),(1...1000).contains(f.width),
              (1...1000).contains(f.height),f.nib>0,f.nib.isFinite else{return []}
        // A4 is sampled at about eight pixels/mm. The two bounded, single
        // channel images stay under 13 MiB even for large square paper.
        let scale=min(10,2550/max(f.width,f.height))
        let w=max(5,Int((f.width*scale).rounded())),h=max(5,Int((f.height*scale).rounded()))
        let sx=Double(w)/f.width,sy=Double(h)/f.height
        let stride=(w+63) & ~63
        let area=CGRect(x:0,y:0,width:w,height:h)
        let space=CGColorSpaceCreateDeviceGray()
        func raster()->CGContext? {
            CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:stride,
                      space:space,bitmapInfo:CGImageAlphaInfo.none.rawValue)
        }
        guard let gray=raster() else{return []}
        gray.setFillColor(gray:1,alpha:1);gray.fill(area)
        gray.interpolationQuality = .low
        gray.draw(background,in:area)
        guard !cancelled(),let source=gray.data?.assumingMemoryBound(to:UInt8.self) else{return []}
        return withExtendedLifetime(gray) {
            var pen=Array(repeating:UInt8(0),count:stride*h)
            let radiusPx=f.nib*scale*0.5
            let reach=max(0.51,radiusPx+0.24)
            let reach2=reach*reach
            // Each real segment is a capsule, including round joins and caps.
            // Only compute distances on non-white pixels in short spans of
            // its bounding box. Long diagonal lines never scan an entire page.
            for (i,stroke) in plan.strokes.enumerated() where stroke.count>=2 {
                if i%128==0 && cancelled() {return []}
                var ax=stroke[0].x*sx,ay=stroke[0].y*sy
                for point in stroke.dropFirst() {
                    let bx=point.x*sx,by=point.y*sy
                    guard ax.isFinite,ay.isFinite,bx.isFinite,by.isFinite else{return []}
                    let dx=bx-ax,dy=by-ay
                    let length=max(abs(dx),abs(dy))
                    guard length<=Double(w+h)*2 else{return []}
                    let inv=1/max(0.0000001,dx*dx+dy*dy)
                    let count=max(1,Int(ceil(length/6)))
                    var x0=ax,y0=ay
                    for slice in 1...count {
                        let t=Double(slice)/Double(count)
                        let x1=ax+dx*t,y1=ay+dy*t
                        let loX=Int(max(0,min(Double(w),ceil(min(x0,x1)-reach-0.5))))
                        let hiX=Int(max(0,min(Double(w),floor(max(x0,x1)+reach-0.5)+1)))
                        let loY=Int(max(0,min(Double(h),ceil(min(y0,y1)-reach-0.5))))
                        let hiY=Int(max(0,min(Double(h),floor(max(y0,y1)+reach-0.5)+1)))
                        x0=x1;y0=y1
                        for y in loY..<hiY {
                            let ry=Double(y)+0.5-ay
                            for x in loX..<hiX {
                                let k=y*stride+x
                                if source[k]>=230 || pen[k]==255 {continue}
                                let rx=Double(x)+0.5-ax
                                let along=min(1,max(0,(rx*dx+ry*dy)*inv))
                                let vx=rx-along*dx,vy=ry-along*dy
                                let square=vx*vx+vy*vy
                                if square<=reach2 {
                                    let coverage=UInt8(min(255,max(65,(radiusPx+0.5-square.squareRoot())*255)))
                                    pen[k]=max(pen[k],coverage)
                                }
                            }
                        }
                    }
                    ax=bx;ay=by
                }
            }
            if cancelled() {return []}
            // Look for a narrow, locally dark valley across any of four axes.
            // Opposing samples reject gradients, coloured stock and shadows
            // which a fixed black/white threshold would misclassify as ink.
            let radius=max(2,Int((scale*1.05).rounded()))
            let diagonal=max(1,Int((scale*0.75).rounded()))
            let tile=max(3,Int((scale*1.8).rounded()))
            let columns=(w+tile-1)/tile+2,rows=(h+tile-1)/tile+2
            var cells=Array(repeating:Cell(),count:columns*rows)
            var any=false
            for y in 1..<(h-1) {
                if y%32==0 && cancelled() {return []}
                let line=y*stride
                let row=(y/tile+1)*columns+1
                let dy=min(radius,y,h-1-y)*stride
                let diagY=min(diagonal,y,h-1-y)*stride
                for x in 1..<(w-1) {
                    let k=line+x
                    guard pen[k]>=65 && source[k]<230 else{continue}
                    let mid=Int(source[k])
                    let dx=min(radius,x,w-1-x)
                    let diagX=min(diagonal,x,w-1-x)
                    let a=diagY+diagX,b=diagY-diagX
                    let across=max(min(source[k-dx],source[k+dx]),min(source[k-dy],source[k+dy]))
                    let slant=max(min(source[k-a],source[k+a]),min(source[k-b],source[k+b]))
                    let contrast=Int(max(across,slant))-mid
                    guard contrast>=25 else{continue}
                    // A printed stroke normally continues into at least one
                    // adjacent pixel. Ignore isolated sensor noise and specks.
                    let nearby=min(source[k-1],source[k+1],source[k-stride],source[k+stride],
                                   source[k-stride-1],source[k-stride+1],source[k+stride-1],source[k+stride+1])
                    guard Int(nearby)<mid+max(12,contrast*3/4) else{continue}
                    let score=contrast*Int(pen[k])
                    let c=row+x/tile
                    if score>cells[c].score {
                        cells[c].score=score
                        cells[c].point=Pt((Double(x)+0.5)/sx,(Double(y)+0.5)/sy)
                    }
                    cells[c].weight+=1
                    any=true
                }
            }
            guard any,!cancelled() else{return []}
            return representatives(&cells,columns:columns,cancelled:cancelled)
        }
    }

    private struct Cell {
        var point=Pt.zero
        var score=0
        var weight=0
    }

    // A long stroke drawn over a rule is one warning. Group touching cells,
    // then choose a real hit nearest each group's centre (never an empty gap).
    private static func representatives(_ cells:inout [Cell],columns:Int,cancelled:()->Bool)->[Pt] {
        let neighbours=[-columns-1,-columns,-columns+1,-1,1,columns-1,columns,columns+1]
        var hits=[(weight:Int,point:Pt)]()
        var queue=[Int]()
        for i in cells.indices {
            if i%1024==0 && cancelled() {return []}
            guard cells[i].score>0 else{continue}
            queue.removeAll(keepingCapacity:true)
            queue.append(i);cells[i].score=0
            var index=0,weight=0,centre=Pt.zero
            while index<queue.count {
                let q=queue[index],cell=cells[q]
                index+=1
                weight+=cell.weight;centre=centre+cell.point*Double(cell.weight)
                // One empty cell of padding surrounds the map.
                for d in neighbours where cells[q+d].score>0 {
                    cells[q+d].score=0
                    queue.append(q+d)
                }
            }
            centre=centre*(1/Double(weight))
            let best=queue.min{cells[$0].point.dist(centre)<cells[$1].point.dist(centre)} ?? i
            hits.append((weight,cells[best].point))
        }
        if cancelled(){return []}
        var result=[Pt]()
        for hit in hits.sorted(by:{$0.weight>$1.weight}) {
            if !result.contains(where:{$0.dist(hit.point)<3.5}) {result.append(hit.point)}
            if result.count==40 {break}
        }
        return result.sorted{$0.y==$1.y ? $0.x<$1.x : $0.y<$1.y}
    }
}

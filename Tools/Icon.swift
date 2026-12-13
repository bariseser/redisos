import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let dir = URL(fileURLWithPath:CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex:Int, _ alpha:Double = 1) -> CGColor {
    CGColor(red:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,alpha:alpha)
}
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let dim = size*scale
        let c = CGContext(data:nil,width:dim,height:dim,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x:Double(dim)/1024,y:Double(dim)/1024)
        let tile = CGPath(roundedRect:CGRect(x:92,y:92,width:840,height:840),cornerWidth:191,cornerHeight:191,transform:nil)
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-16),blur:25,color:color(0x310c16,0.34))
        c.setFillColor(color(0xdc1836)); c.addPath(tile); c.fillPath()
        c.restoreGState()
        c.addPath(tile); c.clip()
        func gradient(_ colors:[CGColor], _ start:CGPoint,_ end:CGPoint) {
            let g = CGGradient(colorsSpace:space,colors:colors as CFArray,locations:nil)!
            c.drawLinearGradient(g,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
        gradient([color(0xff855b),color(0xf42a41),color(0xa50d41)],CGPoint(x:285,y:935),CGPoint(x:720,y:96))
        c.addPath(tile); c.setStrokeColor(color(0xffffff,0.33)); c.setLineWidth(9); c.strokePath()
        for y in [347,500,653] {
            c.saveGState()
            c.translateBy(x:512,y:CGFloat(y))
            let path = CGMutablePath()
            path.move(to:CGPoint(x:-269,y:22))
            for (x,y) in [(0,147),(269,22),(269,-22),(0,-147),(-269,-22)] { path.addLine(to:CGPoint(x:x,y:y)) }
            path.closeSubpath()
            c.setShadow(offset:CGSize(width:0,height:-22),blur:28,color:color(0x71001c,0.48))
            c.addPath(path); c.setFillColor(color(0xffb2a5)); c.fillPath()
            c.setShadow(offset:.zero,blur:0,color:nil)
            c.addPath(path); c.clip()
            gradient([color(0xfff5e9),color(0xffc7b9),color(0xff8991)],CGPoint(x:-200,y:35),CGPoint(x:220,y:-80))
            c.move(to:CGPoint(x:-269,y:22));c.addLine(to:CGPoint(x:0,y:-103));c.addLine(to:CGPoint(x:269,y:22));c.addLine(to:CGPoint(x:0,y:147));c.closePath();c.clip()
            gradient([color(0xffffff),color(0xffdfcf)],CGPoint(x:0,y:130),CGPoint(x:0,y:-103))
            if y == 653 {
                c.translateBy(x:0,y:22);c.scaleBy(x:1,y:0.49)
                c.setStrokeColor(color(0xe02843));c.setLineWidth(32)
                c.strokeEllipse(in:CGRect(x:-95,y:-95,width:190,height:190))
                c.setFillColor(color(0xe02843));c.fillEllipse(in:CGRect(x:-35,y:-35,width:70,height:70))
            }
            c.restoreGState()
        }
        let path = dir.appendingPathComponent("icon_\(size)x\(size)"+(scale==2 ? "@2x" : "")+".png")
        let dst = CGImageDestinationCreateWithURL(path as CFURL,UTType.png.identifier as CFString,1,nil)!
        CGImageDestinationAddImage(dst,c.makeImage()!,nil)
        precondition(CGImageDestinationFinalize(dst))
    }
}

func chunk(_ id:String,_ data:Data) -> Data {
    var n = UInt32(data.count+8).bigEndian
    return Data(id.utf8)+withUnsafeBytes(of:&n) { Data($0) }+data
}
var images = Data()
for (index,id) in ["icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"].enumerated() {
    let size = [16,32,128,256,512][index/2]
    let filename = "icon_\(size)x\(size)" + (index%2 == 1 ? "@2x" : "") + ".png"
    images.append(chunk(id,try Data(contentsOf:dir.appendingPathComponent(filename))))
}
try chunk("icns",images).write(to:URL(fileURLWithPath:CommandLine.arguments[2]),options:.atomic)

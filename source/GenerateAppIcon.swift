#!/usr/bin/env swift
// Ausführen mit: swift GenerateAppIcon.swift  (im Projektverzeichnis)
// Erzeugt alle Icon-Größen mit exakten Pixelmaßen in Assets.xcassets/AppIcon.appiconset/

import AppKit
import CoreGraphics

func makeIcon(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        NSGraphicsContext.restoreGraphicsState(); return rep
    }
    let s = CGFloat(pixels)
    let rect = CGRect(x:0,y:0,width:s,height:s)

    // Hintergrund: blauer Verlauf
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: s*0.225, cornerHeight: s*0.225, transform: nil))
    ctx.clip()
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [NSColor(red:0.10,green:0.54,blue:1,alpha:1).cgColor,
                 NSColor(red:0.00,green:0.33,blue:0.83,alpha:1).cgColor] as CFArray, locations:[0,1])!
    ctx.drawLinearGradient(g, start:CGPoint(x:s/2,y:s), end:CGPoint(x:s/2,y:0), options:[])
    ctx.resetClip()

    // Weißes Schild
    let pad=s*0.13,sw=s-pad*2,sh=sw*1.12,sx=pad,sy=(s-sh)/2+s*0.03,cx=sx+sw/2
    let shield=CGMutablePath()
    shield.move(to:CGPoint(x:sx,y:sy+sh))
    shield.addLine(to:CGPoint(x:sx+sw,y:sy+sh))
    shield.addCurve(to:CGPoint(x:cx,y:sy),
                    control1:CGPoint(x:sx+sw,y:sy+sh*0.45),
                    control2:CGPoint(x:cx+sw*0.22,y:sy+sh*0.08))
    shield.addCurve(to:CGPoint(x:sx,y:sy+sh),
                    control1:CGPoint(x:cx-sw*0.22,y:sy+sh*0.08),
                    control2:CGPoint(x:sx,y:sy+sh*0.45))
    shield.closeSubpath()
    ctx.addPath(shield); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()

    // Blauer Pfeil nach unten
    let aw=sw*0.34,ah=sh*0.46,stemW=aw*0.42,ax=cx-aw/2,ay=sy+sh*0.26
    let arrow=CGMutablePath()
    arrow.addRect(CGRect(x:cx-stemW/2,y:ay+ah*0.46,width:stemW,height:ah*0.54))
    arrow.move(to:CGPoint(x:ax,y:ay+ah*0.46))
    arrow.addLine(to:CGPoint(x:ax+aw,y:ay+ah*0.46))
    arrow.addLine(to:CGPoint(x:cx,y:ay))
    arrow.closeSubpath()
    ctx.addPath(arrow)
    ctx.setFillColor(NSColor(red:0,green:0.33,blue:0.83,alpha:1).cgColor); ctx.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let cwd = FileManager.default.currentDirectoryPath
let assetDir = "\(cwd)/Assets.xcassets/AppIcon.appiconset"
let sizes: [(String,Int)] = [
    ("icon_16x16",16),("icon_16x16@2x",32),("icon_32x32",32),("icon_32x32@2x",64),
    ("icon_128x128",128),("icon_128x128@2x",256),("icon_256x256",256),("icon_256x256@2x",512),
    ("icon_512x512",512),("icon_512x512@2x",1024)
]
print("Generiere App-Icon in \(assetDir):")
for (name,px) in sizes {
    let rep = makeIcon(pixels: px)
    let path = "\(assetDir)/\(name).png"
    if let png = rep.representation(using:.png, properties:[:]) {
        try! png.write(to: URL(fileURLWithPath: path))
        print("  ✓ \(name).png — \(rep.pixelsWide)×\(rep.pixelsHigh)px")
    }
}
print("Fertig! In Xcode: Product → Clean Build Folder (⇧⌘K), dann neu bauen.")

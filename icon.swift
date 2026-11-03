// Gera o ícone do Baixaí (PNG 1024px): squircle com degradê suave e um único
// símbolo branco de traço grosso, no estilo dos ícones nativos do macOS.
// Uso: swift icon.swift saida.png

import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments[1]

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

/// Superelipse (cantos contínuos), como o contorno dos ícones da Apple.
func squircle(_ r: NSRect, exponent n: CGFloat = 5) -> NSBezierPath {
    let p = NSBezierPath()
    let a = r.width / 2, b = r.height / 2, cx = r.midX, cy = r.midY
    for i in 0...360 {
        let t = CGFloat(i) * .pi / 180
        let c = cos(t), s = sin(t)
        let x = cx + a * (c >= 0 ? 1 : -1) * pow(abs(c), 2 / n)
        let y = cy + b * (s >= 0 ? 1 : -1) * pow(abs(s), 2 / n)
        i == 0 ? p.move(to: NSPoint(x: x, y: y)) : p.line(to: NSPoint(x: x, y: y))
    }
    p.close()
    return p
}

// Grid padrão de ícones do macOS: forma de 824px centrada no canvas de 1024
let tile = squircle(NSRect(x: 100, y: 100, width: 824, height: 824))

// Sombra discreta sob a forma
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
shadow.set()
NSColor.black.setFill()
tile.fill()
NSGraphicsContext.restoreGraphicsState()

// Degradê vertical suave, mesma família de cor (rosa → violeta)
NSGradient(colors: [
    NSColor(srgbRed: 1.00, green: 0.42, blue: 0.55, alpha: 1),
    NSColor(srgbRed: 0.93, green: 0.27, blue: 0.56, alpha: 1),
    NSColor(srgbRed: 0.62, green: 0.25, blue: 0.93, alpha: 1),
], atLocations: [0, 0.45, 1], colorSpace: .sRGB)!.draw(in: tile, angle: -90)

// Brilho sutil no topo e borda interna clara, como nos ícones do sistema
NSGraphicsContext.saveGraphicsState()
tile.addClip()
NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
    .draw(in: NSRect(x: 100, y: 512, width: 824, height: 412), angle: -90)
NSGraphicsContext.restoreGraphicsState()
NSColor.white.withAlphaComponent(0.25).setStroke()
tile.lineWidth = 4
tile.stroke()

// Símbolo: seta para baixo sobre uma base (traço único, pontas arredondadas)
let glyphShadow = NSShadow()
glyphShadow.shadowColor = NSColor(srgbRed: 0.35, green: 0.05, blue: 0.45, alpha: 0.35)
glyphShadow.shadowOffset = NSSize(width: 0, height: -8)
glyphShadow.shadowBlurRadius = 18
NSGraphicsContext.saveGraphicsState()
glyphShadow.set()

let stroke: CGFloat = 78
let glyph = NSBezierPath()
glyph.lineWidth = stroke
glyph.lineCapStyle = .round
glyph.lineJoinStyle = .round
// haste
glyph.move(to: NSPoint(x: 512, y: 745))
glyph.line(to: NSPoint(x: 512, y: 410))
// ponta
glyph.move(to: NSPoint(x: 372, y: 545))
glyph.line(to: NSPoint(x: 512, y: 405))
glyph.line(to: NSPoint(x: 652, y: 545))
// base
glyph.move(to: NSPoint(x: 332, y: 280))
glyph.line(to: NSPoint(x: 692, y: 280))
NSColor.white.setStroke()
glyph.stroke()
NSGraphicsContext.restoreGraphicsState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))

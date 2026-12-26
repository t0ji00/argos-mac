import AppKit
import SwiftUI

/// El logo: un escudo con un ojo. Se dibuja con vectores en un lienzo de 1024 x 1024 con el origen arriba a la izquierda.
enum Logo {
    static let escudo: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 512, y: 226))
        p.addCurve(to: CGPoint(x: 760, y: 316), control1: CGPoint(x: 590, y: 286), control2: CGPoint(x: 676, y: 312))
        p.addLine(to: CGPoint(x: 760, y: 520))
        p.addCurve(to: CGPoint(x: 512, y: 822), control1: CGPoint(x: 760, y: 664), control2: CGPoint(x: 660, y: 762))
        p.addCurve(to: CGPoint(x: 264, y: 520), control1: CGPoint(x: 364, y: 762), control2: CGPoint(x: 264, y: 664))
        p.addLine(to: CGPoint(x: 264, y: 316))
        p.addCurve(to: CGPoint(x: 512, y: 226), control1: CGPoint(x: 348, y: 312), control2: CGPoint(x: 434, y: 286))
        p.closeSubpath()
        return p
    }()
    static let ojo: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 340, y: 512))
        p.addCurve(to: CGPoint(x: 512, y: 392), control1: CGPoint(x: 388, y: 430), control2: CGPoint(x: 446, y: 392))
        p.addCurve(to: CGPoint(x: 684, y: 512), control1: CGPoint(x: 578, y: 392), control2: CGPoint(x: 636, y: 430))
        p.addCurve(to: CGPoint(x: 512, y: 632), control1: CGPoint(x: 636, y: 594), control2: CGPoint(x: 578, y: 632))
        p.addCurve(to: CGPoint(x: 340, y: 512), control1: CGPoint(x: 446, y: 632), control2: CGPoint(x: 388, y: 594))
        p.closeSubpath()
        return p
    }()
    static func pupila(_ r: CGFloat = 74) -> CGPath { CGPath(ellipseIn: CGRect(x: 512 - r, y: 512 - r, width: 2 * r, height: 2 * r), transform: nil) }
    private static func color(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }

    /// `lado` en píxeles. En los tamaños más pequeños el ojo y la pupila crecen para que no se empasten.
    static func dibujar(_ c: CGContext, lado: CGFloat) {
        c.saveGState()
        c.translateBy(x: 0, y: lado); c.scaleBy(x: lado / 1024, y: -lado / 1024)
        c.saveGState()
        c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)); c.clip()
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0x17697A), color(0x0A2B3D)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
        c.restoreGState()
        let menor = lado <= 32
        func crecer(_ k: CGFloat, _ f: () -> Void) { c.saveGState(); c.translateBy(x: 512, y: 512); c.scaleBy(x: k, y: k); c.translateBy(x: -512, y: -512); f(); c.restoreGState() }
        crecer(menor ? 1.12 : 1) { c.addPath(escudo); c.setFillColor(color(0xF4F8F7)); c.fillPath() }
        crecer(menor ? 1.2 : 1) { c.addPath(ojo); c.setFillColor(color(0x0C3447)); c.fillPath() }
        c.addPath(pupila(lado <= 16 ? 96 : menor ? 88 : 74)); c.setFillColor(color(0x5FE0C5)); c.fillPath()
        c.restoreGState()
    }
    static func imagen(_ px: Int, _ f: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        f(c)
        return c.makeImage()
    }
    static func guardar(_ i: CGImage, _ u: URL) -> Bool { (NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]).map { (try? $0.write(to: u)) != nil }) ?? false }

    /// Los tamaños que pide iconutil. Uso: monitor --logo <carpeta.iconset>
    static func iconos(en u: URL) -> Bool {
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return [16, 32, 128, 256, 512].allSatisfy { n in [1, 2].allSatisfy { k in imagen(n * k) { dibujar($0, lado: CGFloat(n * k)) }.map { guardar($0, u.appendingPathComponent("icon_\(n)x\(n)\(k == 2 ? "@2x" : "").png")) } ?? false } }
    }

    /// Barra de menús: solo el escudo, con el ojo recortado. Con algo por revisar lleva un punto separado en la esquina.
    static func barra(_ c: CGContext, alto: CGFloat, aviso: Bool) {
        c.saveGState()
        c.translateBy(x: 0, y: alto); c.scaleBy(x: alto / 624, y: -alto / 624); c.translateBy(x: -232, y: -212)
        c.addPath(escudo); c.addPath(ojo); c.addPath(pupila(82)); c.setFillColor(.black); c.fillPath(using: .evenOdd)
        if aviso {
            let centro = CGPoint(x: 700, y: 330)
            func circulo(_ r: CGFloat) -> CGRect { CGRect(x: centro.x - r, y: centro.y - r, width: 2 * r, height: 2 * r) }
            c.setBlendMode(.clear); c.fillEllipse(in: circulo(142)); c.setBlendMode(.normal)
            c.fillEllipse(in: circulo(96))
        }
        c.restoreGState()
    }
    static func imagenDeBarra(aviso: Bool) -> NSImage {
        let alto: CGFloat = 18, i = NSImage(size: NSSize(width: alto * 584 / 624, height: alto), flipped: false) { _ in NSGraphicsContext.current.map { barra($0.cgContext, alto: alto, aviso: aviso) }; return true }
        i.isTemplate = true
        i.accessibilityDescription = aviso ? "Argos, hay algo por revisar" : "Argos"
        return i
    }
    static let deBarra = imagenDeBarra(aviso: false), deBarraConAviso = imagenDeBarra(aviso: true)
    static let grande: NSImage = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { _ in NSGraphicsContext.current.map { dibujar($0.cgContext, lado: 128) }; return true }
}

/// Muestra los tamaños sobre claro y oscuro, ampliados sin suavizar. Uso: monitor --muestra-logo <archivo.png>
func muestraDeLogo(_ u: URL) -> Bool {
    guard let c = CGContext(data: nil, width: 1500, height: 1000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    for (n, gris) in [(0, CGFloat(0.96)), (1, 0.13)] {
        let y = CGFloat(1 - n) * 500
        c.setFillColor(gray: gris, alpha: 1); c.fill(CGRect(x: 0, y: y, width: 1500, height: 500))
        c.interpolationQuality = .none
        for (x, px, ver) in [(20, 16, 224), (260, 32, 224), (500, 128, 256), (780, 1024, 400)] { if let i = Logo.imagen(px, { Logo.dibujar($0, lado: CGFloat(px)) }) { c.interpolationQuality = px == 1024 ? .high : .none; c.draw(i, in: CGRect(x: x, y: Int(y) + 230 - (ver > 260 ? 180 : 0), width: ver, height: ver)) } }
        for (k, av) in [false, true].enumerated() { for (j, px) in [18, 36].enumerated() {
            if let m = Logo.imagen(px, { Logo.barra($0, alto: CGFloat(px), aviso: av) }) {
                // Una imagen plantilla se pinta con el color del texto de la barra.
                let r = CGRect(x: 20 + (k * 2 + j) * 190, y: Int(y) + 20, width: 180, height: 180)
                c.interpolationQuality = .none
                c.saveGState(); c.beginTransparencyLayer(auxiliaryInfo: nil); c.draw(m, in: r); c.setBlendMode(.sourceIn); c.setFillColor(gray: n == 0 ? 0 : 1, alpha: 1); c.fill(r); c.endTransparencyLayer(); c.restoreGState()
            }
        } }
        for (k, px) in [16, 32, 18].enumerated() { if let i = Logo.imagen(px, { px == 18 ? Logo.barra($0, alto: 18, aviso: false) : Logo.dibujar($0, lado: CGFloat(px)) }) { c.draw(i, in: CGRect(x: 1220 + k * 60, y: Int(y) + 60, width: px, height: px)) } }
    }
    return c.makeImage().map { Logo.guardar($0, u) } ?? false
}

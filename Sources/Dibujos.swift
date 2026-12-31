// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

enum Dibujos {
    static var app: NSImage { Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) } ?? NSImage(named: NSImage.applicationIconName) ?? NSImage() }

    /// Cada uno en un tono para barra clara y otro para oscura, que se lean. Rojo grabando el Mac; ámbar con el micro del Kode, oscuro en barra clara y claro en barra oscura para que se lea.
    static func color(_ b: Barra) -> NSColor {
        let (clara, oscura) = b == .kode ? (0x8A5200, 0xFFB833) : (0xB3141F, 0xFF6961)
        return NSColor(name: nil) { a in
            let h = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? oscura : clara
            return NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
    }

    /// El de la barra. En reposo, una ola con su sol (apagada sin Kode o si le falta algo); grabando el Mac, un portátil con la ola;
    /// con el micro del Kode, el Kode; sin sonido del Mac, el portátil con una exclamación.
    static func barra(_ b: Barra) -> NSImage {
        let im = NSImage(size: NSSize(width: 22, height: 18), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let color = b == .listo || b == .espera || b == .sinKode ? NSColor.black.withAlphaComponent(b == .listo ? 1 : b == .espera ? 0.55 : 0.35) : Dibujos.color(b)
            c.setFillColor(color.cgColor); c.setStrokeColor(color.cgColor); c.setLineCap(.round); c.setLineJoin(.round)
            func ola(_ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat, _ alto: CGFloat) -> CGPath {
                let p = CGMutablePath(), w = (x1 - x0) / 2
                p.move(to: CGPoint(x: x0, y: y))
                for i in 0..<2 {
                    let x = x0 + CGFloat(i) * w
                    p.addCurve(to: CGPoint(x: x + w, y: y), control1: CGPoint(x: x + w / 3, y: y - alto), control2: CGPoint(x: x + w * 2 / 3, y: y + alto))
                }
                return p
            }
            func traza(_ p: CGPath, _ g: CGFloat) { c.setLineWidth(g); c.addPath(p); c.strokePath() }
            switch b {
            case .mac, .sinSonido:
                traza(CGPath(roundedRect: CGRect(x: 3.5, y: 2.5, width: 15, height: 11), cornerWidth: 2, cornerHeight: 2, transform: nil), 1.7)
                c.fill(CGRect(x: 1, y: 14.8, width: 20, height: 1.9))
                if b == .mac { traza(ola(6.5, 15.5, 8, 4.4), 1.8) }
                else { c.fill(CGRect(x: 10, y: 5, width: 2, height: 4)); c.fillEllipse(in: CGRect(x: 9.9, y: 10, width: 2.2, height: 2.2)) }
            case .kode:
                traza(CGPath(roundedRect: CGRect(x: 5.5, y: 1.2, width: 11, height: 15.6), cornerWidth: 3, cornerHeight: 3, transform: nil), 1.7)
                c.fill(CGRect(x: 8, y: 4, width: 6, height: 6))
                c.fillEllipse(in: CGRect(x: 9.3, y: 11.8, width: 3.4, height: 3.4))
            case .sinKode, .espera, .listo:
                c.fillEllipse(in: CGRect(x: 6.5, y: 1.5, width: 9, height: 9))
                // la ola recorta el sol, para que se lean los dos
                c.saveGState(); c.setBlendMode(.clear); traza(ola(2, 20, 11, 3.4), 4.6); c.restoreGState()
                c.setStrokeColor(color.cgColor)
                traza(ola(2, 20, 11, 3.4), 2); traza(ola(2, 20, 15.5, 3.4), 2)
            }
            return true
        }
        im.isTemplate = b == .listo || b == .espera || b == .sinKode
        return im
    }
}

/// Las vistas a PNG, sin enseñar ninguna ventana, para revisarlas.
@MainActor
enum Laminas {
    static func dibujar(en carpeta: String) -> Int32 {
        try? FileManager.default.createDirectory(atPath: carpeta, withIntermediateDirectories: true)
        let k1 = KodeUsb(puerto: "/dev/cu.usbmodem1", serie: "00:00:00:00:00:01"), k2 = KodeUsb(puerto: "/dev/cu.usbmodem2", serie: "E8:F6:0A:00:21:C4")
        func modelo(_ f: (Modelo) -> Void = { _ in }, _ g: (inout Estado) -> Void) -> Modelo {
            let m = Modelo(deVerdad: false)
            m.hecho = true; m.conMicro = true; m.micUid = nil; m.escuchar = true; m.copia = false; m.carpeta = nil; m.kode = nil; m.bajar = true; m.catalogar = true; m.hayAgente = true; m.biblioteca = "/nada/Minutes"; m.audioOk = true; m.nombreMic = "AirPods Pro"; m.micPermiso = .si
            var e = Estado(); e.kodes = [k1]; e.kode = .listo; e.conMicro = true
            g(&e); m.estado = e; f(m)
            return m
        }
        var v: [(String, AnyView)] = []
        func panel(_ n: String, _ m: Modelo) { v.append(("panel-" + n, AnyView(Panel(m: m)))) }
        panel("01-no-kode", modelo { $0.kodes = []; $0.kode = .ninguno })
        panel("02-ready", modelo { _ in })
        panel("03-recording", modelo { $0.grabando = .conMac; $0.ms = 754_000; $0.reunion = 0.72; $0.tu = 0.38 })
        panel("03b-recording-loud", modelo { $0.grabando = .conMac; $0.ms = 3_754_000; $0.reunion = 1; $0.tu = 1 })
        panel("03c-recording-quiet", modelo { $0.grabando = .conMac; $0.ms = 5_000; $0.reunion = 0; $0.tu = 0 })
        panel("04-kode-mic", modelo { $0.grabando = .conMicro; $0.ms = 95_000 })
        panel("05-unplugged", modelo { $0.kodes = []; $0.kode = .ninguno; $0.aviso = .desenchufadoSigue; $0.ms = 754_000 })
        panel("06-saved", modelo { $0.aviso = .guardada; $0.ms = 3_754_000 })
        panel("07-update", modelo { $0.kode = .viejo })
        panel("08-two-kodes", modelo { $0.kodes = [k1, k2]; $0.kode = .elegir })
        panel("09-tell-everyone", modelo({ $0.pideAviso = true }) { _ in })
        panel("10-silent-meeting", modelo { $0.grabando = .conMac; $0.ms = 21_000; $0.tu = 0.5; $0.reunionMuda = true })
        panel("11-card-full", modelo { $0.aviso = .tarjetaLlena; $0.ms = 5_754_000 })
        panel("12-not-set-up", modelo({ $0.hecho = false }) { _ in })
        panel("13-copying", modelo { $0.bajada = Bajada(hechas: 1, total: 3, parte: 0.4) })
        panel("14-naming", modelo { $0.catalogando = true })
        // voz a golpes: sílabas cortas y silencios, para mirar que las crestas salen redondas
        let golpes: (Double) -> SIMD2<Float> = { s in
            let n = Int((s * 30).rounded())        // en muestras enteras: el redondeo no mueve el borde de un golpe
            return SIMD2((n + 2) / 7 % 2 == 0 ? 0.75 : 0, (n + 9) / 14 % 2 == 0 ? 0.6 : 0)
        }
        for (n, ancho) in [("panel", CGFloat(300)), ("wide", 480)] { v.append(("scene-bursts-" + n, AnyView(Escena(mac: true, ms: 754_000, muestra: golpes).frame(width: ancho)))) }
        // lo mismo por el camino de la app: los golpes entran en una Historia 30 veces por segundo
        let historia = Historia()
        for n in 0...90 { historia.poner(Double(n) * Historia.dt + 0.001, golpes(Double(90 - n) * Historia.dt)) }
        v.append(("scene-bursts-live", AnyView(Escena(mac: true, ms: 754_000, ya: historia).frame(width: 300))))
        func bien(_ n: String, _ p: Int, _ m: Modelo) { v.append(("welcome-" + n, AnyView(Bienvenida(m: m, paso: p)))) }
        bien("1-kode", 0, modelo { $0.kode = .otraApp })
        bien("2-mic", 1, modelo({ $0.micPermiso = .sinPedir }) { _ in })
        bien("2-mic-denied", 1, modelo({ $0.micPermiso = .no }) { _ in })
        bien("3-audio", 2, modelo({ $0.audioOk = false }) { _ in })
        bien("3-audio-listening", 2, modelo({ $0.audioOk = false; $0.audio = .escuchando; $0.nivelPrueba = 0.6 }) { _ in })
        bien("3-audio-denied", 2, modelo({ $0.audioOk = false; $0.audio = .silencio }) { _ in })
        bien("4-done", 3, modelo { _ in })
        panel("18-sound-not-set-up", modelo({ $0.audioOk = false }) { _ in })
        panel("19-sound-listening", modelo({ $0.audioOk = false; $0.audio = .escuchando }) { _ in })
        panel("20-sound-silent", modelo({ $0.audioOk = false; $0.audio = .silencio }) { _ in })
        panel("21-mic-no-permission", modelo { $0.grabando = .conMicro; $0.ms = 41_000; $0.aviso = .faltaPermiso })
        panel("22-mic-capture-failed", modelo { $0.grabando = .conMicro; $0.ms = 41_000; $0.aviso = .sinAudio })
        panel("23-mac-no-sound", modelo { $0.grabando = .conMac; $0.ms = 21_000; $0.tu = 0.4; $0.reunionMuda = true; $0.sinSonido = true })
        panel("24-mic-off-ready", modelo({ $0.micPermiso = .sinPedir }) { _ in })
        panel("25-mic-off-recording", modelo({ $0.micPermiso = .no }) { $0.grabando = .conMac; $0.ms = 754_000; $0.reunion = 0.72; $0.conMicro = false })
        panel("26-mic-next-recording", modelo { $0.grabando = .conMac; $0.ms = 754_000; $0.reunion = 0.72; $0.conMicro = false })
        panel("27-kode-mic-not-set-up", modelo({ $0.hecho = false }) { $0.grabando = .conMicro; $0.ms = 41_000; $0.aviso = .faltaPermiso })
        panel("28-kode-mic-stopped", modelo { $0.grabando = .conMicro; $0.ms = 41_000; $0.aviso = .sigueEnKode })
        panel("29-kode-voice", modelo { $0.grabando = .conMac; $0.ms = 754_000; $0.reunion = 0.72; $0.conMicro = false; $0.vozKode = true })
        panel("30-kode-voice-ready", modelo({ $0.micPermiso = .no }) { $0.vozKode = true })
        panel("15-busy-and-recordings", modelo({ $0.biblioteca = carpeta; $0.recuerda = true }) { $0.grabando = .conMac; $0.ms = 61_000; $0.reunion = 0.4; $0.tu = 0.2 })
        panel("16-recordings", modelo({ $0.biblioteca = carpeta }) { $0.catalogando = true })
        panel("17-no-space", modelo { $0.sinSitio = true })
        v.append(("settings", AnyView(VistaAjustes(m: modelo({ $0.voces = true }) { _ in }))))
        v.append(("settings-not-tested", AnyView(VistaAjustes(m: modelo({ $0.voces = true; $0.audioOk = false }) { _ in }))))
        v.append(("settings-no-model", AnyView(VistaAjustes(m: modelo({ $0.voces = false }) { _ in }))))

        NSApplication.shared.setActivationPolicy(.prohibited)
        // la app es igual en claro y en oscuro: sus ventanas van siempre en claro, y aquí también
        do {
            for (n, vista) in v {
                let h = NSHostingView(rootView: vista)
                h.appearance = NSAppearance(named: .aqua)
                let w = NSWindow(contentRect: NSRect(origin: .zero, size: h.fittingSize), styleMask: [.borderless], backing: .buffered, defer: true)   // nunca se ordena
                w.appearance = h.appearance
                w.contentView = h
                h.frame = NSRect(origin: .zero, size: h.fittingSize)
                h.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(h.bounds.width * 2), pixelsHigh: Int(h.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
                r.size = h.bounds.size
                h.cacheDisplay(in: h.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(carpeta)/\(n).png"))
            }
        }
        // la barra de menús, en clara y en oscura, con su texto
        let estados: [(String, Barra, Int)] = [("none", .sinKode, 0), ("waiting", .espera, 0), ("ready", .listo, 0), ("mac", .mac, 754_000), ("kode-mic", .kode, 754_000), ("no-sound", .sinSonido, 21_000)]
        for (tema, ap, fondo, tinta) in [("light", NSAppearance.Name.aqua, NSColor(white: 0.93, alpha: 1), NSColor.black), ("dark", .darkAqua, NSColor(white: 0.14, alpha: 1), NSColor.white)] {
            for (n, b, ms) in estados {
                guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 760, pixelsHigh: 96, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
                r.size = NSSize(width: 190, height: 24)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
                NSAppearance(named: ap)?.performAsCurrentDrawingAppearance {
                    fondo.setFill(); NSRect(x: 0, y: 0, width: 190, height: 24).fill()
                    var icono = Dibujos.barra(b)
                    if icono.isTemplate {        // lo que hace la barra con una plantilla: pintarla del color del texto
                        let base = icono
                        icono = NSImage(size: base.size, flipped: false) { q in base.draw(in: q); tinta.set(); q.fill(using: .sourceAtop); return true }
                    }
                    icono.draw(in: NSRect(x: 8, y: 3, width: 22, height: 18))
                    (b.titulo(ms) as NSString).draw(at: NSPoint(x: 34, y: 4), withAttributes: [.foregroundColor: Dibujos.color(b), .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)])
                }
                NSGraphicsContext.restoreGraphicsState()
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(carpeta)/bar-\(n)-\(tema).png"))
            }
        }
        print("\(v.count + 12) images in \(carpeta)")
        return 0
    }
}

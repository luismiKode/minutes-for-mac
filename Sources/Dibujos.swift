// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

enum Dibujos {
    static var app: NSImage { Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) } ?? NSImage(named: NSImage.applicationIconName) ?? NSImage() }

    enum Barra { case sinKode, espera, listo, grabando }

    /// El de la barra: línea plana sin Kode, pulso apagado si le falta algo, pulso si está listo, pulso rojo si graba.
    static func barra(_ b: Barra) -> NSImage {
        let im = NSImage(size: NSSize(width: 22, height: 18), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.addPath(Pulso(plano: b == .sinKode).path(in: r).cgPath)
            c.setLineWidth(1.9); c.setLineCap(.round); c.setLineJoin(.round)
            c.setStrokeColor(b == .grabando ? NSColor.systemRed.cgColor : NSColor.black.withAlphaComponent(b == .listo ? 1 : 0.45).cgColor)
            c.strokePath()
            return true
        }
        im.isTemplate = b != .grabando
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
            m.hecho = true; m.conMicro = true; m.micUid = nil; m.escuchar = true; m.copia = false; m.carpeta = nil; m.kode = nil; m.bajar = true; m.catalogar = true; m.hayAgente = true; m.biblioteca = "/nada/Minutes"; m.audioOk = false; m.nombreMic = "AirPods Pro"; m.micPermiso = .si
            var e = Estado(); e.kodes = [k1]; e.kode = .listo
            g(&e); m.estado = e; f(m)
            return m
        }
        var v: [(String, AnyView)] = []
        func panel(_ n: String, _ m: Modelo) { v.append(("panel-" + n, AnyView(Panel(m: m)))) }
        panel("01-no-kode", modelo { $0.kodes = []; $0.kode = .ninguno })
        panel("02-ready", modelo { _ in })
        panel("03-recording", modelo { $0.grabando = .conMac; $0.ms = 754_000; $0.reunion = 0.72; $0.tu = 0.38 })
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
        func bien(_ n: String, _ p: Int, _ m: Modelo) { v.append(("welcome-" + n, AnyView(Bienvenida(m: m, paso: p)))) }
        bien("1-kode", 0, modelo { $0.kode = .otraApp })
        bien("2-mic", 1, modelo({ $0.micPermiso = .sinPedir }) { _ in })
        bien("2-mic-denied", 1, modelo({ $0.micPermiso = .no }) { _ in })
        bien("3-audio", 2, modelo { _ in })
        bien("3-audio-listening", 2, modelo({ $0.audio = .escuchando; $0.nivelPrueba = 0.6 }) { _ in })
        bien("3-audio-denied", 2, modelo({ $0.audio = .silencio }) { _ in })
        bien("4-done", 3, modelo { _ in })
        v.append(("settings", AnyView(VistaAjustes(m: modelo { _ in }))))

        NSApplication.shared.setActivationPolicy(.prohibited)
        for (tema, ap) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (n, vista) in v {
                let h = NSHostingView(rootView: AnyView(vista.background(Color(nsColor: .windowBackgroundColor))))
                h.appearance = NSAppearance(named: ap)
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
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(carpeta)/\(n)-\(tema).png"))
            }
        }
        for (n, b) in [("none", Dibujos.Barra.sinKode), ("waiting", .espera), ("ready", .listo), ("recording", .grabando)] {
            let im = Dibujos.barra(b)
            guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 176, pixelsHigh: 144, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 1 }
            r.size = NSSize(width: 22, height: 18)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 22, height: 18).fill()
            im.draw(in: NSRect(x: 0, y: 0, width: 22, height: 18))
            NSGraphicsContext.restoreGraphicsState()
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(carpeta)/bar-\(n).png"))
        }
        print("\(v.count * 2 + 4) images in \(carpeta)")
        return 0
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
//
// La línea de comandos, para las pruebas. No arranca la app ni pide permisos:
//   "Minutes for Mac" --cli devices                                  los Kode, y la salida de audio (solo la mira)
//   "Minutes for Mac" --cli run --port <tty> [--meeting m.wav] [--mic y.wav] [--flat] [--adpcm] [--wait-call | --switch] [--seconds N] [--sleep N] [--copy c.wav] [-v]
//       (y los auriculares, con la Captura de verdad y los WAV en el sitio de las tarjetas: --headphones yes | no | 0:yes,4:no,8:yes,
//        a los segundos de grabación; con --mic-uid U hay un micro elegido a mano)
//   "Minutes for Mac" --cli output <transporte> <fuente|-> <terminales|-> <uid> <uids con entrada|->    ¿es eso unos auriculares?
//   "Minutes for Mac" --cli voice <quiere micro> <micUid|-> <el Kode sabe> <auriculares>               ¿pone tu voz el Kode?
//       (y para los fallos: --no-mic-permission --not-allowed --no-capture --fail-capture N --slow-capture ms --no-listen --playing)
//   "Minutes for Mac" --cli mix --meeting m.wav --mic y.wav --copy c.wav [--flat]
//   "Minutes for Mac" --cli render <carpeta>
//   "Minutes for Mac" --cli sync --to <carpeta> [--port <tty>] [--agent] [--seconds N] [-v]
//   "Minutes for Mac" --cli page <carpeta>
//   "Minutes for Mac" --cli catalogue <carpeta> [--no-agent] [--window S]   una pasada: transcribe, cataloga y escribe el Markdown
// `run` sin WAV graba de verdad (y ahí macOS sí pregunta).

import AppKit
import Foundation

private var parada = false

enum Ordenes {
    static func correr(_ args: [String]) -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        var a = args
        let verbo = a.isEmpty ? "" : a.removeFirst()
        func valor(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        let plano = a.contains("--flat")
        let reunion = valor("--meeting").map { FuenteWav.leer($0) }, mic = valor("--mic").map { FuenteWav.leer($0) }
        if (reunion.map { $0 == nil } ?? false) || (mic.map { $0 == nil } ?? false) { print("cannot read the WAV"); return 2 }

        func mezclador(_ conMicro: Bool = true) -> (Mezclador, () -> Bool, () -> Void) {
            let pr = reunion != nil ? Pista(margen: 45_000) : nil, pm = mic != nil && conMicro ? Pista(margen: 45_000) : nil
            let m = Mezclador(reunion: pr, micro: pm, plano: plano)
            var f = [FuenteWav](); let t0 = ahoraUs()
            if let r = reunion, let r { f.append(FuenteWav(r.x, hz: r.hz, t0: t0, a: pr!)) }
            if let r = mic, let r, let pm { f.append(FuenteWav(r.x, hz: r.hz, t0: t0, a: pm)) }
            return (m, { f.allSatisfy { $0.acabada } }, { f.forEach { $0.parar() } })
        }
        func copia() -> CopiaWav? { valor("--copy").flatMap { CopiaWav(url: URL(fileURLWithPath: $0)) } }

        switch verbo {
        case "devices":
            let k = kodesEnchufados()
            if k.isEmpty { print("no Kode connected") }
            for d in k { print("\(d.puerto)  \(d.serie)") }
            if let s = Dispositivos.salida() {
                func t(_ n: UInt32) -> String { String(bytes: [24, 16, 8, 0].map { UInt8(n >> UInt32($0) & 255) }, encoding: .ascii).flatMap { $0.allSatisfy { $0.isLetter || $0 == " " } ? $0 : nil } ?? String(n) }
                print("output: transport \(t(s.transporte)), source \(s.fuente.map(t) ?? "-"), terminals \(s.terminales.map(t).joined(separator: ",")), headphones \(sonAuriculares(s) ? "yes" : "no")")
            }
            return 0
        case "output":
            guard a.count == 5 else { return 64 }
            func n(_ x: String) -> UInt32? { UInt32(x) ?? (x.utf8.count == 4 ? x.utf8.reduce(0) { $0 << 8 | UInt32($1) } : nil) }
            let l = { (x: String) -> [String] in x == "-" ? [] : x.components(separatedBy: ",") }
            guard let t = n(a[0]) else { return 64 }
            print(sonAuriculares(Salida(transporte: t, fuente: n(a[1]), terminales: l(a[2]).compactMap(n), uid: a[3], conEntrada: l(a[4]))) ? "yes" : "no")
            return 0
        case "voice":
            guard a.count == 4 else { return 64 }
            print(vozDelKode(quiereMicro: a[0] == "yes", micUid: a[1] == "-" ? nil : a[1], kodeSabe: a[2] == "yes", auriculares: a[3] == "yes") ? "yes" : "no")
            return 0
        case "render":
            return MainActor.assumeIsolated { Laminas.dibujar(en: a.first ?? ".") }
        case "page":
            guard let b = a.first.flatMap({ Biblioteca(URL(fileURLWithPath: $0)) }) else { return 64 }
            Pagina.escribir(b); return 0
        case "catalogue":
            guard let d = a.first, FileManager.default.fileExists(atPath: d), let b = Biblioteca(URL(fileURLWithPath: d)) else { print("usage: --cli catalogue <folder> [--no-agent] [--window seconds]"); return 64 }
            let h = a.contains("--no-agent") ? nil : Herramientas.buscar()
            if h == nil && !a.contains("--no-agent") { print("missing claude, or a way to transcribe (the speakers model, or whisper-cli and a ggml model): only writing the pages") }
            let c = Catalogo(); c.registro = { print($0) }
            if let v = valor("--window").flatMap({ Int($0) }) { c.ventana = v }        // para probar el emparejado de voces
            c.mirar(b, h)
            while c.ocupado { usleep(50_000) }
            let faltan = b.todas().filter { b.entera($0.0, $0.1) && b.notas($0.0, $0.1) == nil }.count
            if faltan > 0 { print("\(faltan) not catalogued") }
            return h != nil && faltan == 0 || a.contains("--no-agent") ? 0 : 1
        case "sync":
            guard let d = valor("--to") else { return 64 }
            let motor = Motor(), t0 = Date(), seg = Double(valor("--seconds") ?? "") ?? 1e9
            motor.puertoFijo = valor("--port"); motor.eco = a.contains("-v"); motor.registro = { print(String(format: "%6.2f ", Date().timeIntervalSince(t0)) + $0) }
            motor.poner(Ajustes(escuchar: a.contains("--listen"), biblioteca: URL(fileURLWithPath: d), catalogar: a.contains("--agent"), permitido: a.contains("--listen")))
            if reunion != nil || mic != nil { motor.fuentes = { mezclador($0.conMicro) } }
            var ult = Estado(); let l = NSLock()
            motor.alCambiar = { e in l.lock(); defer { l.unlock() }
                if e.kode != ult.kode { print("kode: \(e.kode)") }
                if e.grabando != ult.grabando { print("recording: \(e.grabando)") }
                ult = e }
            signal(SIGINT) { _ in parada = true }; signal(SIGTERM) { _ in parada = true }
            motor.empezar()
            var quieta = 0
            while !parada && Date().timeIntervalSince(t0) < seg { usleep(50_000); quieta = motor.copiaAcabada && !a.contains("--stay") ? quieta + 1 : 0; if quieta > 10 { break } }
            let s = DispatchSemaphore(value: 0)
            motor.pedir(.adios(s)); _ = s.wait(timeout: .now() + 3)
            return quieta > 10 ? 0 : 3
        case "mix":
            let (m, acabada, cerrar) = mezclador()
            guard let c = copia() else { return 64 }
            while !acabada() { c.escribir(m.sacar()); usleep(5000) }
            cerrar(); c.cerrar()
            print(String(format: "echo path %.1f dB, suppressor %@", m.acoplo, m.quitaEco ? "on" : "off"))
            return 0
        case "run":
            let motor = Motor()
            motor.puertoFijo = valor("--port")
            motor.soloAdpcm = a.contains("--adpcm")
            motor.eco = a.contains("-v")
            motor.registro = { print($0) }
            motor.carpetaCopia = copia
            // una captura que falla las primeras N veces, o que la primera tarda en arrancar
            var fallan = Int(valor("--fail-capture") ?? "") ?? 0, tarda = Double(valor("--slow-capture") ?? "") ?? 0
            if reunion != nil || mic != nil {
                motor.fuentes = {
                    if fallan > 0 { fallan -= 1; return nil }
                    if tarda > 0 { usleep(useconds_t(tarda * 1000)); tarda = 0 }
                    return mezclador($0.conMicro)
                }
            }
            // para probar los avisos: sin poder capturar, sin la bienvenida, sin permiso de micro, con el botón azul sin usar el Mac y con «algo sonando»
            if a.contains("--no-capture") { motor.fuentes = { _ in nil } }
            motor.sonando = { a.contains("--playing") }
            // los auriculares: nunca los de este Mac, que las pruebas no dependan de lo que tenga puesto
            var t0Auri: Date?; let la = NSLock()
            let cuando: [(Double, Bool)] = (valor("--headphones") ?? "no").components(separatedBy: ",").map {
                let p = $0.components(separatedBy: ":"); return p.count == 2 ? (Double(p[0]) ?? 0, p[1] == "yes") : (0, p[0] == "yes")
            }
            motor.auriculares = {
                la.lock(); defer { la.unlock() }
                let s = t0Auri.map { Date().timeIntervalSince($0) } ?? 0
                return cuando.last { $0.0 <= s }?.1 ?? false
            }
            if valor("--headphones") != nil, let r = reunion, let r {
                motor.fuentes = nil
                motor.falsas = (mac: { MacDeWav(r.x, hz: r.hz, $0) },
                                mic: { MicDeWav(mic.flatMap { $0 }?.x ?? [], hz: mic.flatMap { $0 }?.hz ?? 16000, $0) })
            }
            let elegido = a.contains("--no-listen")
            let permisos = Ajustes.permisos(hecho: !a.contains("--not-allowed"), quiereMicro: true, micro: a.contains("--no-mic-permission") ? .sinPedir : .si)
            motor.poner(Ajustes(conMicro: permisos.conMicro, microUid: valor("--mic-uid"), escuchar: !elegido, permitido: permisos.permitido))
            var vigia = Vigia(), barra = Barra.sinKode
            var ult = Estado(), empezo = false, acabo = false
            let l = NSLock()
            motor.alCambiar = { e in
                l.lock(); defer { l.unlock() }
                if e.kode != ult.kode { print("kode: \(e.kode)") }
                if e.grabando != ult.grabando { print("recording: \(e.grabando) at \(e.ms) ms") }
                if e.vozKode != ult.vozKode { print("kode voice: \(e.vozKode ? "yes" : "no") at \(e.ms) ms") }
                if let v = e.aviso, v != ult.aviso { print("notice: \(v)") }
                let q = Barra.de(e)
                if q != barra { barra = q; print("bar: \(q.titulo(e.ms))") }
                if let x = vigia.mira(e, elegido: elegido) { print("alert: \(x.clase.rawValue): \(x.detalle)") }
                if e.grabando == .conMac && !empezo { empezo = true; la.lock(); t0Auri = Date(); la.unlock() }
                if empezo && (e.grabando == .no || e.grabando == .conMicro) { acabo = true }
                if e.aviso != nil && !empezo && e.grabando == .no { acabo = true }
                ult = e
            }
            signal(SIGINT) { _ in parada = true }; signal(SIGTERM) { _ in parada = true }
            motor.empezar()
            let t0 = Date(), seg = Double(valor("--seconds") ?? "") ?? 1e9
            if !a.contains("--wait-call") { motor.pedir(a.contains("--switch") ? .cambiar : .grabar) }
            let sueno = Double(valor("--sleep") ?? "") ?? 1e9           // como si el Mac se durmiera
            var pedida = false, dormida = false, tFin: Date?
            while true {
                usleep(20_000)
                l.lock(); let fin = acabo; l.unlock()
                if fin && tFin == nil { tFin = Date() }
                if let t = tFin, Date().timeIntervalSince(t) > 0.6 { break }
                if !dormida && Date().timeIntervalSince(t0) > sueno { dormida = true; motor.pedir(.irse(DispatchSemaphore(value: 0))) }
                if !pedida && (parada || Date().timeIntervalSince(t0) > seg) { pedida = true; motor.pedir(.parar); if !empezo { break } }
            }
            let s = DispatchSemaphore(value: 0)
            motor.pedir(.adios(s)); _ = s.wait(timeout: .now() + 3)
            let m = motor.medidas
            print(String(format: "%@: %d units, %.1f KB/s on the cable, longest queue %d ms, most in flight %d bytes, echo path %.1f dB",
                         m.formato, m.tramas, Double(m.bytes) / 1024 / max(m.segundos, 0.001), m.colaMax, m.enVueloMax, m.acoplo))
            return empezo ? 0 : 3
        default:
            print("usage: --cli devices | run --port P [--meeting W] [--mic W] [--flat] [--adpcm] [--wait-call] [--seconds N] [--copy W] [-v] | mix | render DIR | catalogue DIR [--no-agent]")
            return 64
        }
    }
}

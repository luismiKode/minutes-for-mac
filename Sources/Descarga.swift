// SPDX-License-Identifier: GPL-3.0-or-later
//
// Traer las grabaciones que faltan. Va en el hilo del motor, a ratos cortos: entre rato y rato se atiende al Kode y a la persona.
//   - con Minutes abierta (main/saca.h): trozos de 64 KB con CRC por línea, desde donde se quedó;
//   - con el Kode en su menú: el file_get de kodeOS, que da el fichero entero. Lo que ya estaba se salta al llegar.
// Desenchufar en cualquier punto deja, como mucho, un .part que se sigue la próxima vez.

import Foundation

struct Bajada: Equatable { var hechas = 0, total = 0, parte = 0.0 }

final class Descarga {
    private enum Fase { case nada, lista, fichas, audio, nombres }
    private var fase = Fase.nada
    private var hay = [String: Int](), ids = [String]()
    private var cola = [(Ficha, String)](), aqui = [String: Ficha](), nombres = [(Ficha, String)]()
    private var espera = Date.distantPast, fallos = 0, sinOrdenes = false
    private(set) var avance: Bajada?
    private(set) var bytes = 0
    var registro: (String) -> Void = { _ in }
    /// Una grabación acaba de quedar entera en el Mac.
    var alAcabar: () -> Void = {}

    func revisar() { if fase == .nada { fase = .lista }; espera = .distantPast }
    /// El cable se fue, o hay otra app en el Kode: se empieza de nuevo cuando vuelva.
    func olvidar() { fase = .nada; cola = []; hay = [:]; aqui = [:]; avance = nil; sinOrdenes = false; fallos = 0 }
    var ociosa: Bool { fase == .nada }

    /// Un rato. `seguir` dice si aún se puede: nadie ha pulsado nada y el Kode no ha dicho nada.
    func paso(_ p: Puerto, menu: Bool, _ b: Biblioteca, _ seguir: () -> Bool) {
        guard fase != .nada, !sinOrdenes, Date() >= espera else { return }
        func falla(_ s: Double) { fallos += 1; espera = Date().addingTimeInterval(fallos > 5 ? 60 : s); registro("copia: espera (\(fase))") }
        switch fase {
        case .nada: break
        case .lista:
            guard let h = menu ? indice(p, seguir) : lista(p) else { return falla(2) }
            hay = h; aqui = [:]; cola = []; fallos = 0
            ids = h.keys.filter { $0.lowercased().hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted(by: >)
            registro("copia: \(ids.count) grabaciones en el Kode")
            fase = .fichas
        case .fichas:
            while let id = ids.first, seguir() {
                let n = id + ".json"
                guard let d = menu ? entero(p, n, seguir) : corto(p, n, hay[n] ?? 0) else {
                    if !p.vivo || !seguir() { return }
                    fallos += 1; if fallos > 3 { fallos = 0; ids.removeFirst() }        // una ficha ilegible no para a las demás
                    espera = Date().addingTimeInterval(1); return
                }
                ids.removeFirst(); fallos = 0
                guard let f = Ficha(d), f.id == id, f.cerrada, let c = b.recibir(f) else { continue }
                aqui[f.clave] = f
                let faltan = f.tramos.filter { !FileManager.default.fileExists(atPath: c.appendingPathComponent($0).path) }
                cola += faltan.map { (f, $0) }
                if faltan.isEmpty && !f.tramos.isEmpty { b.acabada(f) }
            }
            if ids.isEmpty { fase = .audio; avance = cola.isEmpty ? nil : Bajada(hechas: 0, total: Set(cola.map { $0.0.clave }).count) }
        case .audio:
            guard let (f, n) = cola.first else {
                fase = .nombres; avance = nil
                let m = b.porMandar(); nombres = m.compactMap { k, v in aqui[k].map { ($0, v) } }
                alAcabar()
                return
            }
            guard let c = b.carpeta(f) else { cola.removeFirst(); return }
            switch tramo(p, n, c, menu, seguir) {
            case .entero:
                fallos = 0; cola.removeFirst()
                registro("copia: \(n)")
                if !cola.contains(where: { $0.0.clave == f.clave }) { b.acabada(f); avance?.hechas += 1; alAcabar() }
                avance?.parte = 0
            case .sigue: fallos = 0
            case .falta: cola.removeFirst()                  // la ficha lo nombra y la tarjeta no lo tiene
            case .fallo: if p.vivo && seguir() { falla(2) }
            }
        case .nombres:
            guard !menu else { fase = .nada; return }        // kodeOS no sabe de nombres: cuando se abra Minutes
            guard let (f, t) = nombres.first else { fase = .nada; return }
            switch mandar(p, f.id, t) {
            case true?: b.mandado(f.clave); nombres.removeFirst(); fallos = 0; registro("nombre: \(f.id) \(t)")
            case false?: nombres.removeFirst()
            case nil: if !p.vivo || !seguir() { return }; fallos += 1; if fallos > 3 { fallos = 0; nombres.removeFirst() }; espera = Date().addingTimeInterval(2)
            }
        }
    }

    /// El agente ha puesto nombres con el Kode delante.
    func hayNombres(_ b: Biblioteca) {
        guard fase == .nada, !aqui.isEmpty else { return }
        nombres = b.porMandar().compactMap { k, v in aqui[k].map { ($0, v) } }
        if !nombres.isEmpty { fase = .nombres }
    }

    // MARK: Con Minutes abierta

    /// Los avisos que son nuestros; los demás se dejan donde estaban para el motor.
    private func mios(_ p: Puerto, _ que: Set<Substring>) -> [[Substring]] {
        var out = [[Substring]](), otros = [String]()
        for a in p.avisos { let t = a.split(separator: " "); if let c = t.first, que.contains(c) { out.append(t) } else { otros.append(a) } }
        p.avisos = otros
        return out
    }
    private func pide(_ p: Puerto, _ s: String) -> Bool {
        switch p.orden(s) {
        case .ok: return true
        case .err(let c, let m): if c != 5 && m == "name" { sinOrdenes = true; registro("copia: este Minutes no sabe") }; return false
        case .nada: return false
        }
    }
    private func lista(_ p: Puerto) -> [String: Int]? {
        _ = mios(p, ["f", "fend", "d", "dend"])
        guard pide(p, "function name=\"mx_list\"") else { return nil }
        var h = [String: Int](), t0 = Date()
        while p.vivo && Date().timeIntervalSince(t0) < 3 {
            for t in mios(p, ["f", "fend"]) {
                t0 = Date()
                if t[0] == "f", t.count == 3, let n = Int(t[2]) { h[String(t[1])] = n }
                if t[0] == "fend" { return t.count == 2 && Int(t[1]) == h.count ? h : nil }
            }
            p.leer(20)
        }
        return nil
    }
    /// Hasta 64 KB desde `desde`. Lo que llega roto o fuera de sitio se tira y se pide otra vez.
    private func trozo(_ p: Puerto, _ n: String, _ desde: Int) -> [UInt8]? {
        _ = mios(p, ["d", "dend"])
        guard pide(p, "function name=\"mx_get\" arg=\"\(n) \(desde)\"") else { return nil }
        var b = [UInt8](), t0 = Date()
        b.reserveCapacity(65536)
        while p.vivo && Date().timeIntervalSince(t0) < 2 {
            for t in mios(p, ["d", "dend"]) {
                t0 = Date()
                if t[0] == "dend" { bytes += b.count; return b }
                if t.count == 4, Int(t[1], radix: 16) == desde + b.count, let d = Data(base64Encoded: String(t[3])), Trama.crc([UInt8](d)[...]) == UInt16(t[2], radix: 16) { b += d }
            }
            p.leer(10)
        }
        bytes += b.count
        return b.isEmpty ? nil : b
    }
    private func corto(_ p: Puerto, _ n: String, _ tam: Int) -> Data? {
        var d = [UInt8]()
        while d.count < tam { guard let t = trozo(p, n, d.count), !t.isEmpty else { return nil }; d += t }
        return Data(d)
    }
    private func mandar(_ p: Puerto, _ id: String, _ t: String) -> Bool? {
        _ = mios(p, ["named"])
        guard pide(p, "function name=\"mx_name\" arg=\"\(id) \(t)\"") else { return nil }
        let t0 = Date()
        while p.vivo && Date().timeIntervalSince(t0) < 5 {
            for a in mios(p, ["named"]) where a.count == 3 && a[1] == id { return a[2] != "fail" }
            p.leer(20)
        }
        return nil
    }

    // MARK: Un tramo

    private enum Fin { case entero, sigue, falta, fallo }

    private func tramo(_ p: Puerto, _ n: String, _ c: URL, _ menu: Bool, _ seguir: () -> Bool) -> Fin {
        let parte = c.appendingPathComponent(n + ".part"), fm = FileManager.default
        if !fm.fileExists(atPath: parte.path) { fm.createFile(atPath: parte.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: parte), let fin = try? h.seekToEnd() else { return .fallo }
        defer { try? h.close() }
        var va = Int(fin), tam = hay[n] ?? 0
        if menu {
            let desde = va
            var visto = 0
            let r = fichero(p, n, seguir) { d, total in
                tam = total
                if visto + d.count > desde {
                    let nuevo = d.dropFirst(max(0, desde - visto))
                    guard (try? h.write(contentsOf: nuevo)) != nil else { return false }
                    va += nuevo.count
                }
                visto += d.count
                self.avance?.parte = total > 0 ? Double(visto) / Double(total) : 0
                return true
            }
            if r == false { return .falta }
            if r == nil { return .fallo }
        } else {
            if tam == 0 { return .falta }
            while va < tam {
                guard seguir() else { return .sigue }
                guard let t = trozo(p, n, va), !t.isEmpty else { return .fallo }
                guard (try? h.write(contentsOf: t)) != nil else { return .fallo }     // sin sitio en el Mac
                va += t.count
                avance?.parte = Double(va) / Double(tam)
            }
        }
        try? h.synchronize()
        guard va == tam, let cab = try? FileHandle(forReadingFrom: parte).read(upToCount: 4), cab == Data("RIFF".utf8) else {
            try? h.truncate(atOffset: 0)                // no es lo que dice ser: otra vez desde cero
            return .fallo
        }
        return (try? fm.moveItem(at: parte, to: c.appendingPathComponent(n))) != nil ? .entero : .fallo
    }

    // MARK: En el menú de kodeOS

    /// true: entero; false: no está; nil: a medias.
    private func fichero(_ p: Puerto, _ n: String, _ seguir: () -> Bool, _ da: ([UInt8], Int) -> Bool) -> Bool? {
        _ = p.tomar()
        guard !p.sobra else { return nil }
        p.escribir(Array("file_get name=\"minutes/\(n)\"\n".utf8))
        var tam = -1, van = 0, t0 = Date()
        while p.vivo && Date().timeIntervalSince(t0) < 4 {
            p.leer(20)
            for s in p.tomar() {
                t0 = Date()
                if s.hasPrefix(">|d=") {
                    guard tam >= 0, let d = Data(base64Encoded: String(s.dropFirst(4))) else { p.sobra = true; return nil }
                    van += d.count; bytes += d.count
                    if !da([UInt8](d), tam) { p.sobra = true; return nil }
                } else if s.hasPrefix(">|file ") {
                    tam = s.components(separatedBy: " size=").last.flatMap { Int($0.prefix { $0.isNumber }) } ?? -1
                } else if s.hasPrefix(">ok") { return van == tam ? true : nil }
                else if s.hasPrefix(">err") { return tam < 0 && !s.contains("busy") ? false : nil }
            }
            if !seguir() { p.sobra = true; return nil }
        }
        p.sobra = p.vivo
        return nil
    }
    private func entero(_ p: Puerto, _ n: String, _ seguir: () -> Bool) -> Data? {
        var o = [UInt8]()
        return fichero(p, n, seguir) { d, _ in o += d; return o.count < 200_000 } == true ? Data(o) : nil
    }
    /// El `ls` de kodeOS se corta en 24 ficheros sin decirlo; Minutes deja la lista entera en index.txt.
    private func indice(_ p: Puerto, _ seguir: () -> Bool) -> [String: Int]? {
        guard let d = entero(p, "index.txt", seguir) else { return p.vivo && !p.sobra ? [:] : nil }
        let l = String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
        guard let c = l.first, c.hasPrefix("minutes-index 1"), let f = l.last, f == "end \(l.count - 2)" else { return nil }
        return Dictionary(l[1..<(l.count - 1)].map { ($0, 0) }, uniquingKeysWith: { a, _ in a })
    }
}

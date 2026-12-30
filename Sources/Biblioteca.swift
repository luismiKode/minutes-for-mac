// SPDX-License-Identifier: GPL-3.0-or-later
//
// La carpeta de las grabaciones en el Mac: una por grabación, «2026-12-21 1530 Nombre», con su ficha y sus WAV tal como están en
// la tarjeta. Al lado, si hay agente: <id>.txt (lo que se dice) y <id>.notes.json (nombre, resumen, etiquetas).
//
// Un WAV a medias se llama <fichero>.part y se sigue por donde iba. Uno entero no se vuelve a escribir nunca, y aquí no se borra
// nada: lo que se borra en el Kode se queda en el Mac, y lo que la persona borra del Mac no vuelve a bajar.

import Foundation

struct Ficha: Equatable {
    let id: String, titulo: String, durMs: Int, cerrada: Bool, tramos: [String], inicio: String?, marcas: [Int], cruda: Data
    /// El id solo no basta: sin reloj son REC-0001, y dos Kodes pueden grabar en el mismo minuto.
    var clave: String { "\(id)/\(durMs)" }
    /// De dónde venía el sonido, si la ficha lo dice: «mac» o «mic».
    var fuente: String? { (((try? JSONSerialization.jsonObject(with: cruda)) as? [String: Any])?["source"] as? String).flatMap { ["mac", "mic"].contains($0) ? $0 : nil } }

    init?(_ d: Data) {
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let i = j["id"] as? String, Ficha.vale(i) else { return nil }
        id = i; cruda = d
        titulo = j["title"] as? String ?? ""
        durMs = j["duration_ms"] as? Int ?? 0
        cerrada = j["closed"] as? Bool ?? false
        inicio = j["start"] as? String
        marcas = j["flags_ms"] as? [Int] ?? []
        tramos = (j["segments"] as? [[String: Any]] ?? []).compactMap { $0["file"] as? String }.filter { $0.hasPrefix(i + "-") && $0.hasSuffix(".wav") && Ficha.vale(String($0.dropLast(4))) }
    }
    static func vale(_ s: String) -> Bool { !s.isEmpty && s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 } }
}

/// Lo que ha sacado el agente. `enviado`: el Kode ya tiene el nombre, o ya tenía otro.
struct Notas: Codable, Equatable {
    var title = "", summary = "", category = "other", tags = [String]()
    var sent = false
    var decisions = [String](), tasks = [Tarea](), open = [String](), people = [String]()
    var speakers = [Voz]()
}
/// Una voz de la grabación: su «Person N», el nombre (lo pone Claude y lo puede corregir el dueño) y lo que hay escrito ahora.
struct Voz: Codable, Equatable { var label = "", name = "", written = "" }
extension Voz {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""; written = (try? c.decode(String.self, forKey: .written)) ?? ""
    }
}
struct Tarea: Codable, Equatable { var what = "", who = "", due = "" }
extension Notas {
    /// Las notas de antes no traen las listas: sin esto no se leerían y se volvería a catalogar todo.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title); summary = try c.decode(String.self, forKey: .summary)
        category = try c.decode(String.self, forKey: .category); tags = try c.decode([String].self, forKey: .tags)
        sent = try c.decodeIfPresent(Bool.self, forKey: .sent) ?? false
        decisions = (try? c.decode([String].self, forKey: .decisions)) ?? []
        tasks = (try? c.decode([Tarea].self, forKey: .tasks)) ?? []
        open = (try? c.decode([String].self, forKey: .open)) ?? []
        people = (try? c.decode([String].self, forKey: .people)) ?? []
        speakers = (try? c.decode([Voz].self, forKey: .speakers)) ?? []
    }
}

final class Biblioteca {
    let raiz: URL
    private let l = NSRecursiveLock(), fm = FileManager.default
    private var vistas = Set<String>()          // las que alguna vez estuvieron enteras aquí
    private var enUso = Set<String>()           // las que lee el agente: su carpeta no cambia de nombre mientras

    init?(_ u: URL) {
        raiz = u
        guard (try? fm.createDirectory(at: u, withIntermediateDirectories: true)) != nil else { return nil }
        if let d = try? Data(contentsOf: lista), let v = try? JSONDecoder().decode([String].self, from: d) { vistas = Set(v) }
    }
    private var lista: URL { raiz.appendingPathComponent(".minutes.json") }
    private func bloqueo<T>(_ f: () -> T) -> T { l.lock(); defer { l.unlock() }; return f() }

    /// Todas las fichas que hay, con su carpeta.
    func todas() -> [(Ficha, URL)] {
        bloqueo {
            var out = [(Ficha, URL)]()
            for c in (try? fm.contentsOfDirectory(at: raiz, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] {
                guard (try? c.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                for f in (try? fm.contentsOfDirectory(atPath: c.path)) ?? [] where f.hasSuffix(".json") && Ficha.vale(String(f.dropLast(5))) {
                    if let d = try? Data(contentsOf: c.appendingPathComponent(f)), let x = Ficha(d), x.id + ".json" == f { out.append((x, c)) }
                }
            }
            return out
        }
    }
    func carpeta(_ f: Ficha) -> URL? { todas().first { $0.0.clave == f.clave }?.1 }
    func entera(_ f: Ficha, _ c: URL) -> Bool { !f.tramos.isEmpty && f.tramos.allSatisfy { fm.fileExists(atPath: c.appendingPathComponent($0).path) } }

    /// La ficha llega siempre antes que su audio. nil: la persona la borró de aquí, no se vuelve a traer.
    func recibir(_ f: Ficha) -> URL? {
        bloqueo {
            if let c = carpeta(f) {
                let r = c.appendingPathComponent(f.id + ".json")
                if (try? Data(contentsOf: r)) != f.cruda { try? f.cruda.write(to: r, options: .atomic) }
                return poner(f, c)
            }
            if vistas.contains(f.clave) { return nil }
            let c = libre(nombre(f, nil))
            do {
                try fm.createDirectory(at: c, withIntermediateDirectories: true)
                try f.cruda.write(to: c.appendingPathComponent(f.id + ".json"), options: .atomic)
            } catch { return nil }
            return c
        }
    }
    func acabada(_ f: Ficha) {
        bloqueo { if vistas.insert(f.clave).inserted, let d = try? JSONEncoder().encode(vistas.sorted()) { try? d.write(to: lista, options: .atomic) } }
    }

    // MARK: Nombres

    private func nombre(_ f: Ficha, _ n: Notas?) -> String {
        var b = f.id
        let d = f.id.split(separator: "-", maxSplits: 1).map(String.init)
        if d.count == 2, d[0].count == 8, Int(d[0]) != nil {
            let a = Array(d[0]); b = "\(String(a[0..<4]))-\(String(a[4..<6]))-\(String(a[6..<8])) \(d[1])"
        }
        let t = (f.titulo.isEmpty ? n?.title ?? "" : f.titulo).map { "/\\:*?\"<>|".contains($0) || $0.isNewline ? " " : $0 }
        return (b + " " + String(t).trimmingCharacters(in: CharacterSet(charactersIn: " ."))).trimmingCharacters(in: .whitespaces)
    }
    private func libre(_ n: String) -> URL {
        var u = raiz.appendingPathComponent(n), k = 2
        while fm.fileExists(atPath: u.path) { u = raiz.appendingPathComponent("\(n) (\(k))"); k += 1 }
        return u
    }
    /// La carpeta sigue al nombre. Solo si la que hay la nombró la app: una que haya cambiado la persona se respeta.
    @discardableResult private func poner(_ f: Ficha, _ c: URL) -> URL {
        let n = nombre(f, notas(f, c)), base = nombre(Ficha(sinTitulo: f), nil)
        if c.lastPathComponent == n || enUso.contains(f.clave) || !c.lastPathComponent.hasPrefix(base) { return c }
        if c.lastPathComponent.hasPrefix(n + " (") { return c }
        let u = libre(n)
        return (try? fm.moveItem(at: c, to: u)) != nil ? u : c
    }

    // MARK: Lo del agente

    func notas(_ f: Ficha, _ c: URL) -> Notas? { (try? Data(contentsOf: c.appendingPathComponent(f.id + ".notes.json"))).flatMap { try? JSONDecoder().decode(Notas.self, from: $0) } }
    func texto(_ f: Ficha, _ c: URL) -> String? { try? String(contentsOf: c.appendingPathComponent(f.id + ".txt"), encoding: .utf8) }
    func guardar(_ f: Ficha, _ n: Notas) {
        bloqueo {
            guard let c = carpeta(f) else { return }
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let d = try? e.encode(n), (try? d.write(to: c.appendingPathComponent(f.id + ".notes.json"), options: .atomic)) != nil else { return }
            let u = poner(f, c)
            try? (u as NSURL).setResourceValue(n.tags, forKey: .tagNamesKey)        // y como etiquetas del Finder
        }
    }
    func usar(_ f: Ficha, _ si: Bool) { bloqueo { if si { enUso.insert(f.clave) } else { enUso.remove(f.clave); if let c = carpeta(f) { poner(f, c) } } } }
    /// Los que ha puesto el agente y el Kode aún no tiene.
    func porMandar() -> [String: String] {
        var out = [String: String]()
        for (f, c) in todas() where f.titulo.isEmpty { if let n = notas(f, c), !n.sent, !n.title.isEmpty { out[f.clave] = n.title } }
        return out
    }
    func mandado(_ clave: String) { if let (f, c) = todas().first(where: { $0.0.clave == clave }), var n = notas(f, c) { n.sent = true; guardar(f, n) } }
}

private extension Ficha {
    init(sinTitulo f: Ficha) { id = f.id; titulo = ""; durMs = f.durMs; cerrada = f.cerrada; tramos = []; inicio = nil; marcas = []; cruda = Data() }
}

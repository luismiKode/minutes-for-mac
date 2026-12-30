// SPDX-License-Identifier: GPL-3.0-or-later
//
// Quién habla. En un Mac con Apple Silicon y el modelo MOSS-Transcribe-Diarize puesto a mano, el texto sale de «minutes-speakers»
// (transcribe.cpp, ver moss.sh) con cada frase marcada con su voz. No cabe una reunión larga de una vez: se oye por ventanas que se
// solapan, y las voces de una se emparejan con las de la anterior por el rato en que coinciden.
//
// En el texto las voces son «Person 1», «Person 2»… y, si Claude ha podido demostrarlos, sus nombres. <id>.voices.txt guarda el
// texto con «Person N», sin tocar: con él y la lista «speakers» de las notas se puede cambiar un nombre sin volver a oír nada.

import Foundation

struct Voces {
    let exe: URL, modelo: URL
    /// El que viene dentro de la app (moss.sh, build.sh). La de la Mac App Store no lo lleva.
    static var programa: URL? {
        #if arch(arm64)
        let u = Bundle.main.resourceURL?.appendingPathComponent("minutes-speakers")
        return u.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
        #else
        return nil
        #endif
    }
    static func modelo(_ u: [URL]) -> URL? {
        u.filter { $0.lastPathComponent.hasPrefix("MOSS-Transcribe-Diarize") && $0.pathExtension == "gguf" }.max { $0.lastPathComponent < $1.lastPathComponent }
    }
    static func buscar() -> Voces? {
        let u = (try? FileManager.default.contentsOfDirectory(at: Herramientas.carpeta, includingPropertiesForKeys: nil)) ?? []
        guard let e = programa, let m = modelo(u) else { return nil }
        return Voces(exe: e, modelo: m)
    }

    /// Cuánto se oye de una vez, en segundos. Medido el 30-12-2026 en un M5 de 16 GB: 64 min de una pasada no caben (Metal pide
    /// 17,6 GB y se queda sin memoria); con 17 min sí. Con menos de 16 GB de RAM, 10.
    static let ventana = ProcessInfo.processInfo.physicalMemory >= 16 << 30 ? 17 * 60 : 10 * 60
    static let solape = 2 * 60
}

/// Una frase con su voz, en milisegundos de la grabación. `voz` 0: el motor no dijo de quién.
struct Turno: Equatable, Codable { var de: Int, a: Int, voz: Int, texto: String }

/// Las pasadas ya oídas de una grabación a medias (<id>.windows, al lado). `clave`: con qué se oyeron.
struct Oido: Codable { var clave: String, pasadas: [String: [Turno]] }

/// El audio de la grabación entera, mono a 16 kHz, sin tenerlo en memoria.
struct Cinta {
    private var trozos = [Data]()
    private(set) var muestras = 0
    var ms: Int { muestras / 16 }

    /// Añade un WAV de 16 bits mono: se busca su bloque «data», que afconvert no lo pone siempre en el mismo sitio.
    mutating func pon(_ wav: URL) -> Bool {
        guard let d = try? Data(contentsOf: wav, options: .alwaysMapped), d.count > 12, d.prefix(4) == Data("RIFF".utf8) else { return false }
        var i = 12
        while i + 8 <= d.count {
            let n = (0..<4).reduce(0) { $0 | Int(d[i + 4 + $1]) << (8 * $1) }
            if d[i..<i + 4] == Data("data".utf8) {
                let t = d[(i + 8)..<min(d.count, i + 8 + n)]
                trozos.append(t.prefix(t.count & ~1)); muestras += t.count / 2
                return true
            }
            i += 8 + n + (n & 1)
        }
        return false
    }
    /// El rato de `de` a `a` milisegundos, a un WAV.
    func cortar(_ de: Int, _ a: Int, en u: URL) -> Bool {
        let ini = max(0, de * 32), fin = min(muestras * 2, a * 32)
        guard fin > ini else { return false }
        func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }) }
        var cab = Data("RIFF".utf8); cab += le(36 + fin - ini, 4); cab += Data("WAVEfmt ".utf8); cab += le(16, 4); cab += le(1, 2); cab += le(1, 2)
        cab += le(16000, 4); cab += le(32000, 4); cab += le(2, 2); cab += le(16, 2); cab += Data("data".utf8); cab += le(fin - ini, 4)
        guard FileManager.default.createFile(atPath: u.path, contents: cab), let h = try? FileHandle(forWritingTo: u) else { return false }
        defer { try? h.close() }
        do {
            try h.seekToEnd()
            var base = 0
            for t in trozos {
                let x = max(ini - base, 0), y = min(fin - base, t.count)
                if y > x { try h.write(contentsOf: t[(t.startIndex + x)..<(t.startIndex + y)]) }
                base += t.count
            }
        } catch { return false }
        return true
    }
}

enum Emparejar {
    private static func comun(_ a: Turno, _ b: Turno) -> Int { max(0, min(a.a, b.a) - max(a.de, b.de)) }

    /// Pone a las voces de una pasada (`nuevas`) las de lo que ya se sabe (`antes`), por los milisegundos en que coinciden: cada una
    /// con una como mucho, de mayor a menor. Hace falta coincidir `minimo` y que sea la `parte` de lo que esa voz dice mientras coincide con alguien.
    /// Las que no casan son personas nuevas, desde `siguiente`.
    static func voces(_ nuevas: [Turno], _ antes: [Turno], minimo: Int, parte: Double, siguiente: inout Int) -> [Turno] {
        var juntas = [Int: [Int: Int]]()
        for n in nuevas where n.voz > 0 { for v in antes where v.voz > 0 { let c = comun(n, v); if c > 0 { juntas[n.voz, default: [:]][v.voz, default: 0] += c } } }
        let pares = juntas.flatMap { n, m in m.map { (n: n, v: $0.key, ms: $0.value) } }.sorted { ($0.ms, $1.n, $1.v) > ($1.ms, $0.n, $0.v) }
        var mapa = [Int: Int](), usadas = Set<Int>()
        for p in pares where mapa[p.n] == nil && !usadas.contains(p.v) {
            guard p.ms >= minimo, Double(p.ms) >= parte * Double(juntas[p.n]!.values.reduce(0, +)) else { continue }
            mapa[p.n] = p.v; usadas.insert(p.v)
        }
        return nuevas.map { t in
            var t = t
            if t.voz > 0 { if mapa[t.voz] == nil { mapa[t.voz] = siguiente; siguiente += 1 }; t.voz = mapa[t.voz]! }
            return t
        }
    }
}

extension Catalogo {
    /// «segments: N» y una línea por frase. Sin «run: ok» no vale, aunque salga con código 0: así acaba cuando no hay memoria.
    static func turnos(_ salida: String, desde: Int) -> [Turno]? {
        guard salida.components(separatedBy: "\n").contains("run: ok"),
              let r = try? NSRegularExpression(pattern: #"^\s+\[\s*([0-9.]+) ->\s*([0-9.]+)\] (?:S([0-9]+): )?(.*)$"#, options: .anchorsMatchLines) else { return nil }
        let s = salida as NSString
        var out = [Turno]()
        for m in r.matches(in: salida, range: NSRange(location: 0, length: s.length)) {
            func g(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : s.substring(with: m.range(at: i)) }
            guard let de = Double(g(1)), let a = Double(g(2)), de >= 0, de < 100_000, a < 100_000 else { continue }
            out.append(Turno(de: desde + Int(de * 1000), a: desde + Int(max(a, de) * 1000), voz: Int(g(3)) ?? 0, texto: sinMarcas(g(4))))
        }
        return out
    }

    /// A veces MOSS deja una marca de tiempo suelta dentro de lo dicho: «Vale.[760.34]».
    static func sinMarcas(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*\[\d+(\.\d+)?\]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func oirVoces(_ v: Voces, _ cinta: Cinta, _ de: Int, _ a: Int, _ tmp: URL, _ vocabulario: [String]) -> [Turno]? {
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard !parado, cinta.cortar(de, a, en: tmp) else { return nil }
        let pista = Vocabulario.lista(vocabulario).replacingOccurrences(of: ", ", with: ",")
        let args = ["-q", "--diarize", "--n-ctx", "32768", "-m", v.modelo.path] + (pista.isEmpty ? [] : ["--vocabulary", pista]) + [tmp.path]
        guard let r = correr(v.exe, args, limite: 3600), r.0 == 0 else { return nil }
        return Catalogo.turnos(String(decoding: r.1, as: UTF8.self), desde: de)
    }

    /// Las ventanas, de `de` a `a` milisegundos: cada una empieza `solape` antes de que acabe la anterior.
    static func ventanas(_ total: Int, _ largo: Int, _ solape: Int) -> [(Int, Int)] {
        var out = [(Int, Int)](), de = 0
        repeat { out.append((de, min(total, de + largo))); de += largo - solape } while out[out.count - 1].1 < total
        return out
    }

    /// El texto de la grabación con «Person N», o nil si no ha salido nada y le toca a Whisper.
    func conVoces(_ f: Ficha, _ c: URL, _ v: Voces, _ raiz: URL) -> String? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("minutes-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var cinta = Cinta()
        for (i, t) in f.tramos.enumerated() {
            let w = tmp.appendingPathComponent("\(i).wav")
            guard correr(URL(fileURLWithPath: "/usr/bin/afconvert"), ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", c.appendingPathComponent(t).path, w.path], limite: 600)?.0 == 0, cinta.pon(w) else { return nil }
        }
        let vocabulario = Vocabulario.leer(raiz), corte = tmp.appendingPathComponent("window.wav")
        let largo = max(30, ventana) * 1000, solape = min(Voces.solape * 1000, largo / 3)
        // empezar a grabar corta esto a medias: cada pasada hecha se guarda, y a la siguiente se sigue por donde iba
        let amedias = c.appendingPathComponent(f.id + ".windows")
        let clave = "\(v.modelo.lastPathComponent)|\(cinta.muestras)|\(largo)|\(Vocabulario.lista(vocabulario))"
        var oido = (try? Data(contentsOf: amedias)).flatMap { try? JSONDecoder().decode(Oido.self, from: $0) } ?? Oido(clave: clave, pasadas: [:])
        if oido.clave != clave { oido = Oido(clave: clave, pasadas: [:]) }
        defer { if !parado { try? FileManager.default.removeItem(at: amedias) } }
        func oir(_ de: Int, _ a: Int) -> [Turno]? {
            if let t = oido.pasadas["\(de)-\(a)"] { return t }
            guard let t = oirVoces(v, cinta, de, a, corte, vocabulario) else { return nil }
            oido.pasadas["\(de)-\(a)"] = t
            try? JSONEncoder().encode(oido).write(to: amedias, options: .atomic)
            return t
        }

        // cada pasada: de dónde a dónde y lo que ha dicho; una que no cabe se parte en dos
        var pasadas = [(de: Int, a: Int, turnos: [Turno])]()
        for (de, a) in Catalogo.ventanas(cinta.ms, largo, solape) {
            if let t = oir(de, a) { pasadas.append((de, a, t)); continue }
            if parado { return nil }
            let medio = (de + a) / 2, ov = min(solape, (a - de) / 4)
            registro("catálogo: \(f.id) no cabe de \(duracion(de)) a \(duracion(a)), en dos")
            for (x, y) in [(de, medio + ov / 2), (medio - ov / 2, a)] {
                guard let t = oir(x, y) else { return nil }
                pasadas.append((x, y, t))
            }
        }
        var todo = [Turno](), anterior = [Turno](), fin = 0, siguiente = 1
        for p in pasadas {
            let t = Emparejar.voces(p.turnos, anterior, minimo: 2000, parte: 0, siguiente: &siguiente)
            if fin == 0 { todo = t } else {        // del solape, la primera mitad de la de antes y la segunda de esta
                let medio = (p.de + fin) / 2
                todo.removeAll { ($0.de + $0.a) / 2 >= medio }
                let hasta = max(medio, todo.map(\.a).max() ?? 0)
                todo += t.filter { ($0.de + $0.a) / 2 >= hasta }
            }
            anterior = t; fin = p.a
        }
        func limpios(_ t: [Turno], antes: String) -> [Turno] {
            var out = [Turno](), u = antes
            for x in t where !x.texto.isEmpty && x.texto != u && !Catalogo.inventada(x.texto) { out.append(x); u = x.texto }
            return out
        }
        todo = limpios(todo, antes: "")

        // los huecos se vuelven a oír, con medio minuto a cada lado para reconocer las voces; solo si está claro
        for (de, a) in Catalogo.huecos(todo.map { ($0.de, $0.a, $0.texto) }, total: cinta.ms).reversed() {
            guard a - de <= largo - 60_000, let t = oir(max(0, de - 30_000), min(cinta.ms, a + 30_000)) else { continue }
            var n = siguiente
            let nuevos = limpios(Emparejar.voces(t, todo, minimo: 3000, parte: 0.8, siguiente: &n).filter { ($0.de + $0.a) / 2 >= de && ($0.de + $0.a) / 2 < a }, antes: "")
            guard Catalogo.hayHabla(nuevos.map { ($0.de, $0.a, $0.texto) }) else { continue }
            todo = (todo + nuevos).sorted { $0.de < $1.de }; siguiente = n
        }
        guard !parado, !todo.isEmpty else { return nil }
        if Vocabulario.soloEco(todo.map(\.texto), vocabulario) { return "" }
        var numero = [Int: Int]()        // por orden de aparición
        return todo.map { t in
            if t.voz > 0 && numero[t.voz] == nil { numero[t.voz] = numero.count + 1 }
            let quien = t.voz > 0 ? "Person \(numero[t.voz]!): " : ""
            return "[\(duracion(t.de))] \(quien)\(Catalogo.sinBucle(t.texto).components(separatedBy: .newlines).joined(separator: " "))"
        }.joined(separator: "\n")
    }
}

// MARK: - Las líneas y los nombres

/// «[m:ss] Quien: lo dicho». Solo hay persona si es una de las que se saben: «Nota: …» de una grabación vieja no es nadie.
struct Linea {
    var hora = "", persona: String?, texto = ""
    init(_ l: String, _ personas: Set<String> = []) {
        var r = Substring(l)
        if r.hasPrefix("["), let i = r.firstIndex(of: "]") { hora = String(r[...i]); r = r[r.index(after: i)...].drop { $0 == " " } }
        if let p = personas.filter({ r.hasPrefix($0 + ": ") }).max(by: { $0.count < $1.count }) { persona = p; r = r.dropFirst(p.count + 2) }
        texto = String(r)
    }
    func con(_ p: String?) -> String { (hora.isEmpty ? "" : hora + " ") + (p.map { $0 + ": " } ?? "") + texto }
}

enum Nombres {
    static func original(_ f: Ficha, _ c: URL) -> URL { c.appendingPathComponent(f.id + ".voices.txt") }

    /// Las «Person N» de un texto, por orden.
    static func etiquetas(_ t: String) -> [String] {
        var out = [String]()
        for l in t.components(separatedBy: "\n") {
            guard let r = l.range(of: #"^\[[0-9:]+\] Person [0-9]+: "#, options: .regularExpression) else { continue }
            let e = String(l[r].drop { $0 != " " }.dropFirst().dropLast(2))
            if !out.contains(e) { out.append(e) }
        }
        return out
    }
    /// Un nombre es un dato de fuera: una línea, sin corchetes ni dos puntos, 40 letras. Vacío si no es de nadie.
    static func limpio(_ s: String) -> String {
        let p = s.unicodeScalars.map { u -> Character in u.properties.generalCategory == .control || CharacterSet.newlines.contains(u) ? " " : Character(u) }
        let n = String(String(p).filter { !"[]:：<>".contains($0) }.split(separator: " ").joined(separator: " ").prefix(40)).trimmingCharacters(in: .whitespaces)
        return n.range(of: #"^(speaker|unknown|person)( ?[0-9]+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil ? "" : n
    }
    static func visto(_ v: Voz) -> String { let n = limpio(v.name); return n.isEmpty ? v.label : n }
    private static func escrito(_ v: Voz) -> String { v.written.isEmpty ? v.label : v.written }

    static func poner(_ t: String, _ mapa: [String: String]) -> String {
        let quienes = Set(mapa.keys)
        return t.components(separatedBy: "\n").map { l in let x = Linea(l, quienes); return x.persona.map { x.con(mapa[$0]) } ?? l }.joined(separator: "\n")
    }
    /// Palabras enteras, todas a la vez: cambiar dos nombres entre sí no los mezcla.
    private static func cambiar(_ s: String, _ mapa: [String: String]) -> String {
        guard !mapa.isEmpty, let r = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(" + mapa.keys.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")(?![\\p{L}\\p{N}])") else { return s }
        var out = s as NSString
        for m in r.matches(in: s, range: NSRange(location: 0, length: out.length)).reversed() {
            out = out.replacingCharacters(in: m.range, with: mapa[out.substring(with: m.range)]!) as NSString
        }
        return out as String
    }

    /// Si el dueño ha cambiado un nombre en las notas, se lleva al texto y al resto de las notas. Sin Claude y sin volver a oír.
    static func repasar(_ b: Biblioteca, _ f: Ficha, _ c: URL) {
        guard var n = b.notas(f, c), n.speakers.contains(where: { visto($0) != escrito($0) }) else { return }
        let antes = Dictionary(n.speakers.map { ($0.label, escrito($0)) }, uniquingKeysWith: { a, _ in a })
        let ahora = Dictionary(n.speakers.map { ($0.label, visto($0)) }, uniquingKeysWith: { a, _ in a })
        // un nombre que llevaban dos no dice cuál de ellos: en las frases sueltas no se toca
        let cuantos = Dictionary(n.speakers.map { (escrito($0), 1) }, uniquingKeysWith: +)
        var mapa = [String: String]()
        for v in n.speakers where visto(v) != escrito(v) && cuantos[escrito(v)] == 1 { mapa[escrito(v)] = visto(v) }
        if let t = b.texto(f, c) {
            let o = try? String(contentsOf: original(f, c), encoding: .utf8)
            // si nadie ha tocado el texto, se rehace del original, que sabe de quién es cada frase aunque dos se llamen igual
            let x = o.map { poner($0, antes) == t ? poner($0, ahora) : poner(t, mapa) } ?? poner(t, mapa)
            if x != t { try? x.write(to: c.appendingPathComponent(f.id + ".txt"), atomically: true, encoding: .utf8) }
        }
        n.summary = cambiar(n.summary, mapa); n.decisions = n.decisions.map { cambiar($0, mapa) }; n.open = n.open.map { cambiar($0, mapa) }
        n.people = n.people.map { cambiar($0, mapa) }
        n.tasks = n.tasks.map { Tarea(what: cambiar($0.what, mapa), who: cambiar($0.who, mapa), due: $0.due) }
        n.speakers = n.speakers.map { Voz(label: $0.label, name: $0.name, written: visto($0)) }
        b.guardar(f, n)
    }

    /// Las personas que puede haber delante de una línea de esta grabación.
    static func personas(_ f: Ficha, _ c: URL, _ n: Notas?) -> [String] {
        let o = (try? String(contentsOf: original(f, c), encoding: .utf8)).map(etiquetas) ?? []
        var out = o
        for v in n?.speakers ?? [] where !v.written.isEmpty && !out.contains(v.written) { out.append(v.written) }
        return out
    }
}

extension Nombres {
    /// ¿Es el texto el original, quizá con otros nombres delante? Si alguien ha cambiado lo dicho, no.
    static func mismo(_ t: String, _ original: String) -> Bool {
        let a = t.components(separatedBy: "\n"), b = original.components(separatedBy: "\n"), voces = Set(etiquetas(original))
        return a.count == b.count && zip(a, b).allSatisfy { x, y in
            let l = Linea(y, voces)
            return l.persona == nil ? x == y : x.hasPrefix(l.hora + " ") && x.hasSuffix(": " + l.texto)
        }
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
//
// «Minutes.html»: todas las grabaciones en una página que se abre sin internet, para buscarlas, filtrarlas y oírlas. Con los
// colores de «La ola», las olas y Kody en SVG y la letra Outfit dentro de la propia página.

import Foundation

enum Pagina {
    static let nombre = "Minutes.html"
    private static func h(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
    private static func ruta(_ c: URL, _ f: String) -> String { [c.lastPathComponent, f].map { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }.joined(separator: "/") }

    /// Un color por persona, todos legibles sobre la crema (más de 4,5 de contraste).
    static let colores = ["#A3161F", "#01618A", "#0A6B49", "#6B2C91", "#8A4B00", "#9A1458", "#33459E", "#4B5A00"]

    /// Cada frase con quien la dice en negrita y con su color.
    private static func dicho(_ x: String, _ personas: [String], _ voces: [Voz]) -> String {
        let quienes = Set(personas)
        // el color es de la voz («Person 1», el primero), se llame como se llame
        func color(_ q: String) -> String {
            let e = voces.first { $0.written == q }?.label ?? q
            return colores[(max(1, Int(e.split(separator: " ").last ?? "") ?? 1) - 1) % colores.count]
        }
        return x.components(separatedBy: "\n").map { l in
            let p = Linea(l, quienes)
            guard let q = p.persona else { return h(l) }
            return "\(h(p.hora)) <b style=\"color:\(color(q))\">\(h(q))</b>: \(h(p.texto))"
        }.joined(separator: "\n")
    }

    static func escribir(_ b: Biblioteca) {
        for (f, c) in b.todas() { Nombres.repasar(b, f, c) }        // un nombre corregido a mano llega a todo
        Apuntes.escribir(b)        // y lo mismo en Markdown, para los agentes
        let ent = DateFormatter(); ent.locale = Locale(identifier: "en_US_POSIX"); ent.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let sal = DateFormatter(); sal.dateStyle = .full; sal.timeStyle = .short
        var cuenta = [String: Int](), filas = ""
        let t = b.todas().filter { b.entera($0.0, $0.1) }.sorted { ($0.0.inicio ?? $0.0.id) > ($1.0.inicio ?? $1.0.id) }
        for (f, c) in t {
            let n = b.notas(f, c), et = (n?.tags ?? [])
            et.forEach { cuenta[$0, default: 0] += 1 }
            let cuando = f.inicio.flatMap { ent.date(from: $0) }.map { sal.string(from: $0) } ?? f.id
            let nom = f.titulo.isEmpty ? n?.title ?? "" : f.titulo
            filas += "<article data-t=\"\(h(et.joined(separator: "|")))\"><h2>\(h(nom.isEmpty ? "Untitled" : nom))</h2><p class=c>\(h(cuando)) · \(duracion(f.durMs))</p>"
            if let s = n?.summary, !s.isEmpty { filas += "<p>\(h(s))</p>" }
            if !et.isEmpty { filas += "<p class=e>" + et.map { "<button>\(h($0))</button>" }.joined() + "</p>" }
            filas += f.tramos.map { "<audio controls preload=none src=\"\(ruta(c, $0))\"></audio>" }.joined()
            if let x = b.texto(f, c), !x.isEmpty { filas += "<details><summary>What was said</summary><pre>\(dicho(x, Nombres.personas(f, c, n), n?.speakers ?? []))</pre></details>" }
            filas += "</article>\n"
        }
        let arriba = cuenta.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(14).map { "<button>\(h($0.key))</button>" }.joined()
        let p = """
        <!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport content="width=device-width"><title>Minutes</title><style>
        \(letra)
        :root{color-scheme:light}*{box-sizing:border-box}body{margin:0;background:#A3161F;color:#191919;font:17px/1.45 -apple-system,sans-serif}
        header{background:#FFB300}header svg{display:block;width:100%;height:230px}main{max-width:760px;margin:0 auto;padding:14px 20px 80px}
        h1,h2,button,summary,input,.c{font-family:Outfit,-apple-system,sans-serif}input{width:100%;font-size:17px;font-weight:700;padding:13px 20px;border:0;border-radius:30px;background:#FFF1D6;color:#191919}input::placeholder{color:#5C4A36}
        nav,.e{display:flex;flex-wrap:wrap;gap:8px}nav{margin:14px 0 24px}button{font-size:15px;font-weight:700;border:0;border-radius:20px;padding:6px 14px;background:#FFF1D6;color:#191919;cursor:pointer}article button{box-shadow:inset 0 0 0 1.5px #191919}button.si{background:#FFB300}
        article,.v{background:#FFF1D6;border-radius:22px;padding:20px 24px;margin-bottom:14px}h2{font-size:23px;font-weight:800;margin:0;line-height:1.2}p{margin:10px 0 0}.v{margin-top:0}.c{color:#5C4A36;font-size:15px;font-weight:700;margin-top:4px}audio{width:100%;height:40px;margin-top:14px}
        details{margin-top:12px}summary{cursor:pointer;font-weight:700;color:#A3161F}pre{white-space:pre-wrap;font:15px/1.6 -apple-system,sans-serif;max-height:420px;overflow:auto;margin:10px 0 0}
        :focus-visible{outline:3px solid #191919;outline-offset:2px}
        </style></head><body><header>\(cabecera)</header><main><input type=search placeholder="Search what was said" aria-label="Search what was said" autofocus><nav>\(arriba)</nav>
        \(filas.isEmpty ? "<p class=v>Connect your Kode and your recordings will show up here.</p>" : filas)</main><script>
        let e='';const q=document.querySelector('input'),A=[...document.querySelectorAll('article')],B=[...document.querySelectorAll('button')],n=s=>s.toLowerCase().normalize('NFD').replace(/[\\u0300-\\u036f]/g,'');A.forEach(a=>a.x=n(a.textContent));
        function v(){const k=n(q.value).split(/\\s+/);A.forEach(a=>a.hidden=!((!e||a.dataset.t.split('|').includes(e))&&k.every(w=>a.x.includes(w))));B.forEach(b=>b.classList.toggle('si',b.textContent===e))}
        q.oninput=v;B.forEach(b=>b.onclick=()=>{e=e===b.textContent?'':b.textContent;v()});
        </script></body></html>
        """
        let u = b.raiz.appendingPathComponent(nombre)
        if (try? String(contentsOf: u, encoding: .utf8)) != p { try? p.write(to: u, atomically: true, encoding: .utf8) }
    }

    private static let letra: String = ["Outfit-Bold": 700, "Outfit-ExtraBold": 800].sorted { $0.value < $1.value }.compactMap { n, peso in
        Bundle.main.url(forResource: n, withExtension: "ttf").flatMap { try? Data(contentsOf: $0) }.map {
            "@font-face{font-family:Outfit;font-weight:\(peso);src:url(data:font/ttf;base64,\($0.base64EncodedString())) format('truetype')}"
        }
    }.joined(separator: "\n")

    /// El cielo, el sol, Kody en su tabla y las tres capas de mar, que acaban en el vino de la página.
    private static var cabecera: String {
        func ola(_ y: Int, _ alto: Int, _ desfase: Int, _ color: String) -> String {
            var x = -desfase, d = "M\(x) \(y)"
            while x < 1600 { d += "q55 \(-alto) 110 0t110 0"; x += 220 }
            return "<path fill=\"\(color)\" d=\"\(d)V240H\(-desfase)z\"/>"
        }
        let cara = [215, 269].map { x in
            "<circle cx=\"\(x)\" cy=\"142.2\" r=\"23.2\" fill=\"#fff\"/><circle cx=\"\(x + 4)\" cy=\"144\" r=\"16.2\"/><path d=\"M\(x - 17) 113q17-18 34 0\" fill=\"none\" stroke=\"#000\" stroke-width=\"7\" stroke-linecap=\"round\"/>"
        }.joined()
        return """
        <svg viewBox="0 0 1600 230" preserveAspectRatio="xMidYMid slice" role="img" aria-label="Minutes">
        <circle cx="800" cy="112" r="106" fill="#FFF1D6"/>
        <text x="800" y="84" text-anchor="middle" font-family="Outfit,-apple-system,sans-serif" font-weight="800" font-size="48" fill="#191919">Minutes</text>
        \(ola(176, 22, 0, "#F47B12"))
        <g transform="translate(946 176) rotate(-6) scale(.72)"><path fill="#FFF1D6" d="M-112-8Q0 14 104-8Q130-18 126-28Q60-12-100-22Q-124-22-112-8z"/>
        <g transform="translate(0-10) scale(.29956) translate(-227-450)" fill="#028AC2"><ellipse cx="170" cy="446" rx="46" ry="28"/><ellipse cx="282" cy="446" rx="46" ry="28"/><circle cx="196.8" cy="13" r="13"/><circle cx="287.6" cy="13" r="13"/><path d="\(KodyPiezas.d)"/>
        <g fill="#000">\(cara)<path fill="#fff" d="M233.6 184h6.8v21h-6.8zM243.4 184h6.8v21h-6.8z"/><path d="M232 162h19M241.7 162v21M200 172q38 24 82 4" fill="none" stroke="#000" stroke-width="7" stroke-linecap="round"/></g></g></g>
        \(ola(196, 18, 70, "#E5352B"))
        \(ola(218, 14, 150, "#A3161F"))
        </svg>
        """
    }
}

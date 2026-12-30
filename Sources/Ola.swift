// SPDX-License-Identifier: GPL-3.0-or-later
//
// «La ola», el aspecto de Minutes en el Kode: cielo ámbar, sol crema, mar de tres capas y Kody en su tabla, sin manos. Colores
// planos, sin degradados, sombras ni transparencias, e igual en claro y en oscuro. Los conceptos: diseno/conceptos-kody-2.

import CoreText
import SwiftUI
import simd

enum Ola {
    static let crema = Color(hex: 0xFFF1D6), ambar = Color(hex: 0xFFB300), naranja = Color(hex: 0xF47B12), rojo = Color(hex: 0xE5352B)
    static let vino = Color(hex: 0xA3161F), tinta = Color(hex: 0x191919), azul = Color(hex: 0x028AC2), verde = Color(hex: 0x0A6B49)

    /// Outfit (OFL), que viene dentro de la app. Sin ella (la línea de comandos suelta) queda la del sistema.
    static func registrarLetra() {
        for n in ["Outfit-Bold", "Outfit-ExtraBold"] {
            if let u = Bundle.main.url(forResource: n, withExtension: "ttf") { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }
        }
    }
    static func letra(_ n: CGFloat, fuerte: Bool = false) -> Font {
        let nombre = fuerte ? "Outfit-ExtraBold" : "Outfit-Bold"
        return NSFont(name: nombre, size: n) != nil ? .custom(nombre, fixedSize: n) : .system(size: n, weight: fuerte ? .heavy : .bold, design: .rounded)
    }

    /// Una capa de mar: su borde de arriba, y hasta abajo. Curvas que pasan por los puntos medios: ni un pico.
    static func mar(_ r: CGSize, _ y: (CGFloat) -> CGFloat) -> Path {
        Path { p in
            let q = stride(from: CGFloat(-12), through: r.width + 18, by: 6).map { CGPoint(x: $0, y: y($0)) }
            p.move(to: CGPoint(x: q[0].x, y: r.height + 4)); p.addLine(to: q[0])
            for i in 1..<q.count - 1 { p.addQuadCurve(to: CGPoint(x: (q[i].x + q[i + 1].x) / 2, y: (q[i].y + q[i + 1].y) / 2), control: q[i]) }
            p.addLine(to: CGPoint(x: q[q.count - 1].x, y: r.height + 4)); p.closeSubpath()
        }
    }

    // MARK: Kody

    /// La tabla, en unidades de la tabla (Kody mide 136 de ancho).
    static let tabla = Path { p in
        p.move(to: CGPoint(x: -112, y: -8))
        p.addQuadCurve(to: CGPoint(x: 104, y: -8), control: CGPoint(x: 0, y: 14))
        p.addQuadCurve(to: CGPoint(x: 126, y: -28), control: CGPoint(x: 130, y: -18))
        p.addQuadCurve(to: CGPoint(x: -100, y: -22), control: CGPoint(x: 60, y: -12))
        p.addQuadCurve(to: CGPoint(x: -112, y: -8), control: CGPoint(x: -124, y: -22))
        p.closeSubpath()
    }
    private static func elipse(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - a, y: y - b, width: 2 * a, height: 2 * b)) }

    /// Kody de pie en su tabla, con la base en `en` y `ancho` puntos de cuerpo. La cara, con las medidas de kody.js.
    static func surfista(_ c: GraphicsContext, en: CGPoint, ancho: CGFloat, giro: CGFloat) {
        var c = c
        c.translateBy(x: en.x, y: en.y); c.rotate(by: .radians(giro)); c.scaleBy(x: ancho / 136, y: ancho / 136)
        c.fill(tabla, with: .color(crema))
        let k = ancho / 454, lw = max(4.6, 1.2 / k)
        c.translateBy(x: 0, y: -10); c.scaleBy(x: 136 / 454, y: 136 / 454); c.translateBy(x: -227, y: -450)
        for x in [170.0, 282] { c.fill(elipse(x, 446, 46, 28), with: .color(azul)) }
        for x in [196.8, 287.6] { c.fill(elipse(x, 13, 13, 13), with: .color(azul)) }
        c.fill(KodyPiezas.cuerpo, with: .color(azul))
        let negro = GraphicsContext.Shading.color(.black)
        for x in [215.0, 269] {
            var o = c
            o.clip(to: Path(CGRect(x: x - 40, y: 118.8, width: 80, height: 60)))
            o.fill(elipse(x, 142.2, 23.2, 23.2), with: .color(.white))
            o.fill(elipse(x + 0.45 * 8.8, 142.2 + 0.2 * 8.8, 16.2, 16.2), with: negro)
            c.stroke(Path { p in p.addArc(center: CGPoint(x: x, y: 124), radius: 20, startAngle: .radians(.pi * 1.17), endAngle: .radians(.pi * 1.83), clockwise: false) }, with: negro, style: StrokeStyle(lineWidth: lw, lineCap: .round))
        }
        for x in [233.6, 243.4] { c.fill(Path(CGRect(x: x, y: 184, width: 6.8, height: 21)), with: .color(.white)) }
        c.stroke(Path { p in p.move(to: CGPoint(x: 232, y: 162)); p.addLine(to: CGPoint(x: 251, y: 162)); p.move(to: CGPoint(x: 241.7, y: 162)); p.addLine(to: CGPoint(x: 241.7, y: 183)) }, with: negro, lineWidth: lw * 1.15)
        c.stroke(Path { p in p.move(to: CGPoint(x: 200, y: 172)); p.addQuadCurve(to: CGPoint(x: 282, y: 176), control: CGPoint(x: 238, y: 196)) }, with: negro, style: StrokeStyle(lineWidth: lw * 1.1, lineCap: .round))
    }
}

extension Color {
    init(hex: Int) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// La voz de hace un rato, para que la ola la lleve a lo ancho. Se suaviza con pesos en campana: así las crestas salen redondas.
final class Historia {
    static let dt = 1.0 / 30, sigma = 0.15, largo = 72            // 2,4 s
    /// Lo que recorre la ola en un segundo, en puntos: con esto y `sigma`, ninguna cresta baja de unos 20 puntos de radio.
    static let paso = 200.0
    private var v = [SIMD2<Float>](repeating: .zero, count: largo), t: Double?

    func poner(_ ahora: Double, _ x: SIMD2<Float>) {
        let n = t.map { Int((ahora - $0) / Historia.dt) } ?? 0
        if t == nil || n < 0 || n >= Historia.largo { v = [SIMD2<Float>](repeating: t == nil ? .zero : x, count: Historia.largo); t = ahora }
        else if n > 0 { v.removeLast(n); v.insert(contentsOf: repeatElement(x, count: n), at: 0); t! += Double(n) * Historia.dt }
        v[0] = x; visto = ahora
    }
    private var visto = 0.0
    /// La de hace `s` segundos.
    static func suave(_ s: Double, _ en: (Double) -> SIMD2<Float>) -> SIMD2<Float> {
        var suma = SIMD2<Float>.zero, peso: Float = 0
        for k in -14...14 {        // al mismo paso que se guarda: con otro, los golpes salen en escalones
            let d = Double(k) * dt, w = Float(exp(-d * d / (2 * sigma * sigma)))
            suma += w * en(max(0, s + d)); peso += w
        }
        return suma / peso
    }
    func hace(_ s: Double) -> SIMD2<Float> {
        let p = min(Double(Historia.largo - 2), max(0, (s - (visto - (t ?? visto))) / Historia.dt)), i = Int(p), q = Float(p - Double(i))
        return v[i] + (v[i + 1] - v[i]) * q
    }
}

/// La escena de arriba. La capa de atrás (naranja, con Kody) la mueve la reunión; la de delante, tu micro. Solo anda mientras se
/// graba y se ve, y con «Reducir movimiento» se queda quieta.
struct Escena: View {
    var mac = false               // grabando el sonido del Mac: un portátil junto al sol
    var reunion: Float = 0, tu: Float = 0
    var ms: Int?                  // grabando: el tiempo dentro del sol
    var anda = false
    var alto: CGFloat = 170
    var etiquetas = false         // grabando con los niveles: se cuentan a quien no los ve
    var conTu = true
    var muestra: ((Double) -> SIMD2<Float>)?        // láminas: la voz (reunión, tú) de hace tantos segundos
    var ya: Historia?                               // láminas: una historia ya llena, la que se usa en marcha
    @Environment(\.accessibilityReduceMotion) private var quieto
    @State private var historia = Historia()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !anda || quieto)) { reloj in
            let t = anda && !quieto ? reloj.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000) : 0.8
            let ahora = reloj.date.timeIntervalSinceReferenceDate
            Canvas { c, r in
                let x = SIMD2<Float>(reunion, tu)
                if anda && !quieto { historia.poner(ahora, x) }
                let voz: (Double) -> SIMD2<Float> = muestra ?? ya.map { h in { h.hace($0) } } ?? (anda && !quieto ? { historia.hace($0) } : { _ in x })
                pintar(c, r, CGFloat(t), voz)
            }
        }
        .frame(height: alto)
        .background(Ola.ambar)
        .overlay(alignment: .top) { dentro.frame(width: 130, height: 92).padding(.top, 2) }
        .clipped()
        .accessibilityElement(children: .contain)
        .overlay {
            if etiquetas {
                VStack(spacing: 0) {
                    nivel("Meeting", reunion)
                    if conTu { nivel("Your mic", tu) }
                }
            }
        }
    }
    private func nivel(_ n: String, _ v: Float) -> some View {
        Color.clear.accessibilityElement().accessibilityLabel("\(n) level").accessibilityValue("\(Int(v * 100)) percent")
    }

    @ViewBuilder private var dentro: some View {
        VStack(spacing: -4) {
            if let ms {
                let s = ms / 1000
                if s >= 3600 { Text("\(s / 3600) h").font(Ola.letra(19, fuerte: true)).foregroundStyle(Ola.rojo) }
                Text(String(format: "%02d:%02d", s / 60 % 60, s % 60)).font(Ola.letra(s >= 3600 ? 34 : 40, fuerte: true)).monospacedDigit()
                    .accessibilityLabel("Recording time").accessibilityValue(duracion(ms))
            } else {
                Text("Minutes").font(Ola.letra(30, fuerte: true))
            }
        }
        .foregroundStyle(Ola.tinta)
    }

    private func pintar(_ c: GraphicsContext, _ r: CGSize, _ t: CGFloat, _ voz: (Double) -> SIMD2<Float>) {
        let h = r.height, proa = r.width - min(62, r.width * 0.2)
        // la voz suavizada cada 1/30 s; la de ahora va debajo de Kody y lo de antes se aleja hacia la izquierda
        // la ganancia (con habla normal se tiene que notar) y el tope van antes de suavizar, o el tope dejaría una esquina
        let suave = (0..<72).map { i in Historia.suave(Double(i) * Historia.dt) { simd_clamp(voz($0) * 1.3, SIMD2<Float>.zero, SIMD2<Float>(1, 1)) } }
        func env(_ x: CGFloat, _ canal: Int) -> CGFloat {
            // como en el Kode: hacia la izquierda de Kody llega lo de antes, y a su derecha va lo de ahora; el paso, sin esquina
            let d = ((Double((proa - x) * (proa - x)) + 28 * 28).squareRoot() + Double(proa - x)) / 2
            let p = min(70, max(0, d / Historia.paso / Historia.dt)), i = Int(p), q = Float(p - Double(i))
            let v = suave[i][canal] + (suave[i + 1][canal] - suave[i][canal]) * q
            return CGFloat(v)
        }
        c.fill(Path(ellipseIn: CGRect(x: r.width / 2 - 68, y: -12, width: 136, height: 136)), with: .color(Ola.crema))
        let atras = { (x: CGFloat) in h - 42 - 28 * env(x, 0) - 4 * sin(x * 0.028 + t * 2.1) - 1.5 * sin(x * 0.055 - t * 3) }
        c.fill(Ola.mar(r, atras), with: .color(Ola.naranja))
        if mac { portatil(c, CGPoint(x: r.width / 2 - 108, y: h - 84)) }
        let x = proa
        Ola.surfista(c, en: CGPoint(x: x, y: atras(x) + 4), ancho: 62, giro: atan2(atras(x + 18) - atras(x - 18), 36) * 0.8)
        c.fill(Ola.mar(r) { x in h - 24 - 11 * env(x, 0) - 4 * sin(x * 0.022 - t * 1.4 + 2) }, with: .color(Ola.vino))
        c.fill(Ola.mar(r) { x in h - 9 - 26 * env(x, 1) - 4 * sin(x * 0.034 + t * 2.7 + 4) }, with: .color(Ola.rojo))
    }
}

/// Un portátil de colores planos, con una ola en la pantalla. `en`: el centro de su base.
private func portatil(_ c: GraphicsContext, _ en: CGPoint) {
    var c = c
    c.translateBy(x: en.x, y: en.y)
    c.fill(Path(roundedRect: CGRect(x: -27, y: -38, width: 54, height: 36), cornerRadius: 5), with: .color(Ola.tinta))
    c.fill(Path(CGRect(x: -23, y: -34, width: 46, height: 28)), with: .color(Ola.crema))
    var ola = Path()
    ola.move(to: CGPoint(x: -17, y: -20))
    ola.addCurve(to: CGPoint(x: 0, y: -20), control1: CGPoint(x: -11, y: -32), control2: CGPoint(x: -6, y: -8))
    ola.addCurve(to: CGPoint(x: 17, y: -20), control1: CGPoint(x: 6, y: -32), control2: CGPoint(x: 11, y: -8))
    c.stroke(ola, with: .color(Ola.rojo), style: StrokeStyle(lineWidth: 4, lineCap: .round))
    c.fill(Path(roundedRect: CGRect(x: -35, y: -2, width: 70, height: 6), cornerRadius: 3), with: .color(Ola.tinta))
}

/// Una franja de ola: para el pie y para lo alto de Ajustes.
struct Franja: View {
    var fondo: Color, capas: [Color]
    var arriba: CGFloat?          // dónde empieza la primera, si no se reparten
    var body: some View {
        Canvas { c, r in
            for (i, color) in capas.enumerated() {
                let base = arriba ?? r.height * CGFloat(i + 1) / CGFloat(capas.count + 1), k = CGFloat(i)
                c.fill(Ola.mar(r) { x in base + min(4, r.height / 8) * sin(x * 0.03 + k * 2.2) }, with: .color(color))
            }
        }
        .background(fondo).accessibilityHidden(true)
    }
}

// MARK: - Botones y tarjetas

/// Píldora ámbar (la principal) o crema, con texto tinta.
struct Pildora: ButtonStyle {
    var principal = false
    var borde = false             // sobre crema, la crema no se ve sin él
    var ancha = true
    @Environment(\.isEnabled) private var si
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Ola.letra(principal ? 17 : 14, fuerte: principal)).foregroundStyle(Ola.tinta)
            .padding(.vertical, principal ? 9 : 7).padding(.horizontal, 18).frame(maxWidth: ancha ? .infinity : nil)
            .background {        // el borde, como una píldora tinta debajo: un trazo dejaba picos en las puntas
                if borde { Capsule().fill(Ola.tinta) }
                Capsule().fill(si ? (principal ? (c.isPressed ? Color(hex: 0xE9A300) : Ola.ambar) : (c.isPressed ? Color(hex: 0xF3DFB8) : Ola.crema)) : Color(hex: 0xF0D9AE)).padding(borde ? 1.5 : 0)
            }
            .contentShape(Capsule())
    }
}

struct Tarjeta: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(Ola.tinta).padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Ola.crema, in: RoundedRectangle(cornerRadius: 14))
    }
}

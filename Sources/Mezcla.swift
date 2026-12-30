// SPDX-License-Identifier: GPL-3.0-or-later
//
// De lo que dan las tarjetas de sonido a un solo hilo a 16 kHz: remuestreo, las dos fuentes en el mismo reloj, eco, nivel y límite.

import Accelerate
import Foundation

func ahoraUs() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1000 }

// MARK: - A 16 kHz

/// Cualquier frecuencia a 16 kHz con un seno cardinal por fases: plano hasta 7 kHz y a menos de -65 dB desde 8,2. La razón se puede
/// mover una pizca para seguir al reloj del Mac sin saltos.
final class Remuestreo {
    private static let FASES = 256
    private let semi: Int                // muestras de entrada a cada lado
    private let tabla: [Float]           // (FASES + 1) filtros seguidos
    private let paso: Double
    private var buf: [Float]
    private var pos: Double
    /// Dónde cae la próxima muestra que salga respecto a la próxima que entre, en muestras de salida (0 al principio, luego negativo).
    var proxima: Double { (pos - Double(buf.count)) / paso }

    init(hz: Double) {
        paso = hz / Double(HZ)
        let r = max(1, paso)
        semi = Int((32 * r).rounded(.up))
        let n = semi * 2
        let fc = min(7600, hz * 0.475) / hz          // ciclos por muestra de entrada
        let beta = 7.0
        func i0(_ x: Double) -> Double {
            var s = 1.0, t = 1.0, k = 1.0
            while t > 1e-12 * s { t *= (x / (2 * k)) * (x / (2 * k)); s += t; k += 1 }
            return s
        }
        let base = i0(beta)
        var t = [Float](repeating: 0, count: (Self.FASES + 1) * n)
        for f in 0...Self.FASES {
            let frac = Double(f) / Double(Self.FASES)
            var suma = 0.0
            var h = [Double](repeating: 0, count: n)
            for i in 0..<n {
                let x = Double(i - semi + 1) - frac
                let u = x / Double(semi)
                let v = abs(u) >= 1 ? 0 : i0(beta * (1 - u * u).squareRoot()) / base
                h[i] = (x == 0 ? 2 * fc : sin(2 * .pi * fc * x) / (.pi * x)) * v
                suma += h[i]
            }
            for i in 0..<n { t[f * n + i] = Float(h[i] / suma) }
        }
        tabla = t
        buf = [Float](repeating: 0, count: semi - 1)     // la primera salida cae en la primera entrada
        pos = Double(semi - 1)
    }

    func pasar(_ x: [Float], ajuste: Double = 0) -> [Float] {
        buf.append(contentsOf: x)
        let n = semi * 2, p = paso / (1 + ajuste)
        var out = [Float]()
        out.reserveCapacity(Int(Double(x.count) / p) + 2)
        buf.withUnsafeBufferPointer { b in
            tabla.withUnsafeBufferPointer { t in
                while true {
                    let i = Int(pos), ini = i - semi + 1
                    if ini + n > b.count { break }
                    let ff = (pos - Double(i)) * Double(Self.FASES)
                    let f = Int(ff), a = Float(ff - Double(f))
                    var v0: Float = 0, v1: Float = 0
                    vDSP_dotpr(b.baseAddress! + ini, 1, t.baseAddress! + f * n, 1, &v0, vDSP_Length(n))
                    vDSP_dotpr(b.baseAddress! + ini, 1, t.baseAddress! + (f + 1) * n, 1, &v1, vDSP_Length(n))
                    out.append(v0 + (v1 - v0) * a)
                    pos += p
                }
            }
        }
        let sobra = min(Int(pos) - semi + 1, buf.count)
        if sobra > 0 { buf.removeFirst(sobra); pos -= Double(sobra) }
        return out
    }
}

// MARK: - Una fuente en el reloj de la grabación

/// Un anillo de 2 s donde cada muestra tiene su sitio según la hora a la que se oyó. Si el reloj de la tarjeta corre distinto se
/// corrige estirando (como mucho un 0,2 %); si hay un salto (cambio de auriculares) queda silencio en el hueco y lo demás en su sitio.
final class Pista: @unchecked Sendable {
    static let N = 32768
    private var d = [Float](repeating: 0, count: N)
    private var fin: Int64 = -1                 // la siguiente posición que toca escribir
    private var res: Remuestreo?
    private var hz = 0.0
    private var desfase = 0.0, medio = 0.0
    private let l = NSLock()
    private(set) var bloques = 0
    private(set) var pico: Float = 0            // de siempre: 0 exacto es que no llega nada
    private(set) var saltos = 0
    private var conAlgo = 0                     // bloques que traían algo distinto de cero
    let margen: Double                          // us: lo más tarde que puede llegar algo y entrar a tiempo

    init(margen: Double) { self.margen = margen }

    /// `x` mono a `hz`; `t0` es la hora (us) de su primera muestra.
    func meter(_ x: [Float], hz: Double, t0: Double, ahora: Double = ahoraUs()) {
        guard !x.isEmpty else { return }
        l.lock(); defer { l.unlock() }
        if res == nil || hz != self.hz { res = Remuestreo(hz: hz); self.hz = hz; fin = -1; desfase = 0 }
        let tarde = ahora - (t0 + desfase + Double(x.count) / hz * 1e6)
        if tarde > margen { desfase += tarde - margen * 0.6 }        // unos auriculares lentos: se aceptan como son
        let quiere = (t0 + desfase) * Double(HZ) / 1e6 + res!.proxima
        if fin < 0 { fin = Int64(quiere.rounded()); medio = quiere - Double(fin) }
        var e = quiere - medio - Double(fin)                          // la media muestra del redondeo se queda, no se persigue
        if abs(e) > 480 {                                             // más de 30 ms: es un salto, no deriva
            let nuevo = Int64(quiere.rounded())
            if nuevo > fin { borrar(fin, Int(min(nuevo - fin, Int64(Self.N)))) }
            fin = nuevo; e = 0; saltos += 1
        }
        let y = res!.pasar(x, ajuste: max(-0.002, min(0.002, e / 32000)))
        if y.contains(where: { $0 != 0 }) { conAlgo += 1 }
        for v in y {
            d[Int(fin & Int64(Self.N - 1))] = v
            fin += 1
            pico = max(pico, abs(v))
        }
        bloques += 1
    }

    private func borrar(_ desde: Int64, _ n: Int) { for k in 0..<max(0, n) { d[Int((desde + Int64(k)) & Int64(Self.N - 1))] = 0 } }

    /// Lo que se oyó desde `p`; lo que no ha llegado es silencio.
    func leer(_ p: Int64, _ n: Int) -> [Float] {
        l.lock(); defer { l.unlock() }
        var out = [Float](repeating: 0, count: n)
        guard fin >= 0 else { return out }
        for k in 0..<n {
            let q = p + Int64(k)
            if q < fin && q >= fin - Int64(Self.N) { out[k] = d[Int(q & Int64(Self.N - 1))]; }
        }
        return out
    }

    /// La fuente se ha ido (otros auriculares): lo que venga después empieza de nuevo en su hora.
    func cortar() {
        l.lock(); defer { l.unlock() }
        if fin >= 0 { borrar(fin, Self.N / 2) }
        res = nil
    }

    var estado: (bloques: Int, pico: Float) { l.lock(); defer { l.unlock() }; return (bloques, pico) }
    var sonoras: Int { l.lock(); defer { l.unlock() }; return conAlgo }
}

// MARK: - El eco de los altavoces

/// Si la reunión suena por los altavoces, el micro la vuelve a oír y saldría doble. Lo que sonó se conoce (es la otra fuente), así que:
///   1. se mira si está dentro del micro y con cuánto retraso, comparando las dos formas de onda (correlación con la fase). Dos
///      voces distintas no se parecen nunca así, por mucho que hablen a la vez: con auriculares no actúa y el micro sale intacto;
///   2. si está, se aprende cuánto vuelve en cada banda y se baja solo eso.
/// No resta la onda, baja bandas: aguanta que se cambie el volumen o se mueva el Mac, y no toca la salida ni usa el modo de voz de macOS.
final class SinEco {
    static let H = 256                                  // el paso: 16 ms. Lo que sale es lo que entró el paso anterior
    private static let G = 16384                        // la comparación: 1 s de lo que sonó contra 0,5 s de micro
    private let N = 512, B = 40
    private let fwd = vDSP_DFT_zop_CreateSetup(nil, 512, .FORWARD)!, inv = vDSP_DFT_zop_CreateSetup(nil, 512, .INVERSE)!
    private let fG = vDSP_DFT_zop_CreateSetup(nil, 16384, .FORWARD)!, iG = vDSP_DFT_zop_CreateSetup(nil, 16384, .INVERSE)!
    private var ven = [Float](repeating: 0, count: 512)
    private var antM = [Float](repeating: 0, count: 256), antR = [Float](repeating: 0, count: 256), cola = [Float](repeating: 0, count: 256)
    private var lm = [Float](repeating: 0, count: 16384), lr = [Float](repeating: 0, count: 16384 + 256)
    private var cRe = [Float](repeating: 0, count: 16384), cIm = [Float](repeating: 0, count: 16384)
    private var borde = [Int]()
    private var env: [Float], g: [Float]
    private var mx: [Float], my: [Float], sxx: [Float], sxy: [Float], peso: Float = 0
    private var pasos = 0, sin = 0
    private(set) var retraso = 0                        // muestras entre lo que suena y lo que oye el micro
    private(set) var activo = false
    /// dB: cuánto de la reunión vuelve por el micro.
    var acoplo: Float {
        guard activo else { return -80 }
        var a: Float = 0, b: Float = 0
        for k in 5..<30 { a += sxy[k] / max(sxx[k], 1e-12) * mx[k]; b += mx[k] }
        return 20 * log10(max(1e-4, a / max(b, 1e-9)))
    }

    init() {
        for i in 0..<512 { ven[i] = Float((0.5 - 0.5 * cos(2 * .pi * (Double(i) + 0.5) / 512)).squareRoot()) }
        // bandas estrechas abajo y anchas arriba
        borde = (0...40).map { k in Int((256.0 * (pow(10, Double(k) / 40 * 1.3) - 1) / (pow(10, 1.3) - 1)).rounded()) }
        for k in 1...40 where borde[k] <= borde[k - 1] { borde[k] = borde[k - 1] + 1 }
        borde[40] = 257
        let z = [Float](repeating: 0, count: 40)
        env = z; mx = z; my = z; sxx = z; sxy = z
        g = [Float](repeating: 1, count: 40)
    }
    deinit { for s in [fwd, inv, fG, iG] { vDSP_DFT_DestroySetup(s) } }

    /// Cada 64 ms: ¿está lo que ha sonado dentro del micro? Un pico claro en la correlación dice que sí, y dónde.
    private func buscar() {
        let G = Self.G
        var e: Float = 0
        lr.withUnsafeBufferPointer { vDSP_measqv($0.baseAddress! + 256 + 4096, 1, &e, vDSP_Length(G - 4096)) }
        guard e > 1e-6 else { return }                  // no suena nada: lo que se sabía sigue valiendo
        let z = [Float](repeating: 0, count: G)
        var mr = z, mi = z, rr = z, ri = z
        var m2 = lm; for i in 0..<(G / 2) { m2[i] = 0 }
        vDSP_DFT_Execute(fG, m2, z, &mr, &mi)
        vDSP_DFT_Execute(fG, Array(lr[256...]), z, &rr, &ri)
        for k in 200..<4000 {                           // de 200 a 3900 Hz; el resto a cero
            let a = mr[k] * rr[k] + mi[k] * ri[k], b = mi[k] * rr[k] - mr[k] * ri[k], n = (a * a + b * b).squareRoot() + 1e-9
            cRe[k] = cRe[k] * 0.92 + a / n * 0.08; cIm[k] = cIm[k] * 0.92 + b / n * 0.08
        }
        var y = z, yi = z
        vDSP_DFT_Execute(iG, cRe, cIm, &y, &yi)
        var pico: Float = 0, en = 0, suma: Float = 0
        for k in 0..<7000 { let v = y[k] * y[k] + yi[k] * yi[k]; suma += v; if v > pico { pico = v; en = k } }
        let claro = pico / (suma / 7000 + 1e-12)
        if claro > (activo && abs(en - retraso) < 200 ? 30 : 60) {
            if !activo || abs(en - retraso) > 200 { peso = 0; for b in 0..<B { mx[b] = 0; my[b] = 0; sxx[b] = 0; sxy[b] = 0 } }
            if abs(en - retraso) > 32 || !activo { retraso = en }
            activo = true; sin = 0
        } else { sin += 1; if sin > 60 { activo = false } }     // unos 4 s sonando sin volver: se han puesto los auriculares
    }

    private func espectro(_ a: [Float], _ b: [Float]) -> ([Float], [Float]) {
        var x = [Float](repeating: 0, count: N)
        for i in 0..<256 { x[i] = a[i] * ven[i]; x[i + 256] = b[i] * ven[i + 256] }
        let z = [Float](repeating: 0, count: N)
        var re = z, im = z
        vDSP_DFT_Execute(fwd, x, z, &re, &im)
        return (re, im)
    }
    private func bandas(_ s: ([Float], [Float])) -> [Float] {
        (0..<B).map { b in
            var p: Float = 0
            for k in borde[b]..<borde[b + 1] { p += s.0[k] * s.0[k] + s.1[k] * s.1[k] }
            return (p / Float(borde[b + 1] - borde[b])).squareRoot()
        }
    }

    func pasar(_ mic: [Float], _ ref: [Float]) -> [Float] {
        lm.removeFirst(256); lm.append(contentsOf: mic)
        lr.removeFirst(256); lr.append(contentsOf: ref)
        pasos += 1
        if pasos % 4 == 0 { buscar() }
        let fin = lr.count - retraso, r = Array(lr[(fin - 256)..<fin])          // lo que sonó, a la hora a la que lo oye el micro
        var sm = espectro(antM, mic)
        let pm = bandas(sm), pr = bandas(espectro(antR, r))
        antM = mic; antR = r
        if activo {
            // cuánto vuelve: la pendiente entre las dos envolventes. La voz de uno, que va por su cuenta, no la mueve
            var suena = false
            for b in 0..<B where pr[b] > 0.02 { suena = true }
            if suena || peso > 0 {
                let a = max(0.004, 1 / (peso + 1)); peso += 1
                for b in 0..<B {
                    let dx = pr[b] - mx[b], dy = pm[b] - my[b]
                    mx[b] += a * dx; my[b] += a * dy
                    sxx[b] += a * (dx * (pr[b] - mx[b]) - sxx[b]); sxy[b] += a * (dx * (pm[b] - my[b]) - sxy[b])
                }
            }
        }
        for b in 0..<B {
            env[b] = max(env[b] * 0.72, pr[b])                                  // la cola de la sala: unos 340 ms hasta -60 dB
            var v: Float = 1
            if activo && peso > 12 {
                let eco = env[b] * max(0, sxy[b] / max(sxx[b], 1e-9)) * 2.0     // con 6 dB de más: mejor corto que doble
                let q = eco / max(pm[b], 1e-6)
                v = max(0.04, 1 - q * q)
            }
            g[b] = v < g[b] ? v : g[b] + (v - g[b]) * 0.5
        }
        // la ganancia va de una banda a otra sin escalones
        var gk = [Float](repeating: 1, count: 257)
        for b in 0..<B {
            let c0 = Float(borde[b] + borde[b + 1] - 1) / 2
            let c1 = b + 1 < B ? Float(borde[b + 1] + borde[b + 2] - 1) / 2 : 256
            for k in Int(c0)...max(Int(c0), min(256, Int(c1))) {
                let a = c1 > c0 ? max(0, min(1, (Float(k) - c0) / (c1 - c0))) : 0
                gk[k] = g[b] * (1 - a) + (b + 1 < B ? g[b + 1] : g[b]) * a
            }
        }
        for k in 0..<Int(Float(borde[0] + borde[1] - 1) / 2) { gk[k] = g[0] }
        for k in 0...256 {
            sm.0[k] *= gk[k]; sm.1[k] *= gk[k]
            if k > 0 && k < 256 { sm.0[N - k] = sm.0[k]; sm.1[N - k] = -sm.1[k] }
        }
        var y = [Float](repeating: 0, count: N), yi = y
        vDSP_DFT_Execute(inv, sm.0, sm.1, &y, &yi)
        var out = [Float](repeating: 0, count: 256)
        for i in 0..<256 {
            out[i] = cola[i] + y[i] * ven[i] / Float(N)
            cola[i] = y[i + 256] * ven[i + 256] / Float(N)
        }
        return out
    }
}

// MARK: - Los dos lados a un nivel parecido

/// Lleva la voz de un lado hacia -23 dBFS, despacio, y solo aprende cuando hay voz: el silencio no se sube.
final class Nivelado {
    private var voz: Float = -23, fondo: Float = -70, n = 0
    private var db: Float = 0, k: Float = 1
    func pasar(_ x: [Float]) -> [Float] {
        var e: Float = 0
        vDSP_measqv(x, 1, &e, vDSP_Length(x.count))
        let l = 10 * log10(e + 1e-10)
        fondo = l < fondo ? fondo + (l - fondo) * 0.3 : fondo + 0.02
        if l > -52 && l > fondo + 10 && l > voz - 18 {
            n += 1
            voz += (l - voz) * (n < 60 ? 0.12 : 0.015)
        } else if l > -52 && l > fondo + 10 { voz -= 0.03 }       // alguien que habla mucho más bajo: se le acaba oyendo
        let quiere = max(-12, min(18, -23 - voz))
        db += max(-0.10, min(0.05, quiere - db))                   // 6 dB/s al bajar, 3 al subir
        let k1 = pow(10, db / 20)
        var out = x
        var ini = k, inc = (k1 - k) / Float(x.count)
        vDSP_vrampmul(x, 1, &ini, &inc, &out, 1, vDSP_Length(x.count))
        k = k1
        return out
    }
}

/// Un techo a -1 dBFS mirando 5 ms por delante: dos voces a la vez no recortan ni rascan.
final class Techo {
    static let D = 80
    private var linea = [Float](repeating: 0, count: 80)
    private var g: Float = 1
    func pasar(_ x: [Float]) -> [Float] {
        let todo = linea + x, techo: Float = 0.89
        var out = [Float](repeating: 0, count: x.count)
        for i in 0..<x.count {
            var m: Float = 0
            todo.withUnsafeBufferPointer { vDSP_maxmgv($0.baseAddress! + i, 1, &m, vDSP_Length(Self.D + 1)) }
            let q = m > techo ? techo / m : 1
            g = q < g ? g + (q - g) * 0.06 : g + (1 - g) * 0.0006
            out[i] = max(-0.99, min(0.99, todo[i] * min(g, 1)))
        }
        linea = Array(todo.suffix(Self.D))
        return out
    }
}

// MARK: - La mezcla

final class Mezclador {
    static let RETRASO = 90_000.0                // us: con la trama y el cable, los 100 ms que el Kode da por hechos (MX_RETRASO_US)
    let reunion: Pista?, micro: Pista?
    private let plano: Bool
    private let eco = SinEco(), nR = Nivelado(), nM = Nivelado(), techo = Techo()
    private var p: Int64
    private(set) var nivelR: Float = 0, nivelM: Float = 0
    var acoplo: Float { eco.acoplo }
    var quitaEco: Bool { eco.activo }

    init(reunion: Pista?, micro: Pista?, plano: Bool = false) {
        self.reunion = reunion; self.micro = micro; self.plano = plano
        p = Int64((ahoraUs() - Self.RETRASO) * Double(HZ) / 1e6)
    }

    /// Lo que ya toca, de 16 en 16 ms.
    func sacar() -> [Int16] {
        var out = [Int16]()
        let H = SinEco.H
        let hasta = Int64((ahoraUs() - Self.RETRASO) * Double(HZ) / 1e6)
        while p + Int64(H) <= hasta {
            var suma = [Float](repeating: 0, count: H)
            let r = reunion?.leer(p, H)
            // el quitaecos devuelve el paso anterior: se le da el siguiente y todo queda a la misma hora
            let mr = plano ? micro?.leer(p, H) : micro.map { eco.pasar($0.leer(p + Int64(H), H), reunion?.leer(p + Int64(H), H) ?? suma) }
            if let r { let y = plano ? r : nR.pasar(r); vDSP_vadd(suma, 1, y, 1, &suma, 1, vDSP_Length(H)); nivelR = Self.medidor(r, nivelR) }
            if let m = mr { let y = plano ? m : nM.pasar(m); vDSP_vadd(suma, 1, y, 1, &suma, 1, vDSP_Length(H)); nivelM = Self.medidor(m, nivelM) }
            for v in plano ? suma : techo.pasar(suma) { out.append(Int16(max(-32768, min(32767, (v * 32767).rounded())))) }
            p += Int64(H)
        }
        return out
    }

    /// 0...1 para la pantalla: sube al momento y baja con calma.
    static func medidor(_ x: [Float], _ antes: Float) -> Float {
        var m: Float = 0
        vDSP_maxmgv(x, 1, &m, vDSP_Length(x.count))
        let v = max(0, min(1, (20 * log10(m + 1e-7) + 55) / 50))
        return max(v, antes - 0.03)
    }
}

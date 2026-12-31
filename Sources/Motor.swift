// SPDX-License-Identifier: GPL-3.0-or-later
//
// El hilo que habla con el Kode. En reposo solo escucha; manda audio cuando la persona graba (aquí o con el botón del Kode).

import Foundation

enum ConKode: Equatable {
    case ninguno, elegir, enUso, mirando, sinRespuesta
    case otraApp                 // el Kode contesta, pero Minutes no está abierta
    case viejo                   // Minutes 0.0.1: graba si se empieza aquí, pero no sabe avisar ni seguir sola
    case listo
}
enum Grabando: Equatable { case no, abriendo, conMicro, conMac, cerrando }

enum Aviso: Equatable {
    case guardada, paradaEnKode, tarjetaLlena, falloTarjeta, sigueEnKode, desenchufadoSigue, desenchufadoGuardado, dormido
    case sinMinutes, noDisponible, sinAudio, noContesta, enUso, faltaPermiso
}

struct Ajustes: Equatable {
    var conMicro = true          // se quiere el micro y macOS lo da
    var quiereMicro = true       // se quiere, lo dé o no: la voz del Kode no necesita el permiso
    var microUid: String?
    var escuchar = true          // al pulsar el botón azul, el audio del Mac
    var kode: String?
    var biblioteca: URL?         // dónde se copian las grabaciones; nil: no se copian
    var catalogar = false        // el agente
    var permitido = true         // la bienvenida está hecha: sin eso no se contesta al Kode

    /// El micro es un extra: su permiso decide si va en la mezcla, nunca si se graba lo que suena en el Mac.
    static func permisos(hecho: Bool, quiereMicro: Bool, micro: Permiso) -> (conMicro: Bool, permitido: Bool) { (quiereMicro && micro == .si, hecho) }
}

struct Estado: Equatable {
    var kodes = [KodeUsb]()
    var kode = ConKode.ninguno
    var grabando = Grabando.no
    var ms = 0
    var reunion: Float = 0, tu: Float = 0
    var conMicro = false         // lo que se está grabando del Mac lleva también el micro
    var vozKode = false          // tu voz la pone el micro del Kode (grabando, o en reposo: la pondrá)
    var reunionMuda = false      // ni una muestra distinta de cero en toda la sesión
    var micMudo = false
    var sinSonido = false        // 8 s sin que llegue nada del Mac, con algo sonando en él
    var quitaEco = false
    var adpcm = false
    var aviso: Aviso?
    var bajada: Bajada?          // copiando grabaciones al Mac
    var catalogando = false
    var sinSitio = false         // al Mac no le cabe la siguiente
}

struct Medidas { var tramas = 0, bytes = 0, colaMax = 0, enVueloMax = 0, segundos = 0.0; var acoplo: Float = 0; var formato = "" }

final class Motor {
    enum Pedido { case grabar, cambiar, parar, irse(DispatchSemaphore), adios(DispatchSemaphore) }

    var alCambiar: ((Estado) -> Void)?
    var carpetaCopia: (() -> CopiaWav?)?
    /// Pruebas: de dónde sale el audio en vez de las tarjetas de sonido, y un puerto fijo.
    var fuentes: ((Ajustes) -> (Mezclador, () -> Bool, () -> Void)?)?
    var puertoFijo: String?
    var soloAdpcm = false
    /// Pruebas: los auriculares, y WAV en el sitio de las tarjetas de sonido.
    var auriculares: () -> Bool = Dispositivos.salidaAuriculares
    var falsas: (mac: (Pista) -> SonidoDelMac, mic: (Pista) -> EntradaDeVoz)?
    /// El Kode ha dicho «can voice» en esta conexión.
    private var sabe = false, tSalida = Date.distantPast
    /// Pruebas: si hay algo sonando en el Mac.
    var sonando: () -> Bool = sonandoEnElMac
    private var tSonando = Date.distantPast, haySonando = false
    var registro: ((String) -> Void)?
    var eco = false
    private(set) var medidas = Medidas()

    private let l = NSLock()
    private var pedidos = [Pedido](), ajustes = Ajustes()
    private var e = Estado(), publicado = Estado()
    private var puerto: Puerto?, usb: KodeUsb?
    private var tKodes = Date.distantPast, tAbrir = Date.distantPast, tSonda = Date.distantPast
    private var faseKode = "idle", faseMs = 0, faseT = Date()
    private var llamado = false
    /// El Mac no llegó a entrar, o se cayó: en los primeros segundos de la grabación se vuelve a intentar solo.
    private var reintentar = false, tReintento = Date.distantPast
    static let PLAZO_MS = 10_000
    private var dormido = false, muerto = false
    private let descarga = Descarga(), catalogo = Catalogo()
    private var biblio: Biblioteca?, menu: Bool?, hayNombres = false, miraCatalogo = false, catalogando = false, tMirada = Date()
    /// Pruebas: las herramientas del agente.
    var herramientas: () -> Herramientas? = { Herramientas.buscar() }
    var copiaAcabada: Bool { l.lock(); defer { l.unlock() }; return descarga.ociosa && menu != nil && !miraCatalogo && !hayNombres && !catalogo.ocupado }

    func pedir(_ p: Pedido) { l.lock(); pedidos.append(p); l.unlock() }
    func poner(_ a: Ajustes) { l.lock(); ajustes = a; l.unlock() }
    private var aj: Ajustes { l.lock(); defer { l.unlock() }; return ajustes }
    private func toma() -> Pedido? { l.lock(); defer { l.unlock() }; return pedidos.isEmpty ? nil : pedidos.removeFirst() }
    func despertar() { l.lock(); dormido = false; l.unlock() }
    private var durmiendo: Bool { l.lock(); defer { l.unlock() }; return dormido }

    func empezar() {
        descarga.registro = { [weak self] in self?.log($0) }
        descarga.alAcabar = { [weak self] in self?.miraCatalogo = true }
        catalogo.registro = { [weak self] in self?.log($0) }
        catalogo.alNombrar = { [weak self] in guard let yo = self else { return }; yo.l.lock(); yo.hayNombres = true; yo.l.unlock() }
        catalogo.alCambiar = { [weak self] v in guard let yo = self else { return }; yo.l.lock(); yo.catalogando = v; yo.l.unlock() }
        let h = Thread { [weak self] in while let yo = self, !yo.muerto { autoreleasepool { yo.vuelta() } } }
        h.qualityOfService = .userInitiated
        h.name = "minutes.kode"
        h.start()
    }

    private func log(_ s: String) { registro?(s) }
    /// Lo que cuenta, al momento; los medidores y el reloj, 20 veces por segundo.
    private var tPub = Date.distantPast
    private func publicar() {
        guard e != publicado, e.grabando != publicado.grabando || e.sinSonido != publicado.sinSonido || e.vozKode != publicado.vozKode || e.kode != publicado.kode || e.aviso != publicado.aviso || Date().timeIntervalSince(tPub) > 0.05 else { return }
        tPub = Date(); publicado = e; alCambiar?(e)
    }

    // MARK: En reposo

    private func vuelta() {
        if durmiendo { usleep(200_000); while let p = toma() { if case .irse(let s) = p { s.signal() }; if case .adios(let s) = p { muerto = true; s.signal() } }; return }
        buscar()
        if let p = puerto {
            p.leer(60)
            atender()
            if !p.vivo { soltar(p.cedido ? .enUso : .mirando) }
            else if p.sobra { if p.tomar().contains(where: { $0.hasPrefix(">ok") || $0.hasPrefix(">err") }) { p.sobra = false; descarga.revisar() } }
            else if e.kode != .listo && Date().timeIntervalSince(tSonda) > 12 { sondear() }
            else if e.kode == .listo && Date().timeIntervalSince(tSonda) > 20 { sondear() }      // y de paso, el Kode sabe que seguimos aquí
        } else { usleep(100_000) }
        // en reposo, si la próxima va a llevar la voz del Kode: para no avisar de un micro que no hará falta
        if e.grabando == .no && Date().timeIntervalSince(tSalida) > 0.5 {
            tSalida = Date()
            let a = aj
            e.vozKode = e.kode == .listo && !soloAdpcm && sabe && vozDelKode(quiereMicro: a.quiereMicro, micUid: a.microUid, kodeSabe: sabe, auriculares: auriculares())
        }
        if case .conMicro = e.grabando { e.ms = faseMs + Int(Date().timeIntervalSince(faseT) * 1000) / 1000 * 1000 }
        while let p = toma() {
            switch p {
            case .grabar: grabar("start")
            case .cambiar: grabar("switch")
            case .parar: reintentar = false; if e.grabando == .conMicro { _ = puerto?.orden("function name=\"mx_stop\"") }
            case .irse(let s): l.lock(); dormido = true; l.unlock(); soltar(.mirando); s.signal()
            case .adios(let s): muerto = true; soltar(.mirando); s.signal()
            }
        }
        if llamado {
            llamado = false
            let a = aj
            if a.escuchar && a.permitido { log("el Kode llama"); grabar("call") } else if a.escuchar { e.aviso = .faltaPermiso; reintentar = true }
        } else if reintentar && e.grabando == .conMicro && e.ms < Motor.PLAZO_MS && e.kode == .listo && puerto != nil && Date() >= tReintento {
            let a = aj
            if a.escuchar && a.permitido { log("otro intento con el Mac"); grabar("retry") }
        }
        copiar()
        publicar()
    }

    // MARK: Las grabaciones, al Mac

    /// Con el Kode en reposo y nada pedido. Cada rato dura como mucho unas décimas: el botón azul espera 3 s.
    private func copiar() {
        let a = aj
        if biblio?.raiz != a.biblioteca { biblio = a.biblioteca.flatMap { Biblioteca($0) }; miraCatalogo = biblio != nil; descarga.olvidar(); if menu != nil { descarga.revisar() } }
        l.lock(); let hn = hayNombres; hayNombres = false; e.catalogando = catalogando; l.unlock()
        e.bajada = descarga.avance
        guard let b = biblio else { return }
        // cada minuto, con el agente encendido: lo que se haya borrado para repetirlo se rehace sin reiniciar la app
        let repaso = !miraCatalogo && a.catalogar && !catalogo.ocupado && Date().timeIntervalSince(tMirada) > 60
        if miraCatalogo || repaso { miraCatalogo = false; tMirada = Date(); catalogo.mirar(b, a.catalogar ? herramientas() : nil, repaso: repaso) }
        guard let p = puerto, p.vivo, e.grabando == .no, faseKode == "idle", e.kode == .listo || e.kode == .otraApp, !p.sobra else { return }
        if menu == nil {
            guard Date().timeIntervalSince(tMenu) > 15 else { return }
            tMenu = Date()
            if e.kode == .listo { menu = false } else if case .ok = p.orden("app_list", espera: 4) { menu = true } else { return }     // otra app: no es nuestra
            descarga.revisar()
        }
        if hn { descarga.hayNombres(b) }
        let sitio = (try? b.raiz.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        e.sinSitio = !descarga.ociosa && sitio < 600_000_000
        if e.sinSitio { return }
        let t0 = Date(), m = menu!
        while !descarga.ociosa && p.vivo {
            let antes = descarga.bytes
            descarga.paso(p, menu: m, b) { [self] in
                e.bajada = descarga.avance; publicar()
                l.lock(); defer { l.unlock() }
                return p.vivo && p.avisos.isEmpty && pedidos.isEmpty && (m || Date().timeIntervalSince(t0) < 0.4)
            }
            if descarga.bytes == antes || !p.avisos.isEmpty || Date().timeIntervalSince(t0) > 0.4 { break }
        }
    }
    private var tMenu = Date.distantPast

    private func soltar(_ k: ConKode) {
        puerto?.cerrar(); puerto = nil
        e.kode = k
        sabe = false; e.vozKode = false
        menu = nil; tMenu = .distantPast; descarga.olvidar()
        tAbrir = Date().addingTimeInterval(k == .enUso ? 3 : 0.5)
        if e.grabando == .conMicro { e.grabando = .no }
    }

    private func buscar() {
        guard Date().timeIntervalSince(tKodes) > 0.7 else { return }
        tKodes = Date()
        e.kodes = puertoFijo.map { [KodeUsb(puerto: $0, serie: "PRUEBA")] } ?? kodesEnchufados()
        let a = aj
        let elegido = e.kodes.first { $0.id == a.kode } ?? (e.kodes.count == 1 ? e.kodes[0] : nil)
        if elegido != usb {
            if puerto != nil { soltar(.mirando) }
            sabe = false; e.vozKode = false
            usb = elegido
            tAbrir = Date().addingTimeInterval(puertoFijo == nil ? 1.2 : 0)       // que acabe de aparecer
            faseKode = "idle"
            if elegido != nil { e.kode = .mirando; if e.aviso != .desenchufadoSigue { e.aviso = nil } }
        }
        guard let u = usb else { e.kode = e.kodes.isEmpty ? .ninguno : .elegir; e.grabando = .no; return }
        if puerto == nil && Date() >= tAbrir { abrir(u) }
    }

    private func abrir(_ u: KodeUsb, forzar: Bool = false) {
        switch Puerto.abrir(u.puerto, forzar: forzar) {
        case .abierto(let p): p.eco = eco; puerto = p; sondear()
        case .enUso: e.kode = .enUso; tAbrir = Date().addingTimeInterval(3)
        case .falla: tAbrir = Date().addingTimeInterval(2)
        }
    }

    /// ¿Está Minutes, y cuál? Se repite de vez en cuando: son dos líneas.
    private func sondear() {
        tSonda = Date()
        guard let p = puerto else { return }
        switch p.orden("function name=\"mx_here\" arg=\"2\"") {
        case .ok: e.kode = .listo
        case .err:
            if case .ok(let f) = p.orden("function_list", espera: 3), f.contains(where: { $0.contains("\"mx_start\"") }) { e.kode = .viejo }
            else { e.kode = .otraApp }
        case .nada:
            guard p.vivo else { break }
            // kodeOS 0.1.6 se queda mudo una de cada dos veces que se abre el puerto, y reabrirlo lo cura. Si no es eso, sin prisa.
            mudas += 1
            if mudas % 4 != 0 { soltar(mudas < 4 ? .mirando : .sinRespuesta); return }
            e.kode = .sinRespuesta
        }
        if e.kode != .sinRespuesta { mudas = 0 }
        atender()
    }

    private var mudas = 0

    private func atender() {
        guard let p = puerto else { return }
        for a in p.avisos {
            let t = a.split(separator: " ")
            switch t.first {
            case "can" where t.count >= 2 && t[1] == "voice": sabe = true
            case "hello": sabe = false; tSonda = .distantPast; e.kode = .mirando; menu = nil; descarga.olvidar(); p.sobra = false
            case "call": llamado = true
            case "rec" where t.count >= 3:
                faseKode = String(t[1]); faseMs = Int(t[2]) ?? 0; faseT = Date()
                if faseKode == "idle" {
                    reintentar = false
                    if e.grabando != .no && menu != nil { descarga.revisar() }          // hay una nueva
                    e.grabando = .no
                    if let v = e.aviso, [.sigueEnKode, .desenchufadoSigue, .dormido, .faltaPermiso, .sinAudio].contains(v) { e.aviso = nil }     // ya no sigue: acabó
                } else { e.grabando = .conMicro; e.ms = faseMs; if e.aviso != .sigueEnKode && e.aviso != .dormido && e.aviso != .faltaPermiso && e.aviso != .sinAudio { e.aviso = nil } }
            default: break
            }
        }
        p.avisos.removeAll()
    }

    // MARK: Grabar

    private func falla(_ a: Aviso) { e.aviso = a; e.grabando = faseKode == "idle" ? .no : .conMicro; publicar() }

    private func grabar(_ modo: String) {
        guard usb != nil else { return }
        // «call» y «retry» no los ha pedido nadie en el Mac: no tocan lo que se ve hasta que salen bien, y si no salen se repiten
        let solo = modo == "call" || modo == "retry"
        reintentar = solo
        catalogo.pausa(true)
        defer { catalogo.pausa(false); miraCatalogo = true; if menu != nil { descarga.revisar() }; tReintento = Date().addingTimeInterval(1.5) }
        if modo != "retry" { e.aviso = nil }
        if !solo { e.grabando = .abriendo; e.ms = 0; publicar() }
        if puerto == nil, let u = usb { abrir(u, forzar: !solo) }
        guard puerto != nil else { return falla(e.kode == .enUso ? .enUso : .noContesta) }
        if e.kode != .listo && e.kode != .viejo { sondear() }
        if modo == "start" && e.kode == .otraApp && !abrirMinutes() { return }
        guard e.kode == .listo || e.kode == .viejo else { return falla(.noContesta) }

        // el sonido primero, que tarda unas décimas; el Kode espera
        let mez: Mezclador, seAcabo: () -> Bool, cerrar: () -> Void, cap: Captura?
        if let f = fuentes {
            guard let r = f(aj) else { return falla(.sinAudio) }
            (mez, seAcabo, cerrar) = r; cap = nil
        } else {
            let a = aj, puede = e.kode == .listo && !soloAdpcm && sabe, auriculares = self.auriculares
            let c = Captura(conMicro: a.conMicro, uid: a.microUid,
                            quiereVoz: { puede && vozDelKode(quiereMicro: a.quiereMicro, micUid: a.microUid, kodeSabe: puede, auriculares: auriculares()) }, falsas: falsas)
            // sin lo que suena en el Mac no hay grabación del Mac, aunque el Kode tenga su micro
            if c.falloMac != nil && (c.vozKode || c.micro == nil || c.falloMic != nil) { c.parar(); return falla(.sinAudio) }
            mez = Mezclador(reunion: c.reunion, micro: c.micro); seAcabo = { false }; cerrar = { c.parar() }; cap = c
        }
        let act = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Recording a meeting")
        defer { cerrar(); ProcessInfo.processInfo.endActivity(act); e.reunion = 0; e.tu = 0; e.sinSonido = false; publicar() }
        let copia = carpetaCopia?()
        defer { copia?.cerrar() }
        puerto?.exclusivo(true)
        defer { puerto?.exclusivo(false) }
        medidas = Medidas(); e.sinSonido = false
        if e.kode == .listo && !soloAdpcm { pcm(modo, mez, seAcabo, copia, cap) } else { reintentar = false; adpcm(mez, seAcabo, copia) }
        medidas.acoplo = mez.acoplo
        tSonda = .distantPast
    }

    /// Solo si la persona ha pulsado Record y el Kode está en su menú.
    private func abrirMinutes() -> Bool {
        guard let p = puerto else { falla(.noContesta); return false }
        if p.sobra {                                       // estaba dando un fichero entero: se espera a que lo suelte
            let t = Date()
            while p.vivo && p.sobra && Date().timeIntervalSince(t) < 120 { p.leer(50); if p.tomar().contains(where: { $0.hasPrefix(">ok") || $0.hasPrefix(">err") }) { p.sobra = false } }
        }
        guard case .ok(let apps) = p.orden("app_list", espera: 6) else { falla(.noDisponible); return false }
        guard apps.contains(where: { $0.contains("name=\"acta\"") }) else { falla(.sinMinutes); return false }
        log("abriendo Minutes en el Kode")
        guard case .ok = p.orden("app_run name=\"acta\"", espera: 5) else { falla(.noDisponible); return false }
        let fin = Date().addingTimeInterval(25)
        while Date() < fin {
            if let p = puerto, p.vivo { p.leer(100) } else {      // al cambiar de app el puerto puede irse un momento
                puerto?.cerrar(); puerto = nil; sabe = false
                usleep(300_000)
                if let u = usb, let v = (puertoFijo != nil ? [u] : kodesEnchufados()).first(where: { $0.id == u.id }) {
                    usb = v
                    if case .abierto(let q) = Puerto.abrir(v.puerto) { q.eco = eco; puerto = q }
                }
                continue
            }
            if Date().timeIntervalSince(tSonda) > 1 { sondear() }
            if e.kode == .listo || e.kode == .viejo { usleep(700_000); return true }     // que pinte su inicio
        }
        falla(.noContesta)
        return false
    }

    /// `tMic`: desde cuándo está abierto el micro del Mac, si se abrió a mitad.
    private func niveles(_ m: Mezclador, _ t0: Date, _ tMic: Date? = nil) {
        e.reunion = m.nivelR; e.tu = e.vozKode ? 0 : m.nivelM; e.quitaEco = !e.vozKode && m.quitaEco
        let s = Date().timeIntervalSince(t0)
        e.reunionMuda = s > 8 && m.reunion != nil && m.reunion!.estado.pico == 0
        e.micMudo = !e.vozKode && Date().timeIntervalSince(tMic ?? t0) > 8 && m.micro != nil && m.micro!.estado.pico == 0
        if let r = m.reunion {
            // solo si no ha llegado nada desde el principio: una llamada con todos callados también son ceros
            if r.sonoras > 0 { e.sinSonido = false }
            else if s > 8 {
                if Date().timeIntervalSince(tSonando) > 1 { tSonando = Date(); haySonando = sonando() }
                e.sinSonido = haySonando        // si no suena nada, el silencio es de verdad
            }
        }
        medidas.segundos = s
    }

    private func pcm(_ modo: String, _ mez: Mezclador, _ seAcabo: () -> Bool, _ copia: CopiaWav?, _ cap: Captura?) {
        guard let p = puerto else { return }
        let solo = modo == "call" || modo == "retry"
        guard case .ok = p.orden("function name=\"mx_pcm\" arg=\"\(modo == "retry" ? "switch" : modo)\"", espera: 2) else {
            if solo { return }                            // el Kode ya no esperaba: sigue con su micro, y se le vuelve a pedir con «switch»
            return falla(.noDisponible)
        }
        var ventana = 0
        let limite = Date().addingTimeInterval(2)
        while p.vivo && ventana == 0 && Date() < limite {
            p.leer(10)
            for a in p.avisos where a.hasPrefix("ready") { ventana = Int(a.components(separatedBy: "win=").last ?? "") ?? 4096 }
            if ventana == 0 { atenderFase(p) } else { p.avisos.removeAll() }
        }
        guard ventana > 0 else { return falla(.noContesta) }
        medidas.formato = "pcm16"
        log("PCM de 16 bits, ventana \(ventana)")

        let base = modo == "start" ? 0 : faseMs + Int(Date().timeIntervalSince(faseT) * 1000), t0 = Date()
        let LARGO = Trama.muestras * 2 + 8
        var pend = [Int16](), cola = [[UInt8]](), medio = ArraySlice<UInt8>()
        var seq = 0, mandadas = 0, vistas = 0, fin: String?, pidio: Trama.Tipo?, tPidio = Date(), cedo: DispatchSemaphore?, adios = false, tVista = Date()
        e.grabando = .conMac; e.adpcm = false; e.aviso = nil; reintentar = false
        // quién pone tu voz: antes del primer audio, y repetido cada segundo por si una trama se rompe en el cable
        var voz = cap?.vozKode ?? false, tVoz = Date(), tMirar = Date(), tMic: Date?
        if sabe { cola.append(Trama.hacer(voz ? .sumaMicro : .sinMicro, seq: 0)) }
        e.vozKode = voz; e.conMicro = mez.micro != nil && !voz
        if voz { log("tu voz: el micro del Kode") }
        while p.vivo && fin == nil {
            let nuevo = mez.sacar()
            if pidio == nil, let c = cap {
                if Date().timeIntervalSince(tMirar) > 0.25 { tMirar = Date(); c.mirar() }
                let v = c.vozKode
                if v != voz || Date().timeIntervalSince(tVoz) >= 1 {
                    if v != voz { log(v ? "tu voz: el micro del Kode" : "tu voz: el micro del Mac"); if !v { tMic = Date() } }
                    voz = v; tVoz = Date()
                    if sabe { cola.append(Trama.hacer(v ? .sumaMicro : .sinMicro, seq: 0)) }
                    e.vozKode = v; e.conMicro = mez.micro != nil && !v
                }
            }
            if pidio == nil {
                copia?.escribir(nuevo)
                pend.append(contentsOf: nuevo)
                while pend.count >= Trama.muestras {
                    cola.append(Trama.hacer(.audio, seq: seq, pend[0..<Trama.muestras])); seq += 1
                    pend.removeFirst(Trama.muestras)
                }
                var orden: Trama.Tipo?
                while let q = toma() {
                    switch q {
                    case .parar: orden = .parar
                    case .irse(let s): orden = .meVoy; cedo = s; l.lock(); dormido = true; l.unlock()
                    case .adios(let s): orden = .meVoy; cedo = s; adios = true
                    default: break
                    }
                }
                if seAcabo() { orden = orden ?? .parar }
                if let o = orden {
                    if !pend.isEmpty { cola.append(Trama.hacer(.audio, seq: seq, pend[...])); seq += 1; pend.removeAll() }
                    cola.append(Trama.hacer(o, seq: seq))
                    pidio = o; tPidio = Date()
                    e.grabando = .cerrando
                }
            }
            medidas.colaMax = max(medidas.colaMax, cola.count * 32)
            while true {
                if medio.isEmpty {
                    guard !cola.isEmpty, (mandadas - vistas + 1) * LARGO <= ventana || cola[0].count == 8 else { break }
                    medio = cola.removeFirst()[...]
                    if medio.count > 8 { mandadas += 1; medidas.tramas += 1 }
                }
                let n = p.escribirYa(medio)
                medidas.bytes += n
                medio = medio.dropFirst(n)
                if !medio.isEmpty { break }
            }
            medidas.enVueloMax = max(medidas.enVueloMax, (mandadas - vistas) * LARGO)
            p.leer(5)
            for a in p.avisos {
                if a.hasPrefix("ack ") { vistas = Int(a.dropFirst(4)) ?? vistas; tVista = Date() }
                else if a.hasPrefix("end ") { fin = String(a.dropFirst(4)) }
            }
            atenderFase(p)
            if vistas == mandadas { tVista = Date() } else if Date().timeIntervalSince(tVista) > 10 { fin = "" }     // colgado: una tarjeta lenta no llega a tanto
            if let _ = pidio, Date().timeIntervalSince(tPidio) > 6 { fin = "" }
            if cedo != nil && Date().timeIntervalSince(tPidio) > 1 { fin = "cut" }
            e.ms = base + Int(Date().timeIntervalSince(t0) * 1000)
            niveles(mez, t0, tMic)
            publicar()
        }
        log("fin: \(fin ?? (p.vivo ? "?" : "sin cable"))")
        e.grabando = .no; tSalida = .distantPast
        reintentar = fin == "cut" && cedo == nil || fin == "busy" || fin == "timeout"      // se cayó sin que nadie lo pidiera
        switch fin {
        case "stop": e.aviso = .paradaEnKode; faseKode = "idle"
        case "done": e.aviso = .guardada; faseKode = "idle"
        case "full": e.aviso = .tarjetaLlena; faseKode = "idle"
        case "card": e.aviso = .falloTarjeta; faseKode = "idle"
        case "busy", "timeout": e.aviso = .noDisponible
        case "cut": e.aviso = cedo != nil ? .dormido : .sigueEnKode; e.grabando = .conMicro; faseMs = e.ms; faseT = Date()
        case nil: e.aviso = .desenchufadoSigue; faseKode = "idle"; soltar(.mirando)
        default: e.aviso = .noContesta
        }
        if fin != nil { usleep(400_000) }               // el Kode vuelve a la consola de líneas tras 300 ms de silencio
        if adios { muerto = true }
        if cedo != nil { soltar(.mirando); cedo?.signal() }
    }

    /// En pleno flujo: del Kode solo interesa si está con el micro o con el Mac.
    private func atenderFase(_ p: Puerto) {
        for a in p.avisos where a.hasPrefix("rec ") {
            let t = a.split(separator: " ")
            if t.count >= 3 { faseKode = String(t[1]); faseMs = Int(t[2]) ?? 0; faseT = Date() }
        }
        p.avisos.removeAll()
    }

    /// Minutes 0.0.1: bloques ADPCM en líneas de consola. Si el cable se va, esa versión cierra la grabación y la guarda.
    private func adpcm(_ mez: Mezclador, _ seAcabo: () -> Bool, _ copia: CopiaWav?) {
        guard let p = puerto else { return }
        guard case .ok = p.orden("function name=\"mx_start\" arg=\"1\"", espera: 2) else { return falla(.noDisponible) }
        medidas.formato = "adpcm"
        log("ADPCM: el Kode lleva una Minutes antigua")
        let L = 128, t0 = Date()
        var pend = [Int16](), flujo = [UInt8](), indice = 0, seq = 0, enVuelo = 0
        var fin: Aviso?, para = false, cedo: DispatchSemaphore?, adios = false
        e.grabando = .conMac; e.adpcm = true; e.conMicro = mez.micro != nil; e.vozKode = false
        while p.vivo && fin == nil {
            let nuevo = mez.sacar()
            copia?.escribir(nuevo)
            pend.append(contentsOf: nuevo)
            while let q = toma() {
                switch q {
                case .parar: para = true
                case .irse(let s): para = true; cedo = s; l.lock(); dormido = true; l.unlock()
                case .adios(let s): para = true; cedo = s; adios = true
                default: break
                }
            }
            if seAcabo() { para = true }
            if para && !pend.isEmpty { pend.append(contentsOf: [Int16](repeating: 0, count: (Adpcm.muestras - pend.count % Adpcm.muestras) % Adpcm.muestras)) }
            while pend.count >= Adpcm.muestras {
                flujo.append(contentsOf: Adpcm.codificar(pend[0..<Adpcm.muestras], &indice))
                pend.removeFirst(Adpcm.muestras)
            }
            while flujo.count >= L && enVuelo < 24 && p.vivo {
                let l = String(format: "function name=\"mx\" arg=\"%02x%@\"\n", seq & 0xFF, Data(flujo[0..<L]).base64EncodedString())
                p.escribir(Array(l.utf8)); medidas.bytes += l.utf8.count; medidas.tramas += 1
                flujo.removeFirst(L); seq += 1; enVuelo += 1
            }
            medidas.colaMax = max(medidas.colaMax, flujo.count / 8); medidas.enVueloMax = max(medidas.enVueloMax, enVuelo * 200)
            p.leer(5)
            let c = p.contestadas()
            enVuelo = max(0, enVuelo - c.ok - c.err)
            p.avisos.removeAll()
            if c.err > 0 { fin = .paradaEnKode }
            if para && flujo.count < L && enVuelo == 0 { _ = p.orden("function name=\"mx_stop\""); fin = cedo != nil ? .dormido : .guardada }
            if para && cedo != nil && !p.vivo { break }
            e.ms = Int(Date().timeIntervalSince(t0) * 1000)
            niveles(mez, t0)
            publicar()
        }
        e.grabando = .no; faseKode = "idle"
        if let f = fin { e.aviso = f } else { e.aviso = .desenchufadoGuardado; soltar(.mirando) }
        log("fin: \(e.aviso!)")
        if adios { muerto = true }
        if cedo != nil { soltar(.mirando); cedo?.signal() }
    }
}

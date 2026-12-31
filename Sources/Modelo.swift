// SPDX-License-Identifier: GPL-3.0-or-later
//
// Lo que sabe la app: el estado del motor, los ajustes y los permisos. Las vistas solo leen de aquí.

import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

enum Permiso: Equatable { case sinPedir, si, no }

enum PruebaAudio: Equatable { case nada, escuchando, oido, silencio }

@MainActor
final class Modelo: ObservableObject {
    @Published var estado = Estado()
    @Published var micPermiso = Permiso.sinPedir
    @Published var audio = PruebaAudio.nada
    @Published var nivelPrueba: Float = 0
    @Published var pideAviso = false              // el recordatorio de avisar a los demás, antes de la primera grabación
    @Published var recuerda = false               // el mismo, en una línea, si la primera se empezó en el Kode
    @Published var alInicio = false
    @Published var inicioPendiente = false        // macOS pide confirmarlo en Ajustes
    @Published var entradas = [Entrada]()
    @Published var nombreMic = ""

    @Published var conMicro: Bool { didSet { guardar("conMicro", conMicro) } }
    @Published var micUid: String? { didSet { guardar("micUid", micUid) } }
    @Published var escuchar: Bool { didSet { guardar("escuchar", escuchar) } }
    @Published var kode: String? { didSet { guardar("kode", kode) } }
    @Published var copia: Bool { didSet { guardar("copia", copia) } }
    @Published var carpeta: Data? { didSet { guardar("carpeta", carpeta) } }
    @Published var hecho: Bool { didSet { guardar("bienvenida", hecho) } }
    @Published var audioOk: Bool { didSet { guardar("audioOk", audioOk); if audioOk { guardar("audioFirma", Firma.mia) } } }
    @Published var bajar: Bool { didSet { guardar("bajar", bajar) } }
    @Published var catalogar: Bool { didSet { guardar("catalogar", catalogar) } }
    @Published var biblioteca: String { didSet { guardar("biblioteca", biblioteca) } }
    @Published var hayAgente = false
    @Published var voces: Bool?                   // nil: esta app no lleva el que las distingue; false: falta el modelo
    @Published var panelALaVista = true           // la ola solo anda si se ve
    var avisado: Bool { didSet { guardar("avisado", avisado) } }

    let motor = Motor()
    var alEstado: (() -> Void)?
    var alAcabarMal: (() -> Void)?
    var alAvisar: ((Alerta) -> Void)?
    private var vigia = Vigia()
    @Published var avisos = Permiso.sinPedir                // notificaciones
    var pedirAvisos: () -> Void = {}
    private let deVerdad: Bool

    init(deVerdad: Bool = true) {
        self.deVerdad = deVerdad
        let d = UserDefaults.standard
        d.register(defaults: ["conMicro": true, "escuchar": true, "bajar": true, "catalogar": false, "biblioteca": NSHomeDirectory() + "/Documents/Minutes"])
        conMicro = d.bool(forKey: "conMicro"); micUid = d.string(forKey: "micUid"); escuchar = d.bool(forKey: "escuchar")
        kode = d.string(forKey: "kode"); copia = d.bool(forKey: "copia"); carpeta = d.data(forKey: "carpeta")
        hecho = d.bool(forKey: "bienvenida")
        // un permiso dado a la versión de antes puede haberse perdido al actualizar: macOS lo ata a la firma
        audioOk = d.bool(forKey: "audioOk") && d.string(forKey: "audioFirma") == Firma.mia; avisado = d.bool(forKey: "avisado")
        bajar = d.bool(forKey: "bajar"); catalogar = d.bool(forKey: "catalogar"); biblioteca = d.string(forKey: "biblioteca") ?? ""
    }

    private func guardar(_ k: String, _ v: Any?) {
        guard deVerdad else { return }
        UserDefaults.standard.set(v, forKey: k)
        pasarAjustes()
    }

    func empezar() {
        mirarPermisos()
        pasarAjustes()
        motor.alCambiar = { e in DispatchQueue.main.async { MainActor.assumeIsolated { self.llega(e) } } }
        motor.empezar()
        guard deVerdad else { return }
        // el diálogo de macOS sale solo: una reinstalación puede perder el permiso sin que nadie se entere
        if hecho && conMicro && micPermiso == .sinPedir { pedirMicro() }
        // quien lo da en Ajustes no avisa a la app: mientras falte, se mira de vez en cuando
        vigilaMic = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let yo = self, yo.sinMic, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
                yo.mirarPermisos()
            }
        }
    }
    private var vigilaMic: Timer?
    /// Quiere el micro y macOS no se lo da: se graba solo lo que suena en el Mac.
    var sinMic: Bool { conMicro && micPermiso != .si }

    private func pasarAjustes() {
        let p = Ajustes.permisos(hecho: hecho, quiereMicro: conMicro, micro: micPermiso)
        motor.poner(Ajustes(conMicro: p.conMicro, quiereMicro: conMicro, microUid: micUid, escuchar: escuchar, kode: kode, biblioteca: hecho && bajar && !biblioteca.isEmpty ? URL(fileURLWithPath: biblioteca, isDirectory: true) : nil, catalogar: catalogar, permitido: p.permitido))
        let datos = copia ? carpeta : nil
        motor.carpetaCopia = { datos.flatMap { Modelo.abrirCopia($0) } }
    }

    private func llega(_ e: Estado) {
        let antes = estado
        estado = e
        if e.grabando == .conMac {
            if !antes.reunionMuda && e.reunion > 0.05 && !audioOk { audioOk = true }
            if antes.grabando != .conMac && !avisado { avisado = true; recuerda = true }
        }
        if e.grabando == .no { recuerda = false }
        alEstado?()
        // lo de grabar con el Kode sin haberlo pedido lo dice el vigía, una vez; lo demás, el panel
        if let x = vigia.mira(e, elegido: !escuchar) { alAvisar?(x) }
        if let a = e.aviso, a != antes.aviso, ![.guardada, .paradaEnKode, .faltaPermiso, .desenchufadoSigue, .sigueEnKode, .dormido].contains(a), !(a == .sinAudio && e.grabando == .conMicro) { alAcabarMal?() }
    }

    // MARK: Lo que se pulsa

    func grabar() {
        if !hecho { return }
        if !avisado { pideAviso = true; return }
        motor.pedir(estado.grabando == .conMicro ? .cambiar : .grabar)
    }
    func avisadoYa() { pideAviso = false; avisado = true; grabar() }
    func parar() { motor.pedir(.parar) }

    // MARK: Permisos

    func mirarPermisos() {
        guard deVerdad else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micPermiso = .si
        case .notDetermined: micPermiso = .sinPedir
        default: micPermiso = .no
        }
        alInicio = SMAppService.mainApp.status == .enabled
        inicioPendiente = SMAppService.mainApp.status == .requiresApproval
        entradas = Dispositivos.entradas()
        hayAgente = Herramientas.buscar() != nil
        voces = Voces.programa == nil ? nil : Voces.buscar() != nil
        nombreMic = Microfono.cual(micUid).flatMap { Dispositivos.nombre($0) } ?? "None"
        pasarAjustes()
    }
    /// El botón «Turn on my mic»: sin pedir, el diálogo de macOS; denegado, Ajustes en su sitio.
    func activarMic() { if micPermiso == .no { abrirAjustes("Privacy_Microphone") } else { pedirMicro() } }
    func pedirMicro() {
        guard deVerdad else { return }
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { MainActor.assumeIsolated { self.mirarPermisos() } } }
    }
    func abrirAjustes(_ panel: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(panel)") { NSWorkspace.shared.open(u) }
    }

    /// macOS no dice si el permiso de audio del sistema está dado: sin él, el tap funciona y entrega ceros. Así que se comprueba de
    /// verdad: se escucha, la app toca un sonido corto y se mira si ha llegado.
    private var pista: Pista?, toma: AudioDelMac?, reloj: Timer?
    func probarAudio() {
        pararPrueba()
        audio = .escuchando
        let p = Pista(margen: 45_000), t = AudioDelMac(p)
        pista = p; toma = t
        let t0 = Date()
        var intento = 0, sono = 0
        func arrancar() { do { try t.empezar(conSalida: intento % 2 == 1) } catch { } }
        arrancar()
        reloj = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let yo = self else { return }
                let s = Date().timeIntervalSince(t0), e = p.estado
                yo.nivelPrueba = Mezclador.medidor(p.leer(Int64((ahoraUs() - 200_000) * 0.016), 1600), yo.nivelPrueba)
                if e.pico > 0.0001 { yo.audio = .oido; yo.audioOk = true; if s > 4 { yo.pararPrueba() }; return }
                if e.bloques == 0 && s > 3 * Double(intento + 1) && intento < 1 { intento += 1; t.parar(); arrancar() }
                // el aviso de macOS puede estar delante: el sonido se repite mientras tanto
                if s > 1 + Double(sono) * 3 { sono += 1; NSSound(named: "Glass")?.play() }
                if s > 14 { yo.audio = .silencio; yo.pararPrueba() }
            }
        }
    }
    func pararPrueba() { reloj?.invalidate(); reloj = nil; toma?.parar(); toma = nil; pista = nil; nivelPrueba = 0; if audio == .escuchando { audio = .nada } }

    // MARK: Abrir al iniciar sesión, y la copia

    func ponerInicio(_ si: Bool) {
        do { if si { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { }
        mirarPermisos()
        if inicioPendiente { SMAppService.openSystemSettingsLoginItems() }
    }

    func elegirCarpeta() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Keep copies here"
        p.message = "Choose a folder for copies of your recordings."
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { if carpeta == nil { copia = false }; return }
        carpeta = (try? u.bookmarkData(options: .withSecurityScope)) ?? (try? u.bookmarkData())
        copia = carpeta != nil
    }
    func elegirBiblioteca() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Keep recordings here"
        p.message = "Choose a folder for the recordings on your Kode."
        p.directoryURL = URL(fileURLWithPath: biblioteca)
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let u = p.url { biblioteca = u.path }
    }
    var pagina: URL { URL(fileURLWithPath: biblioteca).appendingPathComponent(Pagina.nombre) }
    var hayPagina: Bool { bajar && FileManager.default.fileExists(atPath: pagina.path) }
    func verPagina() { NSWorkspace.shared.open(pagina) }

    /// Lo que está pasando con las grabaciones, en una línea; nil si nada.
    var frasePagina: String? {
        if estado.sinSitio { return "Not enough space on this Mac to copy your recordings." }
        if let b = estado.bajada { return b.total > 1 ? "Copying recordings: \(min(b.hechas + 1, b.total)) of \(b.total)" : "Copying a recording" }
        return estado.catalogando ? "Naming your recordings" : nil
    }

    var nombreCarpeta: String { carpeta.flatMap { Modelo.url($0)?.lastPathComponent } ?? "Choose…" }
    nonisolated private static func url(_ d: Data) -> URL? {
        var viejo = false
        return (try? URL(resolvingBookmarkData: d, options: .withSecurityScope, bookmarkDataIsStale: &viejo)) ?? (try? URL(resolvingBookmarkData: d, bookmarkDataIsStale: &viejo))
    }
    nonisolated private static func abrirCopia(_ d: Data) -> CopiaWav? {
        guard let u = url(d) else { return nil }
        _ = u.startAccessingSecurityScopedResource()      // se suelta al salir de la app: la carpeta es la misma para todas
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return CopiaWav(url: u.appendingPathComponent("Meeting \(f.string(from: Date())).wav"))
    }

    // MARK: Con palabras

    enum Tono { case nada, bien, ojo, rojo }

    var frase: (texto: String, tono: Tono) {
        switch estado.grabando {
        case .abriendo: return ("Getting your Kode ready…", .nada)
        case .conMac: return ("Recording this Mac", .rojo)
        case .cerrando: return ("Saving on your Kode…", .nada)
        case .conMicro: return ("Not recording this Mac", .rojo)
        case .no: break
        }
        switch estado.kode {
        case .ninguno: return ("Connect your Kode with a USB cable", .nada)
        case .elegir: return ("Choose which Kode to use", .ojo)
        case .enUso: return ("Another app is using your Kode", .ojo)
        case .mirando: return ("Looking at your Kode…", .nada)
        case .sinRespuesta: return ("Your Kode isn’t answering. Unplug it and plug it back in", .ojo)
        case .otraApp: return ("Kode connected. Record opens Minutes on it", .bien)
        case .viejo: return ("Ready, with an older version of Minutes", .ojo)
        case .listo: return ("Ready", .bien)
        }
    }

    /// Grabando, qué entra.
    var entra: String? {
        switch estado.grabando {
        case .conMac:
            if estado.vozKode { return "This Mac’s sound and your voice from the Kode" }
            return estado.conMicro ? "This Mac’s sound and your mic" : "This Mac’s sound"
        case .conMicro: return "Only the Kode’s mic is on"
        case .no, .abriendo, .cerrando: return nil
        }
    }

    var puedeGrabar: Bool {
        guard hecho else { return false }
        switch estado.kode { case .listo, .viejo, .otraApp: return true; default: return false }
    }

    func texto(_ a: Aviso) -> (titulo: String, detalle: String, bueno: Bool) {
        let t = duracion(estado.ms)
        switch a {
        case .guardada: return ("Saved on your Kode", "\(t) recorded.", true)
        case .paradaEnKode: return ("Saved on your Kode", "\(t) recorded. It was stopped on the Kode.", true)
        case .tarjetaLlena: return ("Your Kode’s card is full", "Recording stopped at \(t). Everything up to there is saved.", false)
        case .falloTarjeta: return ("Your Kode couldn’t write to its card", "Recording stopped at \(t). Check that the card is in place.", false)
        case .sigueEnKode: return ("This Mac’s sound stopped", "Press Record this Mac. It’s still the same recording.", false)
        case .desenchufadoSigue: return ("Kode unplugged", "It keeps recording with its own mic, in the same recording.", false)
        case .desenchufadoGuardado: return ("Kode unplugged", "Recording ended at \(t) and is saved. Update Minutes on your Kode to keep going without the cable.", false)
        case .dormido:
            if estado.grabando == .conMicro { return ("This Mac went to sleep", "Press Record this Mac to get its sound again.", false) }
            return ("This Mac went to sleep", estado.adpcm ? "The recording was closed and saved on your Kode." : "Your Kode kept recording with its own mic.", false)
        case .sinMinutes: return ("Minutes isn’t on your Kode", "Install it from apps.kode.diy, then try again.", false)
        case .noDisponible: return ("Your Kode can’t record right now", "Open Minutes on its home screen and check that it has a card with free space.", false)
        case .sinAudio:
            if estado.grabando == .conMicro { return ("This Mac’s audio didn’t start", "Press Record this Mac to try again. If it fails, test the audio in Settings.", false) }
            return ("No audio from this Mac", "Check the permissions in Settings.", false)
        case .faltaPermiso: return ("Minutes isn’t set up yet", "Finish setting up to record this Mac’s sound.", false)
        case .noContesta: return ("Your Kode didn’t answer", "Unplug it, plug it back in and try again.", false)
        case .enUso: return ("Your Kode is busy", "Another app on this Mac is using it. Close it and try again.", false)
        }
    }
}

func duracion(_ ms: Int) -> String {
    let s = ms / 1000
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

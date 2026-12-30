// SPDX-License-Identifier: GPL-3.0-or-later
//
// Con qué se está grabando, y cuándo hay que decirlo: lo que enseña la barra de menús y los avisos de «no es lo que esperas».
// Sin ventanas ni relojes propios, para que las pruebas lo vean igual que la app.

import CoreAudio
import Foundation
import Security

enum Barra: Equatable {
    case sinKode, espera, listo, mac, kode, sinSonido

    static func de(_ e: Estado) -> Barra {
        switch e.grabando {
        case .conMac, .cerrando: return e.sinSonido ? .sinSonido : .mac
        case .conMicro: return .kode
        case .no, .abriendo: return e.kodes.isEmpty ? .sinKode : (e.kode == .listo || e.kode == .otraApp ? .listo : .espera)
        }
    }
    /// Lo que va al lado del icono: las dos maneras de grabar se distinguen por el dibujo y por la palabra, no solo por el color.
    func titulo(_ ms: Int) -> String {
        switch self {
        case .mac: return "Mac " + duracion(ms)
        case .kode: return "Mic " + duracion(ms)
        case .sinSonido: return "No sound from this Mac"
        case .sinKode, .espera, .listo: return ""
        }
    }
    func voz(_ ms: Int) -> String? {
        switch self {
        case .mac: return "Minutes: recording this Mac, \(duracion(ms))"
        case .kode: return "Minutes: recording with the Kode’s mic, \(duracion(ms)). Not this Mac’s sound"
        case .sinSonido: return "Minutes: recording this Mac, but there is no sound from this Mac"
        case .sinKode, .espera, .listo: return nil
        }
    }
}

struct Alerta: Equatable {
    enum Clase: String { case micro, desenchufado, sinSonido }
    let clase: Clase, titulo: String, detalle: String
}

/// Avisa de cada cosa una vez por grabación.
struct Vigia {
    private var dichas = Set<Alerta.Clase>(), desde: Date?
    /// Lo que se le deja al Mac para hacerse con la grabación antes de darlo por fallado.
    static let paciencia = 3.0

    static func micro(_ porque: Aviso?) -> String {
        switch porque {
        case .faltaPermiso: return "Finish setting up Minutes for Mac to record this Mac."
        case .sinAudio: return "This Mac’s audio couldn’t start."
        case .sigueEnKode: return "The audio from this Mac stopped arriving."
        case .dormido: return "This Mac went to sleep."
        default: return "This Mac’s sound is not in the recording."
        }
    }

    /// `elegido`: el dueño ha dicho que el botón azul no use el Mac, así que grabar con el Kode es lo que quiere.
    mutating func mira(_ e: Estado, elegido: Bool, ahora: Date = Date()) -> Alerta? {
        var toca: Alerta?
        if e.aviso == .desenchufadoSigue { toca = Alerta(clase: .desenchufado, titulo: "Recording with the Kode’s mic", detalle: "The Kode was unplugged. This Mac’s sound is no longer in the recording.") }
        else if e.grabando == .conMicro && !elegido {
            if desde == nil { desde = ahora }
            if ahora.timeIntervalSince(desde!) >= Vigia.paciencia { toca = Alerta(clase: .micro, titulo: "Not recording this Mac", detalle: Vigia.micro(e.aviso)) }
        } else if e.grabando == .conMac && e.sinSonido { toca = Alerta(clase: .sinSonido, titulo: "No sound from this Mac", detalle: "Something is playing, but Minutes can’t hear it. Check the audio permission.") }
        if e.grabando != .conMicro { desde = nil }
        // acabada la grabación, se puede volver a avisar de la siguiente
        if e.grabando == .no && e.aviso != .desenchufadoSigue && e.kode == .listo { dichas = [] }
        guard let t = toca, dichas.insert(t.clase).inserted else { return nil }
        return t
    }
}

/// ¿Hay algún otro programa sacando sonido ahora mismo? Para saber si un silencio total es que no nos llega.
func sonandoEnElMac() -> Bool {
    var d = dirAudio(kAudioHardwarePropertyProcessObjectList), tam = UInt32(0)
    let sistema = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sistema, &d, 0, nil, &tam) == noErr, tam > 0 else { return false }
    var procesos = [AudioObjectID](repeating: 0, count: Int(tam) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(sistema, &d, 0, nil, &tam, &procesos) == noErr else { return false }
    func numero(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> Int32 {
        var d = dirAudio(s), v = Int32(0), n = UInt32(4)
        return AudioObjectGetPropertyData(o, &d, 0, nil, &n, &v) == noErr ? v : 0
    }
    return procesos.contains { numero($0, kAudioProcessPropertyIsRunningOutput) != 0 && numero($0, kAudioProcessPropertyPID) != getpid() }
}

/// Quién firma esta app. macOS ata los permisos a eso: sin certificado es la huella del binario, y cada versión es otra.
enum Firma {
    static var mia: String {
        var yo: SecCode?, fijo: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &yo) == errSecSuccess, let yo, SecCodeCopyStaticCode(yo, [], &fijo) == errSecSuccess, let fijo,
              SecCodeCopySigningInformation(fijo, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let d = info as? [String: Any] else { return "" }
        if let equipo = d[kSecCodeInfoTeamIdentifier as String] as? String { return equipo + "/" + (d[kSecCodeInfoIdentifier as String] as? String ?? "") }
        return (d[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined() ?? ""
    }
}

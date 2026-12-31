// SPDX-License-Identifier: GPL-3.0-or-later
//
// De dónde sale tu voz. Con auriculares el Mac no abre ningún micro (abrir el de la llamada te deja sin voz en ella): manda solo lo
// que suena y el Kode suma el suyo. Las dos decisiones son funciones puras, aparte de la lectura de Core Audio, para probarlas.

import CoreAudio
import Foundation

/// Lo que se sabe de la salida por defecto.
struct Salida: Equatable {
    var transporte: UInt32
    var fuente: UInt32?              // la fuente de datos de la integrada: 'hdpn' es la clavija
    var terminales = [UInt32]()      // el tipo de cada flujo de salida
    var uid = ""
    var conEntrada = [String]()      // los UID de los aparatos que tienen entrada
}

private func codigo(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

/// El aparato: el UID sin el lado.
private func aparato(_ uid: String) -> Substring {
    for lado in [":input", ":output"] where uid.hasSuffix(lado) { return uid.dropLast(lado.count) }
    return Substring(uid)
}

func sonAuriculares(_ s: Salida) -> Bool {
    if s.transporte == kAudioDeviceTransportTypeBuiltIn && s.fuente == codigo("hdpn") { return true }
    // un altavoz es que no; los números son los tipos USB, que algunos aparatos dan tal cual
    let altavoz: Set<UInt32> = [kAudioStreamTerminalTypeSpeaker, kAudioStreamTerminalTypeLFESpeaker, kAudioStreamTerminalTypeReceiverSpeaker, 0x0301, 0x0304, 0x0305, 0x0306, 0x0307]
    if s.terminales.contains(where: altavoz.contains) { return false }
    let puestos: Set<UInt32> = [kAudioStreamTerminalTypeHeadphones, kAudioStreamTerminalTypeHeadsetMicrophone, 0x0302, 0x0402]
    if s.terminales.contains(where: puestos.contains) { return true }
    // Bluetooth sin tipo claro: auriculares solo si el mismo aparato tiene también micro
    guard s.transporte == kAudioDeviceTransportTypeBluetooth || s.transporte == kAudioDeviceTransportTypeBluetoothLE, !s.uid.isEmpty else { return false }
    return s.conEntrada.contains { aparato($0) == aparato(s.uid) }
}

/// Tu voz la pone el Kode. No depende del permiso de micro del Mac; un micro elegido a mano manda.
func vozDelKode(quiereMicro: Bool, micUid: String?, kodeSabe: Bool, auriculares: Bool) -> Bool {
    quiereMicro && micUid == nil && kodeSabe && auriculares
}

extension Dispositivos {
    static func salida() -> Salida? {
        guard let d = porDefecto(salida: true) else { return nil }
        func numero(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ a: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
            var dir = dirAudio(s, a), v = UInt32(0), n = UInt32(4)
            return AudioObjectGetPropertyData(o, &dir, 0, nil, &n, &v) == noErr ? v : nil
        }
        var dir = dirAudio(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), tam = UInt32(0)
        var flujos = [AudioObjectID]()
        if AudioObjectGetPropertyDataSize(d, &dir, 0, nil, &tam) == noErr && tam >= 4 {
            flujos = [AudioObjectID](repeating: 0, count: Int(tam) / 4)
            if AudioObjectGetPropertyData(d, &dir, 0, nil, &tam, &flujos) != noErr { flujos = [] }
        }
        return Salida(transporte: numero(d, kAudioDevicePropertyTransportType) ?? 0,
                      fuente: numero(d, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput),
                      terminales: flujos.compactMap { numero($0, kAudioStreamPropertyTerminalType) },
                      uid: uid(d) ?? "", conEntrada: entradas().map { $0.id })
    }
    static func salidaAuriculares() -> Bool { salida().map(sonAuriculares) ?? false }
}

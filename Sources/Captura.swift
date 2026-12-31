// SPDX-License-Identifier: GPL-3.0-or-later
//
// Lo que suena en el Mac (un «process tap» de Core Audio: no cambia la salida ni el volumen) y un micrófono.

import AVFoundation
import CoreAudio
import Foundation

struct FalloAudio: Error { let que: String; let codigo: OSStatus }

private let NADA = AudioObjectID(kAudioObjectUnknown)
private let SISTEMA = AudioObjectID(kAudioObjectSystemObject)

func dirAudio(_ s: AudioObjectPropertySelector, _ a: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: a, mElement: kAudioObjectPropertyElementMain)
}

private func leer<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ vacio: T) -> T? {
    var d = dirAudio(s, scope), v = vacio, tam = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &d, 0, nil, &tam, $0) } == noErr ? v : nil
}

private func texto(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
    var d = dirAudio(s), tam = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var v: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(o, &d, 0, nil, &tam, &v) == noErr else { return nil }
    return v?.takeRetainedValue() as String?
}

private func lista(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var d = dirAudio(s, scope), tam = UInt32(0)
    guard AudioObjectGetPropertyDataSize(o, &d, 0, nil, &tam) == noErr, tam > 0 else { return [] }
    var v = [AudioObjectID](repeating: NADA, count: Int(tam) / MemoryLayout<AudioObjectID>.size)
    return AudioObjectGetPropertyData(o, &d, 0, nil, &tam, &v) == noErr ? v : []
}

struct Entrada: Identifiable, Equatable { let id: String; let nombre: String; let dev: AudioObjectID }

enum Dispositivos {
    static func entradas() -> [Entrada] {
        lista(SISTEMA, kAudioHardwarePropertyDevices).compactMap { d in
            guard !lista(d, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty,
                  let uid = texto(d, kAudioDevicePropertyDeviceUID), let n = texto(d, kAudioObjectPropertyName),
                  leer(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)) != kAudioDeviceTransportTypeAggregate else { return nil }
            return Entrada(id: uid, nombre: n, dev: d)
        }
    }
    static func porDefecto(salida: Bool) -> AudioObjectID? {
        let d = leer(SISTEMA, salida ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, NADA)
        return d == NADA ? nil : d
    }
    static func uid(_ d: AudioObjectID) -> String? { texto(d, kAudioDevicePropertyDeviceUID) }
    static func nombre(_ d: AudioObjectID) -> String? { texto(d, kAudioObjectPropertyName) }
}

/// Un IOProc sobre un dispositivo: entrega mono con la hora de su primera muestra.
private final class Lector {
    private var proc: AudioDeviceIOProcID?
    private let dev: AudioObjectID
    private let cola = DispatchQueue(label: "minutes.audio", qos: .userInteractive)

    /// `soloFinal`: en el agregado del tap, su flujo es el último.
    init(_ dev: AudioObjectID, hz: Double, soloFinal: Bool, a pista: Pista) throws {
        self.dev = dev
        var e = AudioDeviceCreateIOProcIDWithBlock(&proc, dev, cola) { _, entrada, hora, _, _ in
            let l = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: entrada))
            guard let ult = l.last else { return }
            let bufs = soloFinal ? [ult] : Array(l)
            var mono = [Float](), canales = 0
            for b in bufs {
                let ch = Int(b.mNumberChannels)
                guard ch > 0, let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let n = Int(b.mDataByteSize) / (4 * ch)
                if mono.isEmpty { mono = [Float](repeating: 0, count: n) }
                for i in 0..<min(n, mono.count) { for c in 0..<ch { mono[i] += p[i * ch + c] } }
                canales += ch
            }
            guard !mono.isEmpty else { return }
            if canales > 1 { let k = 1 / Float(canales); for i in 0..<mono.count { mono[i] *= k } }
            let t = hora.pointee
            let us = t.mFlags.contains(.hostTimeValid) && t.mHostTime > 0
                ? Double(AudioConvertHostTimeToNanos(t.mHostTime)) / 1000
                : ahoraUs() - Double(mono.count) / hz * 1e6
            pista.meter(mono, hz: hz, t0: us)
        }
        guard e == noErr, proc != nil else { throw FalloAudio(que: "ioproc", codigo: e) }
        e = AudioDeviceStart(dev, proc)
        guard e == noErr else { parar(); throw FalloAudio(que: "start", codigo: e) }
    }
    func parar() {
        if let p = proc { AudioDeviceStop(dev, p); AudioDeviceDestroyIOProcID(dev, p); proc = nil }
    }
}

/// Lo que Captura abre y cierra. Las pruebas ponen WAV en su sitio.
protocol SonidoDelMac: AnyObject {
    func empezar(conSalida: Bool) throws
    func parar()
}
protocol EntradaDeVoz: AnyObject {
    var dev: AudioObjectID { get }
    func empezar(_ uid: String?) throws
    func parar()
}

final class AudioDelMac: SonidoDelMac, @unchecked Sendable {
    private var tap = NADA, agregado = NADA, lector: Lector?
    let pista: Pista
    init(_ p: Pista) { pista = p }

    /// Sin kAudioAggregateDeviceTapAutoStartKey: con ella no hay entregas hasta que suena algo, y no se sabría si va.
    /// `conSalida`: el agregado lleva también la salida actual. Apple lo documenta sin ella, solo con el tap; queda de reserva.
    func empezar(conSalida: Bool = false) throws {
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.name = "Minutes for Mac"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var e = AudioHardwareCreateProcessTap(desc, &tap)
        guard e == noErr, tap != NADA else { throw FalloAudio(que: "tap", codigo: e) }
        let fmt = leer(tap, kAudioTapPropertyFormat, kAudioObjectPropertyScopeGlobal, AudioStreamBasicDescription())
        var d: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Minutes for Mac",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        if conSalida, let s = Dispositivos.porDefecto(salida: true), let uid = Dispositivos.uid(s) {
            d[kAudioAggregateDeviceMainSubDeviceKey] = uid
            d[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]]
        }
        e = AudioHardwareCreateAggregateDevice(d as CFDictionary, &agregado)
        guard e == noErr, agregado != NADA else { parar(); throw FalloAudio(que: "aggregate", codigo: e) }
        let hz = leer(agregado, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Double(0)) ?? 0
        do { lector = try Lector(agregado, hz: hz > 0 ? hz : (fmt?.mSampleRate ?? 48000), soloFinal: true, a: pista) } catch { parar(); throw error }
    }
    func parar() {
        lector?.parar(); lector = nil
        if agregado != NADA { AudioHardwareDestroyAggregateDevice(agregado); agregado = NADA }
        if tap != NADA { AudioHardwareDestroyProcessTap(tap); tap = NADA }
    }
}

final class Microfono: EntradaDeVoz {
    private var lector: Lector?
    private(set) var dev = NADA
    let pista: Pista
    init(_ p: Pista) { pista = p }

    /// El elegido si está; si no, el que tenga puesto el Mac. Salvo unos auriculares Bluetooth cuyo micro no usa nadie: abrirlo los
    /// pondría en modo llamada y sonarían peor. Mientras la reunión no lo use, vale el micro del propio Mac.
    static func cual(_ uid: String?) -> AudioObjectID? {
        if let uid, let e = Dispositivos.entradas().first(where: { $0.id == uid }) { return e.dev }
        guard let d = Dispositivos.porDefecto(salida: false) else { return nil }
        let porAire: Set<UInt32> = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE]
        if porAire.contains(transporte(d)) && leer(d, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, UInt32(0)) == 0,
           let propio = Dispositivos.entradas().first(where: { transporte($0.dev) == kAudioDeviceTransportTypeBuiltIn }) { return propio.dev }
        return d
    }
    private static func transporte(_ d: AudioObjectID) -> UInt32 { leer(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)) ?? 0 }
    func empezar(_ uid: String?) throws {
        guard let d = Self.cual(uid) else { throw FalloAudio(que: "no input", codigo: 0) }
        let hz = leer(d, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, Double(0)) ?? 48000
        dev = d
        lector = try Lector(d, hz: hz, soloFinal: false, a: pista)
    }
    func parar() { lector?.parar(); lector = nil; dev = NADA }
}

/// Las dos fuentes juntas, y rehacerlas cuando cambian los auriculares, la frecuencia o el micro por defecto.
final class Captura {
    let reunion: Pista?, micro: Pista?
    private var mac: SonidoDelMac?, mic: EntradaDeVoz?
    private let uid: String?
    private let cola = DispatchQueue(label: "minutes.dispositivos")
    private var avisos: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pendiente: DispatchWorkItem?
    private var viva = true, conSalida = false, vistos = 0
    private(set) var falloMac: FalloAudio?, falloMic: FalloAudio?
    /// ¿Ahora mismo tu voz la pone el Kode? Si es que sí, no se abre ni se consulta ningún micro.
    private let quiereVoz: () -> Bool
    private let falsa: Bool                  // pruebas: sin Core Audio que escuchar
    private var voz = false                  // en `cola`
    private let l = NSLock()
    private var vozDicha = false, alAbrir: Int?, limite = Date.distantPast

    init(conMicro: Bool, uid: String?, quiereVoz: @escaping () -> Bool = { false }, falsas: (mac: (Pista) -> SonidoDelMac, mic: (Pista) -> EntradaDeVoz)? = nil) {
        reunion = Pista(margen: 45_000)
        micro = conMicro ? Pista(margen: 45_000) : nil
        self.uid = uid; self.quiereVoz = quiereVoz; falsa = falsas != nil
        mac = falsas?.mac(reunion!) ?? AudioDelMac(reunion!)
        mic = micro.map { falsas?.mic($0) ?? Microfono($0) }
        cola.sync { montar() }
        vigilar()
    }

    /// Lo que se le dice al Kode. Al volver al micro del Mac sigue siendo que sí hasta que ese micro entrega (como mucho 1 s): así
    /// no hay un rato sin nadie.
    var vozKode: Bool {
        l.lock(); defer { l.unlock() }
        if let n = alAbrir, (micro?.estado.bloques ?? 0) == n, Date() < limite { return true }
        alAbrir = nil
        return vozDicha
    }

    /// Por si la salida ha cambiado sin avisar (la clavija no cambia el aparato por defecto).
    func mirar() {
        cola.async { [weak self] in
            guard let yo = self, yo.viva, yo.pendiente == nil, yo.quiereVoz() != yo.voz else { return }
            yo.rehacer(0, mac: false)
        }
    }

    private func montar(mac tocaMac: Bool = true, mic tocaMic: Bool = true) {
        if tocaMac {
            falloMac = nil
            // si el tap no arranca en una de sus dos formas, se prueba la otra antes de darlo por fallado
            do { try mac?.empezar(conSalida: conSalida) }
            catch { do { try mac?.empezar(conSalida: !conSalida); conSalida.toggle() } catch { falloMac = error as? FalloAudio } }
        }
        if tocaMic {
            let antes = voz
            voz = quiereVoz()
            var bloques: Int?
            if !voz, let mic {
                falloMic = nil
                let n = micro?.estado.bloques ?? 0
                do { try mic.empezar(uid); if antes { bloques = n } } catch { falloMic = error as? FalloAudio }
                vistosM = -1
            }
            l.lock(); vozDicha = voz; alAbrir = bloques; limite = Date().addingTimeInterval(1); l.unlock()
        }
        escuchar()
    }

    private func escuchar() {
        dejarDeEscuchar()
        if falsa { return }
        var que: [(AudioObjectID, AudioObjectPropertyAddress)] = [(SISTEMA, dirAudio(kAudioHardwarePropertyDefaultOutputDevice))]
        if !voz {
            que.append((SISTEMA, dirAudio(kAudioHardwarePropertyDefaultInputDevice)))
            if let m = mic?.dev, m != NADA { que += [(m, dirAudio(kAudioDevicePropertyNominalSampleRate)), (m, dirAudio(kAudioDevicePropertyDeviceIsAlive))] }
            // se está con otro mientras los auriculares descansan: en cuanto la reunión abra su micro, se pasa a él
            if uid == nil, let m = mic?.dev, let d = Dispositivos.porDefecto(salida: false), d != m { que.append((d, dirAudio(kAudioDevicePropertyDeviceIsRunningSomewhere))) }
        }
        if let s = Dispositivos.porDefecto(salida: true) {
            que.append((s, dirAudio(kAudioDevicePropertyNominalSampleRate)))
            que.append((s, dirAudio(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)))       // la clavija
        }
        for (o, d) in que {
            var d = d
            let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rehacer(0.3) }
            if AudioObjectAddPropertyListenerBlock(o, &d, cola, b) == noErr { avisos.append((o, d, b)) }
        }
    }
    private func dejarDeEscuchar() {
        for (o, d, b) in avisos { var d = d; AudioObjectRemovePropertyListenerBlock(o, &d, cola, b) }
        avisos = []
    }

    /// En `cola`. Los cambios de auriculares llegan a ráfagas: se rehace una vez, cuando se calman.
    private func rehacer(_ s: Double, mac tocaMac: Bool = true, mic tocaMic: Bool = true) {
        pendiente?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let yo = self, yo.viva else { return }
            yo.pendiente = nil
            if tocaMac { yo.mac?.parar(); yo.reunion?.cortar() }
            if tocaMic { yo.mic?.parar(); yo.micro?.cortar() }
            yo.montar(mac: tocaMac, mic: tocaMic)
        }
        pendiente = w
        cola.asyncAfter(deadline: .now() + s, execute: w)
    }

    /// Si una fuente deja de entregar del todo (ni silencio) se rehace. El tap alterna entonces entre sus dos formas; a la larga, con calma.
    private func vigilar() {
        cola.asyncAfter(deadline: .now() + (intentos < 4 ? 2 : 15)) { [weak self] in
            guard let yo = self, yo.viva else { return }
            let b = yo.reunion?.estado.bloques ?? 0, m = yo.micro?.estado.bloques ?? 0
            if yo.pendiente == nil {
                if !yo.voz && yo.micro != nil && m == yo.vistosM { yo.intentos += 1; yo.rehacer(0, mac: false) }
                else if b == yo.vistos { yo.intentos += 1; yo.conSalida.toggle(); yo.rehacer(0, mic: false) }
                else { yo.intentos = 0 }
            }
            yo.vistos = b; yo.vistosM = m
            yo.vigilar()
        }
    }
    private var vistosM = 0, intentos = 0

    func parar() {
        cola.sync { viva = false; pendiente?.cancel(); dejarDeEscuchar(); mac?.parar(); mic?.parar() }
    }
}

/// Para las pruebas: dos WAV en tiempo real, a tandas de 512 como una tarjeta de sonido.
final class FuenteWav {
    private(set) var acabada = false
    private var viva = true
    init(_ x: [Float], hz: Double, t0: Double, a pista: Pista) {
        Thread.detachNewThread { [weak self] in
            var i = 0
            while i < x.count, self?.viva == true {
                let n = min(512, x.count - i)
                let toca = t0 + Double(i + n) / hz * 1e6
                let falta = toca - ahoraUs()
                if falta > 0 { usleep(UInt32(falta)) }
                pista.meter(Array(x[i..<(i + n)]), hz: hz, t0: t0 + Double(i) / hz * 1e6)
                i += n
            }
            usleep(150_000)
            self?.acabada = true
        }
    }
    func parar() { viva = false }

    static func leer(_ ruta: String) -> (x: [Float], hz: Double)? {
        guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: ruta)),
              let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
              (try? f.read(into: b)) != nil, let p = b.floatChannelData else { return nil }
        return (Array(UnsafeBufferPointer(start: p[0], count: Int(b.frameLength))), f.processingFormat.sampleRate)
    }
}

/// Para las pruebas de los auriculares: el audio del Mac y su micro desde WAV, dentro de la Captura de verdad. El WAV corre en el
/// tiempo desde que se hizo: al reabrir se sigue por donde toca.
class CanalDeWav {
    private let x: [Float], hz: Double, pista: Pista, t0 = ahoraUs()
    private var f: FuenteWav?
    init(_ x: [Float], hz: Double, _ p: Pista) { self.x = x; self.hz = hz; pista = p }
    func abrir() {
        let desde = min(x.count, Int((ahoraUs() - t0) / 1e6 * hz))
        f = FuenteWav(Array(x[desde...]), hz: hz, t0: ahoraUs(), a: pista)
    }
    func parar() { f?.parar(); f = nil }
}
final class MacDeWav: CanalDeWav, SonidoDelMac { func empezar(conSalida: Bool) throws { abrir() } }
final class MicDeWav: CanalDeWav, EntradaDeVoz {
    var dev: AudioObjectID { AudioObjectID(kAudioObjectUnknown) }
    func empezar(_ uid: String?) throws { print("mac mic: open"); abrir() }
}

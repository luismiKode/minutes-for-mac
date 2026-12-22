// SPDX-License-Identifier: GPL-3.0-or-later
//
// minutes-online: el ayudante del Mac de Minutes. Graba una reunión online en el Kode sin tocar la salida de audio:
// coge el audio del sistema con un «process tap» de Core Audio (macOS 14.2+; no cambia el dispositivo de salida ni
// instala nada) y el micrófono por defecto, los mezcla a mono 16 kHz, los codifica en los mismos bloques IMA ADPCM de
// 512 bytes que escribe la app y se los manda al Kode por el cable, por la consola de la app (function name="mx" …).
//
//   minutes-online run   [--port /dev/cu.usbmodemN] [--source both|system|mic|tone|wav:<fichero s16le 16 kHz>]
//                        [--out copia.wav] [--no-kode] [--seconds N]
//   minutes-online watch [--serial KODE…] [--now] [--launch]   residente: empieza cuando se enchufa el Kode con Minutes
//                        abierta; con --launch, además la abre si el Kode está en kodeOS
//   minutes-online permissions                        hace saltar los avisos de permiso de macOS
//   minutes-online devices                            los Kode que hay enchufados (puerto y número de serie)
//
// El ayudante abre el puerto serie sin tocar DTR/RTS, así que el Kode NO se reinicia (las herramientas de desarrollo sí
// lo reinician al abrir). Pide empezar (mx_start); si el Kode está en kodeOS, antes lanza Minutes (app_run). Se para con Stop en el Kode, desenchufando, o con Ctrl-C / SIGTERM aquí.
// Sin dependencias: Foundation, CoreAudio, AVFoundation, IOKit.

import AVFoundation
import CoreAudio
import Foundation
import IOKit
import IOKit.serial

setvbuf(stdout, nil, _IOLBF, 0)
func log(_ s: String) { print("minutes-online: \(s)") }

// MARK: - IMA ADPCM, igual que main/cinta.c

let HZ = 16000
let BLOQUE = 512
let MPB = 1017            // muestras por bloque
let LINEA = 128           // bytes del flujo por línea de consola (mx.h)

let PASOS: [Int] = [
    7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118,
    130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060,
    1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484,
    7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767]
let SALTO: [Int] = [-1, -1, -1, -1, 2, 4, 6, 8]

struct Adpcm {
    var indice = 0
    mutating func codificar(_ x: [Int16]) -> [UInt8] {   // MPB muestras -> BLOQUE bytes
        var b = [UInt8](repeating: 0, count: BLOQUE)
        var pred = Int(x[0])
        var idx = min(max(indice, 0), 88)
        b[0] = UInt8(truncatingIfNeeded: pred); b[1] = UInt8(truncatingIfNeeded: pred >> 8); b[2] = UInt8(idx)
        for i in 1..<MPB {
            let paso = PASOS[idx]
            var dif = Int(x[i]) - pred
            var c = 0
            if dif < 0 { c = 8; dif = -dif }
            var d = paso >> 3
            if dif >= paso { c |= 4; dif -= paso; d += paso }
            if dif >= (paso >> 1) { c |= 2; dif -= paso >> 1; d += paso >> 1 }
            if dif >= (paso >> 2) { c |= 1; d += paso >> 2 }
            pred = min(max(pred + ((c & 8) != 0 ? -d : d), -32768), 32767)
            idx = min(max(idx + SALTO[c & 7], 0), 88)
            let k = 4 + ((i - 1) >> 1)
            if ((i - 1) & 1) == 0 { b[k] = UInt8(c) } else { b[k] |= UInt8(c << 4) }
        }
        indice = idx
        return b
    }
}

func cabeceraWav(bloques: Int) -> Data {   // la misma de cinta.c: RIFF + fmt (20) + fact + data = 60 bytes
    var d = Data()
    func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
    let datos = bloques * BLOQUE
    d.append("RIFF".data(using: .ascii)!); u32(52 + datos); d.append("WAVE".data(using: .ascii)!)
    d.append("fmt ".data(using: .ascii)!); u32(20); u16(0x11); u16(1); u32(HZ); u32(HZ * BLOQUE / MPB); u16(BLOQUE); u16(4); u16(2); u16(MPB)
    d.append("fact".data(using: .ascii)!); u32(4); u32(bloques * MPB)
    d.append("data".data(using: .ascii)!); u32(datos)
    return d
}

// MARK: - De la frecuencia que sea a 16 kHz mono

final class A16k {
    private let fir: [Float]
    private var hist: [Float]
    private var fase = 0
    private let factor: Int          // 48000 -> 3
    private let entrada: Double
    private var pos = 0.0            // para pasar antes a factor * 16000 si la entrada no es múltiplo
    private var ultimo: Float = 0
    init(hz: Double) {
        entrada = hz
        factor = max(1, Int((hz / Double(HZ)).rounded()))
        let n = 16 * factor + 1      // paso bajo a 7 kHz, seno cardinal con ventana de Hamming
        let fc = 7000.0 / (Double(factor) * Double(HZ))
        var h = [Float](repeating: 0, count: n)
        var suma = 0.0
        for i in 0..<n {
            let m = Double(i) - Double(n - 1) / 2
            let s = m == 0 ? 2 * fc : sin(2 * Double.pi * fc * m) / (Double.pi * m)
            let w = 0.54 - 0.46 * cos(2 * Double.pi * Double(i) / Double(n - 1))
            h[i] = Float(s * w); suma += s * w
        }
        fir = factor == 1 ? [1] : h.map { $0 / Float(suma) }
        hist = [Float](repeating: 0, count: fir.count)
    }
    func pasar(_ x: [Float]) -> [Float] {
        var medio = x
        let interna = Double(factor * HZ)
        if abs(entrada - interna) > 1 {   // 44100 y demás: interpolación lineal hasta factor * 16 kHz
            medio = []
            let paso = entrada / interna
            while pos < Double(x.count) {
                let i = Int(pos), f = Float(pos - Double(i))
                let a = i == 0 ? ultimo : x[i - 1], b = x[i]
                medio.append(a + (b - a) * f)
                pos += paso
            }
            pos -= Double(x.count)
            if let u = x.last { ultimo = u }
        }
        var out = [Float]()
        out.reserveCapacity(medio.count / factor + 1)
        for v in medio {
            hist.removeFirst(); hist.append(v)
            fase += 1
            if fase == factor {
                fase = 0
                var acc: Float = 0
                for k in 0..<fir.count { acc += fir[k] * hist[k] }
                out.append(acc)
            }
        }
        return out
    }
}

final class Cola {   // muestras a 16 kHz que esperan al mezclador
    private var d = [Float]()
    private let l = NSLock()
    func meter(_ x: [Float]) {
        l.lock(); d.append(contentsOf: x)
        if d.count > HZ { d.removeFirst(d.count - HZ / 2) }   // nadie las saca: no se acumula más de 1 s
        l.unlock()
    }
    func sacar(_ n: Int) -> [Float] {
        l.lock(); let k = min(n, d.count); var r = Array(d.prefix(k)); d.removeFirst(k); l.unlock()
        if k < n { r.append(contentsOf: [Float](repeating: 0, count: n - k)) }
        return r
    }
    var hay: Int { l.lock(); defer { l.unlock() }; return d.count }
}

// MARK: - El audio del sistema: un tap de Core Audio. No cambia el dispositivo de salida.

enum Fallo: Error, CustomStringConvertible {
    case audio(String, OSStatus), kode(String)
    var description: String {
        switch self {
        case .audio(let q, let s): return "\(q) (OSStatus \(s))"
        case .kode(let q): return q
        }
    }
}

final class Sistema {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var agregado = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var conv: A16k?
    let cola = Cola()
    var bloquesIO = 0

    private func salidaUID() throws -> String {
        var dir = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(kAudioObjectUnknown)
        var tam = UInt32(MemoryLayout<AudioObjectID>.size)
        var e = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &dir, 0, nil, &tam, &dev)
        guard e == noErr else { throw Fallo.audio("no hay dispositivo de salida", e) }
        dir.mSelector = kAudioDevicePropertyDeviceUID
        var uid: CFString = "" as CFString
        tam = UInt32(MemoryLayout<CFString>.size)
        e = withUnsafeMutablePointer(to: &uid) { AudioObjectGetPropertyData(dev, &dir, 0, nil, &tam, $0) }
        guard e == noErr else { throw Fallo.audio("el dispositivo de salida no dice su UID", e) }
        return uid as String
    }

    func empezar() throws {
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.uuid = UUID()
        desc.name = "Minutes online"
        desc.isPrivate = true                 // no aparece en la lista de dispositivos de nadie
        desc.muteBehavior = .unmuted          // lo que suena sigue sonando igual
        var e = AudioHardwareCreateProcessTap(desc, &tap)
        guard e == noErr else { throw Fallo.audio("no se pudo crear el tap del audio del sistema", e) }

        var dir = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
        var fmt = AudioStreamBasicDescription()
        var tam = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        e = AudioObjectGetPropertyData(tap, &dir, 0, nil, &tam, &fmt)
        guard e == noErr else { throw Fallo.audio("el tap no dice su formato", e) }
        conv = A16k(hz: fmt.mSampleRate)

        let salida = try salidaUID()
        let d: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Minutes online",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: salida,
            kAudioAggregateDeviceIsPrivateKey: true,          // privado: solo lo ve este proceso
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: salida]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        e = AudioHardwareCreateAggregateDevice(d as CFDictionary, &agregado)
        guard e == noErr else { throw Fallo.audio("no se pudo crear el dispositivo privado del tap", e) }

        let canales = max(1, Int(fmt.mChannelsPerFrame))
        let entrelazado = (fmt.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        e = AudioDeviceCreateIOProcIDWithBlock(&proc, agregado, DispatchQueue(label: "minutes.tap")) { [weak self] _, entrada, _, _, _ in
            guard let yo = self, let conv = yo.conv else { return }
            let lista = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: entrada))
            guard let b0 = lista.first, let p0 = b0.mData else { return }
            var mono: [Float]
            if entrelazado || lista.count == 1 {
                let ch = entrelazado ? canales : 1
                let n = Int(b0.mDataByteSize) / (4 * ch)
                let p = p0.bindMemory(to: Float.self, capacity: n * ch)
                mono = [Float](repeating: 0, count: n)
                for i in 0..<n { var s: Float = 0; for c in 0..<ch { s += p[i * ch + c] }; mono[i] = s / Float(ch) }
            } else {
                let n = Int(b0.mDataByteSize) / 4
                mono = [Float](repeating: 0, count: n)
                for b in lista { if let p = b.mData?.bindMemory(to: Float.self, capacity: n) { for i in 0..<n { mono[i] += p[i] / Float(lista.count) } } }
            }
            yo.bloquesIO += 1
            yo.cola.meter(conv.pasar(mono))
        }
        guard e == noErr, proc != nil else { throw Fallo.audio("no se pudo leer del tap", e) }
        e = AudioDeviceStart(agregado, proc)
        guard e == noErr else { throw Fallo.audio("el tap no arranca", e) }
        log("audio del sistema: tap a \(Int(fmt.mSampleRate)) Hz, \(canales) canales")
    }

    func parar() {
        if agregado != kAudioObjectUnknown {
            if let p = proc { AudioDeviceStop(agregado, p); AudioDeviceDestroyIOProcID(agregado, p) }
            AudioHardwareDestroyAggregateDevice(agregado); agregado = AudioObjectID(kAudioObjectUnknown)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap); tap = AudioObjectID(kAudioObjectUnknown) }
    }
}

// MARK: - El micrófono por defecto

final class Micro {
    private let motor = AVAudioEngine()
    private var conv: A16k?
    let cola = Cola()
    func empezar() throws {
        let nodo = motor.inputNode
        let f = nodo.inputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw Fallo.kode("no hay micrófono de entrada") }
        conv = A16k(hz: f.sampleRate)
        nodo.installTap(onBus: 0, bufferSize: 1024, format: f) { [weak self] buf, _ in
            guard let yo = self, let conv = yo.conv, let ch = buf.floatChannelData else { return }
            let n = Int(buf.frameLength), c = Int(buf.format.channelCount)
            var mono = [Float](repeating: 0, count: n)
            for k in 0..<c { let p = ch[k]; for i in 0..<n { mono[i] += p[i] / Float(c) } }
            yo.cola.meter(conv.pasar(mono))
        }
        try motor.start()
        log("micrófono: \(Int(f.sampleRate)) Hz, \(f.channelCount) canales")
    }
    func parar() { motor.inputNode.removeTap(onBus: 0); motor.stop() }
}

// MARK: - El Kode por el cable

func kodesEnchufados() -> [(puerto: String, serie: String)] {
    var out = [(String, String)]()
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &it) == KERN_SUCCESS else { return out }
    defer { IOObjectRelease(it) }
    while case let s = IOIteratorNext(it), s != 0 {
        defer { IOObjectRelease(s) }
        guard let ruta = IORegistryEntryCreateCFProperty(s, kIOCalloutDeviceKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
              ruta.contains("usbmodem") else { continue }
        let arriba = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        let serie = IORegistryEntrySearchCFProperty(s, kIOServicePlane, "USB Serial Number" as CFString, kCFAllocatorDefault, arriba) as? String ?? ""
        let vid = (IORegistryEntrySearchCFProperty(s, kIOServicePlane, "idVendor" as CFString, kCFAllocatorDefault, arriba) as? NSNumber)?.intValue ?? 0
        if vid == 0x303A || serie.uppercased().hasPrefix("KODE") { out.append((ruta, serie)) }   // 0x303A: Espressif
    }
    return out
}

final class Kode {
    private var fd: Int32 = -1
    private var resto = Data()
    private let l = NSLock()
    private var lineas = [String]()
    private(set) var oks = 0
    private(set) var errores = 0
    private(set) var vivo = true
    var eco = false

    init(puerto: String) throws {
        fd = open(puerto, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw Fallo.kode("no se puede abrir \(puerto): \(String(cString: strerror(errno)))") }
        var t = termios()
        tcgetattr(fd, &t); cfmakeraw(&t); cfsetspeed(&t, 115200)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        tcsetattr(fd, TCSANOW, &t)
        let hilo = Thread { [weak self] in self?.leer() }
        hilo.start()
    }

    private func leer() {
        var buf = [UInt8](repeating: 0, count: 4096)
        while fd >= 0 {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 200) <= 0 { continue }
            let n = read(fd, &buf, buf.count)
            if n <= 0 { if n == 0 || (errno != EAGAIN && errno != EINTR) { vivo = false; return }; continue }
            resto.append(contentsOf: buf[0..<n])
            while let i = resto.firstIndex(of: 10) {
                var linea = String(decoding: resto[resto.startIndex..<i], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                while linea.hasPrefix("kode>") { linea = String(linea.dropFirst(5)).trimmingCharacters(in: .whitespaces) }   // el indicador va sin salto de línea
                resto.removeSubrange(resto.startIndex...i)
                l.lock()
                if linea.hasPrefix(">ok") { oks += 1 } else if linea.hasPrefix(">err") { errores += 1 }
                if !linea.hasPrefix("kode>") && !linea.isEmpty { lineas.append(linea); if lineas.count > 400 { lineas.removeFirst(200) } }
                l.unlock()
                if eco { print("   \(linea)") }
            }
        }
    }

    func mandar(_ s: String) -> Bool {
        let d = Array((s + "\n").utf8)
        let total = d.count
        var hecho = 0
        while hecho < total {
            let n = d.withUnsafeBytes { write(fd, $0.baseAddress! + hecho, total - hecho) }
            if n > 0 { hecho += n } else if errno == EAGAIN { usleep(2000) } else { vivo = false; return false }
        }
        return true
    }

    /// Manda una orden y espera su `>ok` o `>err`. nil = no contestó.
    func orden(_ s: String, espera: Double = 3) -> Bool? {
        l.lock(); let o0 = oks, e0 = errores; l.unlock()
        guard mandar(s) else { return nil }
        let fin = Date().addingTimeInterval(espera)
        while Date() < fin {
            l.lock(); let o = oks, e = errores; l.unlock()
            if o > o0 { return true }
            if e > e0 { return false }
            usleep(20000)
        }
        return nil
    }

    func vista(_ trozo: String) -> Bool { l.lock(); defer { l.unlock() }; return lineas.contains { $0.contains(trozo) } }
    func cuenta() -> (oks: Int, errores: Int) { l.lock(); defer { l.unlock() }; return (oks, errores) }
    func cerrar() { let f = fd; fd = -1; if f >= 0 { close(f) } }
}

// MARK: - Una sesión: capturar, mezclar, codificar y mandar

var parar = false
signal(SIGINT) { _ in parar = true }
signal(SIGTERM) { _ in parar = true }

struct Opciones {
    var puerto: String?
    var fuente = "both"
    var copia: String?
    var sinKode = false
    var segundos = 0.0
    var serie: String?    // solo este Kode (lo dice él mismo: info)
    var usb: String?      // solo el puerto cuyo número de serie USB es este (la MAC del P4): se mira ANTES de abrir nada
    var lanzar = true     // si el Kode está en kodeOS, abrir Minutes (app_run)
    var eco = false
    var inyectar = [(Double, String)]()   // pruebas: a los S segundos, esta orden de consola (--inject "8:btn id=top state=press")
}

func sesion(_ o: Opciones) -> Int32 {
    // 1. el Kode: se le pide empezar; si está en kodeOS y se puede, antes se lanza Minutes
    var kode: Kode?
    if !o.sinKode {
        do {
            guard let puerto = o.puerto ?? kodesEnchufados().first(where: { o.usb == nil || $0.serie.uppercased() == o.usb })?.puerto else { log("no hay ningún Kode enchufado"); return 2 }
            let k = try Kode(puerto: puerto)
            k.eco = o.eco
            kode = k
            log("Kode en \(puerto): esperando a kodeOS")
            var listo = false
            let fin = Date().addingTimeInterval(30)
            while Date() < fin && !parar { if k.orden("ping", espera: 1.5) == true { listo = true; break } }
            guard listo else { log("el Kode no contesta"); k.cerrar(); return 2 }
            usleep(300_000)
            if let serie = o.serie {
                _ = k.orden("info", espera: 3)
                guard k.vista("serial=\(serie)") else { log("no es el Kode \(serie): no se toca"); k.cerrar(); return 5 }
            }
            // ¿Minutes ya está abierta? Si no, y se puede, se lanza: app_run solo lo atiende kodeOS (dentro de una app da >err).
            listo = k.orden("function name=\"mx_start\" arg=\"1\"", espera: 2) == true
            var espera = 6.0
            if !listo && o.lanzar && k.orden("app_run name=\"acta\"", espera: 5) == true {
                log("Minutes lanzada: esperando a que acepte el flujo")
                espera = 25
                usleep(3_000_000)
            }
            let fin2 = Date().addingTimeInterval(espera)
            while !listo && Date() < fin2 && !parar {
                if k.orden("function name=\"mx_start\" arg=\"1\"", espera: 2) == true { listo = true; break }
                usleep(700_000)
            }
            guard listo else { log("Minutes no acepta empezar (no está abierta en su pantalla de inicio, no hay tarjeta, o ya graba)"); k.cerrar(); return 3 }
        } catch { log("\(error)"); return 2 }
    }

    // 2. las fuentes
    let sistema = Sistema(), micro = Micro()
    var hayS = false, hayM = false
    var pcm = [Int16]()   // wav: s16le a 16 kHz
    var tono = 0.0
    if o.fuente == "both" || o.fuente == "system" {
        do { try sistema.empezar(); hayS = true } catch { log("sin audio del sistema: \(error)") }
    }
    if o.fuente == "both" || o.fuente == "mic" {
        do { try micro.empezar(); hayM = true } catch { log("sin micrófono: \(error)") }
    }
    if o.fuente.hasPrefix("wav:") {
        guard let d = FileManager.default.contents(atPath: String(o.fuente.dropFirst(4))) else { log("no se puede leer el fichero"); return 2 }
        pcm = d.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    }
    let sintetica = o.fuente == "tone" || o.fuente.hasPrefix("wav:")
    guard hayS || hayM || sintetica else { log("no hay nada que grabar"); kode?.cerrar(); return 4 }

    // 3. el bucle: el reloj de pared marca cuántas muestras tocan
    var cod = Adpcm()
    var bloque = [Int16](); bloque.reserveCapacity(MPB)
    var flujo = [UInt8]()                    // bytes codificados que aún no han salido
    var seq = 0, mandadas = 0, bloques = 0, pos = 0
    var salida = Data()
    let t0 = Date()
    var hechas = 0
    var retrasoMax = 0, t_informe = Date()
    var picoS: Float = 0, picoM: Float = 0
    let base = kode?.cuenta() ?? (0, 0)
    var baseOk = base.0
    var pendientes = o.inyectar.sorted { $0.0 < $1.0 }
    var motivo = "parado aquí"
    bucle: while !parar {
        let tocan = Int(Date().timeIntervalSince(t0) * Double(HZ)) - hechas
        if tocan < 160 { usleep(5000); continue }
        let n = min(tocan, HZ / 2)
        var mezcla = [Float](repeating: 0, count: n)
        if hayS { let s = sistema.cola.sacar(n); for i in 0..<n { mezcla[i] += s[i]; picoS = max(picoS, abs(s[i])) } }
        if hayM { let m = micro.cola.sacar(n); for i in 0..<n { mezcla[i] += m[i]; picoM = max(picoM, abs(m[i])) } }
        if o.fuente == "tone" { for i in 0..<n { mezcla[i] = Float(0.25 * sin(tono)); tono += 2 * Double.pi * (440 + 220 * sin(Double(hechas + i) / 8000)) / Double(HZ) } }
        if !pcm.isEmpty {
            if pos >= pcm.count { motivo = "se acabó el fichero"; break bucle }
            for i in 0..<n where pos + i < pcm.count { mezcla[i] = Float(pcm[pos + i]) / 32768 }
            pos += n
        }
        hechas += n
        for v in mezcla {
            let a = abs(v)
            let s = a <= 0.8 ? v : (v < 0 ? -1 : 1) * (0.8 + 0.2 * Float(tanh(Double(a - 0.8) / 0.2)))   // dos voces a la vez no recortan en seco
            bloque.append(Int16(max(-32768, min(32767, s * 32767))))
            if bloque.count == MPB {
                let b = cod.codificar(bloque)
                bloque.removeAll(keepingCapacity: true)
                bloques += 1
                if o.copia != nil { salida.append(contentsOf: b) }
                flujo.append(contentsOf: b)
            }
        }
        if let k = kode, let primera = pendientes.first, Double(hechas) / Double(HZ) >= primera.0 {
            pendientes.removeFirst()
            _ = k.mandar(primera.1)
            baseOk += 1          // su >ok no es de una línea del flujo
        }
        if let k = kode {
            // el Kode contesta >ok a cada línea: no se le mandan más de 24 por delante de lo que ha contestado
            while flujo.count >= LINEA {
                let c = k.cuenta()
                if c.errores > base.1 { motivo = "el Kode ha dejado de aceptar el flujo (Stop, o tarjeta llena)"; break bucle }
                if !k.vivo { motivo = "el Kode ya no está en el cable"; break bucle }
                if mandadas - (c.oks - baseOk) >= 24 { break }
                let trozo = Data(flujo[0..<LINEA]).base64EncodedString()
                guard k.mandar(String(format: "function name=\"mx\" arg=\"%02x%@\"", seq & 0xFF, trozo)) else { motivo = "el Kode ya no está en el cable"; break bucle }
                flujo.removeFirst(LINEA); seq += 1; mandadas += 1
            }
            retrasoMax = max(retrasoMax, flujo.count)
            if flujo.count > 8055 * 10 { motivo = "el cable no da abasto (10 s de retraso)"; break bucle }
            if Date().timeIntervalSince(t_informe) >= 10 {
                t_informe = Date()
                let c = k.cuenta()
                log(String(format: "%d s, %d líneas (%d sin contestar), cola %d bytes (máx %d), %.1f KB/s por el cable", hechas / HZ, mandadas,
                           mandadas - (c.oks - baseOk), flujo.count, retrasoMax, Double(mandadas * 200) / 1024 / Date().timeIntervalSince(t0)))
            }
        } else { flujo.removeAll(keepingCapacity: true) }
        if o.segundos > 0 && Double(hechas) / Double(HZ) >= o.segundos { motivo = "tiempo cumplido"; break }
    }
    if hayS { sistema.parar(); log(String(format: "audio del sistema: %d entregas del tap, pico %.4f%@", sistema.bloquesIO, picoS, picoS == 0 ? " (silencio: o no sonaba nada, o falta el permiso de grabación de audio del sistema)" : "")) }
    if hayM { micro.parar(); log(String(format: "micrófono: pico %.4f%@", picoM, picoM == 0 ? " (silencio: ¿falta el permiso de micrófono?)" : "")) }
    if let k = kode {
        if k.vivo { _ = k.orden("function name=\"mx_stop\"", espera: 2) }
        let c = k.cuenta()
        log("al Kode: \(mandadas) líneas, \(c.oks - baseOk) aceptadas, cola máxima \(retrasoMax) bytes")
        k.cerrar()
    }
    if let ruta = o.copia {
        var d = cabeceraWav(bloques: bloques); d.append(salida)
        FileManager.default.createFile(atPath: ruta, contents: d)
        log("copia en \(ruta): \(bloques) bloques")
    }
    log(String(format: "fin: %@ (%.1f s)", motivo, Double(hechas) / Double(HZ)))
    return 0
}

// Hace saltar los dos avisos de permiso de macOS (micrófono y grabación del audio del sistema) sin grabar nada. Los pide
// el proceso que luego graba: macOS apunta el permiso a quien lo pide.
func pedirPermisos() {
    let sem = DispatchSemaphore(value: 0)
    AVCaptureDevice.requestAccess(for: .audio) { ok in log("micrófono: \(ok ? "permitido" : "DENEGADO")"); sem.signal() }
    sem.wait()
    let s = Sistema()
    do { try s.empezar(); sleep(2); s.parar(); log("audio del sistema: el tap arranca (\(s.bloquesIO) entregas)") }
    catch { log("audio del sistema: \(error)") }
}

// MARK: - Órdenes

var args = Array(CommandLine.arguments.dropFirst())
let verbo = args.isEmpty ? "help" : args.removeFirst()
var o = Opciones()
var ya = false
var lanzarVigia = false
var i = 0
while i < args.count {
    let a = args[i]
    func valor() -> String { i += 1; return i < args.count ? args[i] : "" }
    switch a {
    case "--port": o.puerto = valor()
    case "--source": o.fuente = valor()
    case "--out": o.copia = valor()
    case "--seconds": o.segundos = Double(valor()) ?? 0
    case "--serial": o.serie = valor()
    case "--usb": o.usb = valor().uppercased()
    case "--no-kode": o.sinKode = true
    case "--now": ya = true
    case "--launch": lanzarVigia = true
    case "--no-launch": o.lanzar = false
    case "-v": o.eco = true
    case "--inject": let v = valor().split(separator: ":", maxSplits: 1); if v.count == 2 { o.inyectar.append((Double(v[0]) ?? 0, String(v[1]))) }
    default: log("no entiendo \(a)"); exit(64)
    }
    i += 1
}

switch verbo {
case "devices":
    let k = kodesEnchufados()
    if k.isEmpty { print("ningún Kode enchufado") }
    for d in k { print("\(d.puerto)  \(d.serie)") }
case "run":
    exit(sesion(o))
case "permissions":
    pedirPermisos()
case "watch":
    // Residente: una sesión cada vez que el Kode (el de --serial, o el único que haya) APARECE en el USB. Si ya estaba
    // enchufado al arrancar no hace nada (salvo --now): quien lo esté usando por el puerto no se encuentra con sorpresas.
    // Mientras exista ~/Library/Application Support/MinutesOnline/pause, tampoco.
    o.lanzar = lanzarVigia
    let pausa = NSHomeDirectory() + "/Library/Application Support/MinutesOnline/pause"
    var antes = Set(ya ? [] : kodesEnchufados().map { $0.puerto })
    // la primera vez, el propio residente pide los permisos (así quedan a su nombre y no al de la terminal que lo instaló)
    let pedido = NSHomeDirectory() + "/Library/Application Support/MinutesOnline/permisos-pedidos"
    if !FileManager.default.fileExists(atPath: pedido) && !o.fuente.hasPrefix("wav:") && o.fuente != "tone" {
        pedirPermisos()
        try? FileManager.default.createDirectory(atPath: (pedido as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: pedido, contents: nil)
    }
    log("vigilando el USB" + (o.serie.map { " (Kode \($0))" } ?? ""))
    while !parar {
        let ahora = kodesEnchufados().filter { o.usb == nil || $0.serie.uppercased() == o.usb }   // otro Kode ni se abre
        let nuevos = ahora.filter { !antes.contains($0.puerto) }
        antes = Set(ahora.map { $0.puerto })
        if let k = nuevos.first, !FileManager.default.fileExists(atPath: pausa) {
            log("Kode enchufado en \(k.puerto)")
            sleep(2)   // que termine de arrancar el USB
            o.puerto = k.puerto
            _ = sesion(o)
            parar = false
            antes = Set(kodesEnchufados().map { $0.puerto })   // hasta que no se desenchufe y vuelva, no hay otra
        }
        sleep(1)
    }
default:
    print("minutes-online run [--port P] [--source both|system|mic|tone|wav:<s16le 16 kHz>] [--out copia.wav] [--no-kode] [--seconds N] [-v]\nminutes-online watch [--serial KODE…] [--usb MAC] [--now] [--launch]\nminutes-online permissions\nminutes-online devices")
}

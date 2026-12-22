// SPDX-License-Identifier: GPL-3.0-or-later
//
// El cable. El puerto se abre sin tocar DTR ni RTS (el Kode no se reinicia) y se comparte: si otra herramienta lo quiere, es suyo.
//
// Cómo se convive. En macOS dos programas pueden tener abierto el mismo /dev/cu.*, y los ajustes del puerto (termios) son de los
// dos. Al abrirlo el primero, el sistema los deja como nuevos (en un puerto serie: 9600, sin modo línea y con HUPCL; lo dice
// initSession en IOSerialBSDClient.cpp, de Apple). Así:
//   - si al abrir ya no están como nuevos, es que otro lo tiene: se cierra sin tocar nada y se vuelve a mirar cada 3 s;
//   - si estando abierto dejan de ser los nuestros, es que ha llegado otro: se suelta en el acto. Se mira antes de cada lectura,
//     así que no se le quita ni un byte;
//   - solo mientras se manda audio se pide en exclusiva (TIOCEXCL).

import Foundation
import IOKit
import IOKit.serial

struct KodeUsb: Equatable, Identifiable {
    let puerto: String, serie: String
    var id: String { serie.isEmpty ? puerto : serie }
    var corto: String { "Kode " + String(id.filter { $0.isLetter || $0.isNumber }.suffix(4)) }
}

func kodesEnchufados() -> [KodeUsb] {
    var out = [KodeUsb](), it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &it) == KERN_SUCCESS else { return out }
    defer { IOObjectRelease(it) }
    while case let s = IOIteratorNext(it), s != 0 {
        defer { IOObjectRelease(s) }
        guard let ruta = IORegistryEntryCreateCFProperty(s, kIOCalloutDeviceKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
              ruta.contains("usbmodem") else { continue }
        let arriba = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        func prop(_ k: String) -> Any? { IORegistryEntrySearchCFProperty(s, kIOServicePlane, k as CFString, kCFAllocatorDefault, arriba) }
        let serie = (prop("USB Serial Number") as? String ?? "").uppercased()
        let vid = (prop("idVendor") as? NSNumber)?.intValue ?? 0
        if vid == 0x303A || serie.hasPrefix("KODE") { out.append(KodeUsb(puerto: ruta, serie: serie)) }   // 0x303A: Espressif
    }
    return out.sorted { $0.id < $1.id }
}

final class Puerto {
    enum Apertura { case abierto(Puerto), enUso, falla }
    enum Respuesta: Equatable { case ok([String]), err(codigo: Int, msg: String), nada }

    private var fd: Int32
    private var mio = termios()
    private var entra = [UInt8]()
    private(set) var vivo = true
    private(set) var cedido = false
    /// Líneas `#mx …` que ha mandado el Kode por su cuenta, sin el prefijo.
    var avisos = [String]()
    private var lineas = [String]()
    var eco = false
    /// Queda por llegar el final de un file_get que se dejó a medias: hasta entonces la consola no es de nadie más.
    var sobra = false
    /// Las respuestas que han llegado, para quien lee un fichero entero.
    func tomar() -> [String] { defer { lineas.removeAll() }; return lineas }

    /// Los ajustes de un puerto recién abierto: los de un puerto serie, o los de un pseudoterminal (el de las pruebas).
    private static func nuevo(_ t: termios) -> Bool {
        if t.c_lflag & tcflag_t(ICANON) != 0 { return true }
        return t.c_lflag == 0 && t.c_iflag == 0 && t.c_ispeed == speed_t(B9600) && t.c_cflag & tcflag_t(HUPCL) != 0 && t.c_cflag & tcflag_t(CLOCAL) == 0
    }

    /// `forzar`: la persona ha pulsado Record. Si los ajustes despistan, se prueba igual: quien contesta es el Kode.
    static func abrir(_ ruta: String, forzar: Bool = false) -> Apertura {
        let fd = open(ruta, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { return errno == EBUSY || errno == EWOULDBLOCK ? .enUso : .falla }
        var t = termios()
        guard tcgetattr(fd, &t) == 0 else { close(fd); return .falla }
        if !nuevo(t) && !forzar { close(fd); return .enUso }
        cfmakeraw(&t)
        cfsetspeed(&t, speed_t(B57600))                    // por USB no pinta nada: es la firma de que los ajustes son nuestros
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(HUPCL)                      // al cerrar, las líneas se quedan como están
        guard tcsetattr(fd, TCSANOW, &t) == 0 else { close(fd); return .falla }
        return .abierto(Puerto(fd))
    }
    private init(_ fd: Int32) { self.fd = fd; tcgetattr(fd, &mio) }

    func cerrar() { if fd >= 0 { close(fd); fd = -1 }; vivo = false }
    func exclusivo(_ si: Bool) { if fd >= 0 { _ = ioctl(fd, si ? UInt(0x2000740D) : UInt(0x2000740E)) } }   // TIOCEXCL / TIOCNXCL

    private func esNuestro() -> Bool {
        var t = termios()
        guard tcgetattr(fd, &t) == 0 else { vivo = false; return false }
        if t.c_ispeed == mio.c_ispeed && t.c_lflag == mio.c_lflag && t.c_iflag == mio.c_iflag { return true }
        cedido = true
        cerrar()
        return false
    }

    /// Lee lo que haya, esperando como mucho `ms`.
    func leer(_ ms: Int32) {
        guard vivo else { usleep(useconds_t(ms) * 1000); return }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let r = poll(&p, 1, ms)
        guard esNuestro() else { return }
        if r <= 0 { return }
        var b = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &b, b.count)
            if n > 0 { entra.append(contentsOf: b[0..<n]); if n == b.count { continue } }
            else if n == 0 || (errno != EAGAIN && errno != EINTR) { vivo = false }
            break
        }
        while let i = entra.firstIndex(of: 10) {
            linea(entra[..<i])
            entra.removeSubrange(...i)
        }
        if entra.count > 65536 { entra.removeAll() }
    }

    private func linea(_ b: ArraySlice<UInt8>) {
        var s = String(decoding: b, as: UTF8.self).replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: .controlCharacters.union(.whitespaces))
        while s.hasPrefix("kode>") { s = String(s.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
        if s.isEmpty { return }
        if eco { print("   \(s.prefix(160))") }
        if let r = s.range(of: "#mx ") { avisos.append(String(s[r.upperBound...])) }
        else if s.hasPrefix(">") { lineas.append(s) }
    }

    /// Escribe todo o nada: si el cable no traga en 1 s, está muerto.
    func escribir(_ d: [UInt8]) {
        var hecho = 0
        let limite = Date().addingTimeInterval(1)
        while vivo && hecho < d.count {
            let n = d.withUnsafeBytes { write(fd, $0.baseAddress! + hecho, d.count - hecho) }
            if n > 0 { hecho += n } else if errno == EAGAIN && Date() < limite { usleep(500) } else { vivo = false }
        }
    }
    /// Lo que quepa ahora; devuelve cuánto.
    func escribirYa(_ d: ArraySlice<UInt8>) -> Int {
        guard vivo else { return 0 }
        let n = d.withUnsafeBytes { write(fd, $0.baseAddress!, d.count) }
        if n < 0 && errno != EAGAIN && errno != EINTR { vivo = false }
        return max(0, n)
    }

    /// Una orden de consola y su respuesta.
    func orden(_ s: String, espera: Double = 1.5) -> Respuesta {
        guard vivo, esNuestro() else { return .nada }
        if sobra {
            let t = Date()
            while vivo && sobra && Date().timeIntervalSince(t) < espera { leer(20); if tomar().contains(where: { $0.hasPrefix(">ok") || $0.hasPrefix(">err") }) { sobra = false } }
            if sobra { return .nada }
        }
        lineas.removeAll()
        escribir(Array((s + "\n").utf8))
        let fin = Date().addingTimeInterval(espera)
        var datos = [String]()
        while vivo && Date() < fin {
            leer(20)
            while !lineas.isEmpty {
                let l = lineas.removeFirst()
                if l.hasPrefix(">ok") { return .ok(datos) }
                if l.hasPrefix(">err") {
                    func campo(_ k: String) -> String { l.components(separatedBy: k + "=").dropFirst().first.map { String($0.prefix { $0 != " " }) } ?? "" }
                    return .err(codigo: Int(campo("code")) ?? 0, msg: campo("msg"))
                }
                datos.append(l)
            }
        }
        return .nada
    }
    /// Los `>ok` y `>err` llegados desde la última vez (el flujo por líneas de la 0.0.1).
    func contestadas() -> (ok: Int, err: Int) {
        defer { lineas.removeAll() }
        return (lineas.filter { $0.hasPrefix(">ok") }.count, lineas.filter { $0.hasPrefix(">err") }.count)
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
//
// Lo que se manda al Kode: PCM en tramas con CRC, o bloques IMA ADPCM para Minutes 0.0.1 (main/mx.h, main/cinta.c).

import Foundation

let HZ = 16000

enum Adpcm {
    static let bloque = 512, muestras = 1017
    private static let pasos: [Int] = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118,
        130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060,
        1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484,
        7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767]
    private static let salto: [Int] = [-1, -1, -1, -1, 2, 4, 6, 8]

    static func codificar(_ x: ArraySlice<Int16>, _ indice: inout Int) -> [UInt8] {
        let x = Array(x)
        var b = [UInt8](repeating: 0, count: bloque)
        var pred = Int(x[0]), idx = min(max(indice, 0), 88)
        b[0] = UInt8(truncatingIfNeeded: pred); b[1] = UInt8(truncatingIfNeeded: pred >> 8); b[2] = UInt8(idx)
        for i in 1..<muestras {
            let paso = pasos[idx]
            var dif = Int(x[i]) - pred, c = 0
            if dif < 0 { c = 8; dif = -dif }
            var d = paso >> 3
            if dif >= paso { c |= 4; dif -= paso; d += paso }
            if dif >= (paso >> 1) { c |= 2; dif -= paso >> 1; d += paso >> 1 }
            if dif >= (paso >> 2) { c |= 1; d += paso >> 2 }
            pred = min(max(pred + ((c & 8) != 0 ? -d : d), -32768), 32767)
            idx = min(max(idx + salto[c & 7], 0), 88)
            let k = 4 + ((i - 1) >> 1)
            if ((i - 1) & 1) == 0 { b[k] = UInt8(c) } else { b[k] |= UInt8(c << 4) }
        }
        indice = idx
        return b
    }
}

enum Trama {
    static let muestras = 512          // 32 ms, 1024 bytes
    enum Tipo: UInt8 { case audio = 1, parar = 2, meVoy = 3, sumaMicro = 4, sinMicro = 5 }

    static func crc(_ d: ArraySlice<UInt8>) -> UInt16 {
        var c: UInt16 = 0xFFFF
        for v in d {
            c = (c >> 8) | (c << 8)
            c ^= UInt16(v)
            c ^= (c & 0xFF) >> 4
            c ^= c << 12
            c ^= (c & 0xFF) << 5
        }
        return c
    }

    static func hacer(_ tipo: Tipo, seq: Int, _ x: ArraySlice<Int16> = []) -> [UInt8] {
        let n = x.count * 2
        var b: [UInt8] = [0xA5, 0x5A, tipo.rawValue, UInt8(seq & 0xFF), UInt8(n & 0xFF), UInt8(n >> 8)]
        b.reserveCapacity(n + 8)
        for v in x { b.append(UInt8(truncatingIfNeeded: v)); b.append(UInt8(truncatingIfNeeded: v >> 8)) }
        let c = crc(b[2...])
        b.append(UInt8(c & 0xFF)); b.append(UInt8(c >> 8))
        return b
    }
}

/// La copia opcional en el Mac: WAV PCM de 16 bits. La cabecera se pone al día cada 10 s, así que un corte deja algo que se oye.
final class CopiaWav {
    private let f: FileHandle
    private var bytes = 0, sellado = 0
    let url: URL

    init?(url: URL) {
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let f = try? FileHandle(forWritingTo: url) else { return nil }
        self.f = f
        self.url = url
        try? f.write(contentsOf: cabecera())
    }

    private func cabecera() -> Data {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(HZ); u32(HZ * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        return d
    }

    func escribir(_ x: [Int16]) {
        do {
            try x.withUnsafeBytes { try f.write(contentsOf: Data($0)) }
            bytes += x.count * 2
            if bytes - sellado >= HZ * 20 { sellar() }
        } catch { /* disco lleno: lo del Kode sigue, que es lo que importa */ }
    }

    private func sellar() {
        sellado = bytes
        try? f.seek(toOffset: 0)
        try? f.write(contentsOf: cabecera())
        _ = try? f.seekToEnd()
    }

    func cerrar() { sellar(); try? f.close() }
}

// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

enum Tinta {
    static let rojo = Color(red: 0.788, green: 0.188, blue: 0.239)      // C9303D
    static let ambar = Color(red: 1, green: 0.675, blue: 0)              // FFAC00
}

/// El pulso del icono de Minutes: la línea y su marca.
struct Pulso: Shape {
    var plano = false
    func path(in r: CGRect) -> Path {
        let pts: [(CGFloat, CGFloat)] = plano ? [(9, 32), (55, 32)] : [(9, 32), (20, 32), (24, 26), (29, 46), (35, 14), (40, 38), (43, 32), (55, 32)]
        let u = r.width / 50
        return Path { p in p.addLines(pts.map { CGPoint(x: r.minX + ($0.0 - 7) * u, y: r.midY + ($0.1 - 30) * u) }) }
    }
}

struct Medidor: View {
    let nombre: String, nivel: Float
    var mudo = false
    var body: some View {
        HStack(spacing: 10) {
            Text(nombre).font(.callout).frame(width: 58, alignment: .leading)
            GeometryReader { g in
                let n = Int(g.size.width / 7)
                HStack(spacing: 3) {
                    ForEach(0..<n, id: \.self) { i in
                        Capsule().fill(Float(i) < nivel * Float(n) ? AnyShapeStyle(Tinta.rojo) : AnyShapeStyle(.quaternary)).frame(width: 4)
                    }
                }
            }
            .frame(height: 14)
        }
        .foregroundStyle(mudo ? .secondary : .primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(nombre) level")
        .accessibilityValue("\(Int(nivel * 100)) percent")
    }
}

struct BotonGrande: ButtonStyle {
    var color = Tinta.rojo
    @Environment(\.isEnabled) private var si
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.body.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 9)
            .foregroundStyle(si ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
            .background(si ? AnyShapeStyle(color.opacity(c.isPressed ? 0.8 : 1)) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
    }
}

struct BotonSuave: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.body.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(.quaternary.opacity(c.isPressed ? 1 : 0.7), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
    }
}

struct Nota: View {
    let titulo: String, detalle: String
    var bueno = false
    var accion: (String, () -> Void)?
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: bueno ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(bueno ? Color.green : Tinta.ambar)
            VStack(alignment: .leading, spacing: 2) {
                Text(titulo).font(.callout.weight(.semibold))
                Text(detalle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let a = accion { Button(a.0, action: a.1).buttonStyle(.link).font(.callout).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
    }
}

// MARK: - El panel de la barra de menús

struct Panel: View {
    @ObservedObject var m: Modelo
    var ajustes: () -> Void = {}, bienvenida: () -> Void = {}, salir: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if m.pideAviso { recordatorio } else { principal }
            Divider()
            HStack(spacing: 14) {
                Button("Settings…", action: ajustes)
                Spacer()
                Button("Quit", action: salir)
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 300)
    }

    private var grabando: Bool { m.estado.grabando == .conMac || m.estado.grabando == .cerrando || m.estado.grabando == .conMicro }

    @ViewBuilder private var principal: some View {
        HStack(spacing: 8) {
            Circle().fill(color(m.frase.tono)).frame(width: 8, height: 8)
            Text(m.frase.texto).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        if m.estado.kodes.count > 1 && m.estado.grabando == .no {
            Picker("Kode", selection: Binding(get: { m.kode ?? "" }, set: { m.kode = $0.isEmpty ? nil : $0 })) {
                if m.estado.kode == .elegir { Text("Choose…").tag("") }
                ForEach(m.estado.kodes) { Text($0.corto).tag($0.id) }
            }
        }
        if grabando {
            Text(duracion(m.estado.ms)).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit().frame(maxWidth: .infinity)
        }
        if m.estado.grabando == .conMac || m.estado.grabando == .cerrando {
            VStack(spacing: 7) {
                Medidor(nombre: "Meeting", nivel: m.estado.reunion)
                if m.conMicro { Medidor(nombre: "You", nivel: m.estado.tu) }
            }
            if m.estado.reunionMuda {
                Nota(titulo: "No meeting audio yet", detalle: "If people are talking, this Mac may be blocking it.", accion: ("Open Privacy settings", { m.abrirAjustes("Privacy_AudioCapture") }))
            } else if m.conMicro && m.estado.micMudo {
                Nota(titulo: "Your mic is silent", detalle: "Check the microphone in Settings.")
            }
            if m.recuerda { Text("Remember to tell everyone you’re recording.").font(.caption).foregroundStyle(.secondary) }
        }
        if let a = m.estado.aviso, m.estado.grabando != .conMac, m.estado.grabando != .cerrando, m.estado.grabando != .abriendo {
            let t = m.texto(a)
            Nota(titulo: t.titulo, detalle: t.detalle, bueno: t.bueno)
        } else if m.estado.kode == .viejo && m.estado.grabando == .no {
            Nota(titulo: "Update Minutes on your Kode", detalle: "This version records from here, but not with the Kode’s blue button, and it stops if you unplug it.")
        }
        botones
        if m.estado.grabando == .no && (m.frasePagina != nil || m.hayPagina) {
            Divider()
            if let t = m.frasePagina {
                HStack(spacing: 8) { if !m.estado.sinSitio { ProgressView().controlSize(.small) }; Text(t).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            if m.hayPagina { Button("See my recordings", action: m.verPagina).buttonStyle(BotonSuave()) }
        }
    }

    @ViewBuilder private var botones: some View {
        if !m.hecho {
            Button("Finish setting up", action: bienvenida).buttonStyle(BotonGrande(color: .accentColor))
        } else {
            switch m.estado.grabando {
            case .no:
                Button("Record meeting", action: m.grabar).buttonStyle(BotonGrande()).disabled(!m.puedeGrabar)
                if m.estado.kode == .listo && m.escuchar {
                    Text("Or press the blue button on your Kode.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            case .abriendo:
                Button("Starting…") {}.buttonStyle(BotonGrande()).disabled(true)
            case .conMac:
                Button("Stop", action: m.parar).buttonStyle(BotonGrande())
            case .cerrando:
                Button("Saving…") {}.buttonStyle(BotonGrande()).disabled(true)
            case .conMicro:
                if m.estado.kode == .listo { Button("Switch to Mac audio", action: m.grabar).buttonStyle(BotonSuave()) }
                Button("Stop", action: m.parar).buttonStyle(BotonGrande())
            }
        }
    }

    @ViewBuilder private var recordatorio: some View {
        Text("Tell everyone first").font(.headline)
        Text("Let the people in the meeting know you’re recording. In many places you need their permission.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Button("They know. Record", action: m.avisadoYa).buttonStyle(BotonGrande())
        Button("Not now") { m.pideAviso = false }.buttonStyle(BotonSuave())
    }

    private func color(_ t: Modelo.Tono) -> Color {
        switch t { case .nada: return .secondary; case .bien: return .green; case .ojo: return Tinta.ambar; case .rojo: return Tinta.rojo }
    }
}

// MARK: - Ajustes

struct VistaAjustes: View {
    @ObservedObject var m: Modelo
    var body: some View {
        Form {
            Section {
                Picker("Record", selection: $m.conMicro) {
                    Text("Meeting and my microphone").tag(true)
                    Text("Meeting only").tag(false)
                }
                if m.conMicro {
                    Picker("Microphone", selection: Binding(get: { m.micUid ?? "" }, set: { m.micUid = $0.isEmpty ? nil : $0 })) {
                        Text("Same as this Mac (\(m.nombreMic))").tag("")
                        ForEach(m.entradas) { Text($0.nombre).tag($0.id) }
                    }
                }
                Toggle(isOn: $m.escuchar) {
                    Text("Use this Mac’s audio when I record on my Kode")
                    Text("If the Kode is connected when you press its blue button.")
                }
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { m.alInicio }, set: { m.ponerInicio($0) }))
                if m.inicioPendiente { Text("Turn it on in System Settings > General > Login Items.").font(.callout).foregroundStyle(.secondary) }
                Toggle(isOn: Binding(get: { m.copia }, set: { if $0 && m.carpeta == nil { m.elegirCarpeta() } else { m.copia = $0 } })) {
                    Text("Also save what this Mac hears, as it records")
                    Text("About 115 MB per hour.")
                }
                if m.copia { LabeledContent("Folder") { Button(m.nombreCarpeta, action: m.elegirCarpeta) } }
            }
            Section {
                Toggle(isOn: $m.bajar) {
                    Text("Copy recordings to this Mac")
                    Text("The new ones, every time you connect your Kode. They stay on the Kode too.")
                }
                if m.bajar {
                    LabeledContent("Folder") { Button(URL(fileURLWithPath: m.biblioteca).lastPathComponent, action: m.elegirBiblioteca) }
                    Toggle(isOn: $m.catalogar) {
                        Text("Name and tag them with Claude")
                        Text(m.hayAgente ? "Turned into text on this Mac. The text goes to Claude, the audio doesn’t. Names show up on your Kode." : "Needs Claude Code and whisper.cpp on this Mac.")
                    }
                    .disabled(!m.hayAgente && !m.catalogar)
                }
            }
            Section("Permissions") {
                permiso("Microphone", m.micPermiso == .si ? "Allowed" : (m.micPermiso == .no ? "Off" : "Not asked yet"), "Privacy_Microphone")
                permiso("System audio", m.audioOk ? "Working" : "Not checked yet", "Privacy_AudioCapture")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 680)
        .onAppear { m.mirarPermisos() }
    }
    private func permiso(_ n: String, _ v: String, _ panel: String) -> some View {
        LabeledContent(n) { HStack { Text(v); Button("Open") { m.abrirAjustes(panel) } } }
    }
}

// MARK: - La bienvenida

struct Bienvenida: View {
    @ObservedObject var m: Modelo
    @State var paso = 0
    var cerrar: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch paso {
                case 0: pagina(nil, "Meetings, straight to your Kode", "Minutes records what your Mac plays and your microphone, and saves it on your Kode’s card. The audio never goes to the internet.") { kode }
                case 1: pagina("mic.fill", "Your side", "Minutes needs your microphone so your voice is in the recording.") { micro }
                case 2: pagina("speaker.wave.2.fill", "Their side", "Minutes needs this Mac’s sound to hear the others. It doesn’t change your volume or your headphones.") { sistema }
                default: pagina("checkmark.circle.fill", "You’re set", "Connect your Kode, open Minutes on it and press the blue button. Minutes for Mac never starts recording by itself.") { final }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                if paso > 0 { Button("Back") { m.pararPrueba(); paso -= 1 } }
                Spacer()
                HStack(spacing: 6) { ForEach(0..<4, id: \.self) { Circle().fill($0 == paso ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary)).frame(width: 6, height: 6) } }
                Spacer()
                Button(paso == 3 ? "Done" : (listo ? "Continue" : "Skip for now")) {
                    m.pararPrueba()
                    if paso == 3 { m.hecho = true; cerrar() } else { paso += 1 }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 480, height: 440)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.mirarPermisos() }
    }

    private var conectado: Bool { m.estado.kode == .listo || m.estado.kode == .viejo || m.estado.kode == .otraApp }
    private var listo: Bool { paso == 0 ? conectado : (paso == 1 ? m.micPermiso == .si : (paso == 2 ? m.audioOk : true)) }

    private func pagina<C: View>(_ icono: String?, _ t: String, _ d: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 14) {
            Group {
                if let i = icono { Image(systemName: i).font(.system(size: 44)).foregroundStyle(paso == 3 ? Color.green : Tinta.rojo) }
                else { Image(nsImage: Dibujos.app).resizable().frame(width: 76, height: 76) }
            }
            .frame(height: 80)
            Text(t).font(.title2.weight(.bold))
            Text(d).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 360).fixedSize(horizontal: false, vertical: true)
            c().padding(.top, 8)
        }
        .padding(.horizontal, 40)
    }

    private func estado(_ ok: Bool, _ t: String) -> some View {
        Label { Text(t).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dotted").foregroundStyle(ok ? Color.green : Color.secondary)
        }
    }

    private var kode: some View {
        VStack(alignment: .leading, spacing: 8) {
            estado(!m.estado.kodes.isEmpty, m.estado.kodes.isEmpty ? "Connect your Kode with a USB cable" : "Kode connected")
            switch m.estado.kode {
            case .listo: estado(true, "Minutes is open on it")
            case .viejo: estado(false, "Update Minutes on your Kode")
            case .elegir: Picker("", selection: Binding(get: { m.kode ?? "" }, set: { m.kode = $0 })) {
                Text("Choose your Kode").tag(""); ForEach(m.estado.kodes) { Text($0.corto).tag($0.id) }
            }.labelsHidden().frame(width: 200)
            default: estado(false, "Open Minutes on it (get it at apps.kode.diy)")
            }
        }
    }
    @ViewBuilder private var micro: some View {
        switch m.micPermiso {
        case .si: estado(true, "Microphone allowed")
        case .sinPedir: Button("Allow microphone", action: m.pedirMicro).controlSize(.large)
        case .no:
            VStack(spacing: 10) {
                Text("The microphone is turned off for Minutes.").font(.callout)
                Button("Open Microphone settings") { m.abrirAjustes("Privacy_Microphone") }.controlSize(.large)
            }
        }
    }
    @ViewBuilder private var sistema: some View {
        if m.audio == .escuchando {
            VStack(spacing: 10) {
                Medidor(nombre: "Meeting", nivel: m.nivelPrueba).frame(width: 260)
                Text("Listening. Choose Allow if your Mac asks. You’ll hear a short sound.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        } else if m.audio == .silencio {
            VStack(spacing: 10) {
                Text("Nothing came through. Turn on Minutes for Mac under System Audio Recording.").font(.callout).multilineTextAlignment(.center)
                HStack {
                    Button("Open System Audio settings") { m.abrirAjustes("Privacy_AudioCapture") }
                    Button("Try again", action: m.probarAudio)
                }.controlSize(.large)
            }
        } else if m.audioOk || m.audio == .oido {
            VStack(spacing: 10) {
                estado(true, "Minutes can hear this Mac")
                if m.audio == .oido { Medidor(nombre: "Meeting", nivel: m.nivelPrueba).frame(width: 260) }
            }
        } else {
            VStack(spacing: 8) {
                Button("Allow and test", action: m.probarAudio).controlSize(.large)
                Text("Plays a short sound to check it works.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var final: some View {
        VStack(spacing: 10) {
            if m.alInicio { estado(true, "Opens when you log in") } else {
                Button("Open at login") { m.ponerInicio(true) }.controlSize(.large)
                Text(m.inicioPendiente ? "Turn it on in System Settings > General > Login Items." : "The blue button only uses your Mac’s audio while this app is open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Always tell people when you record them.").font(.callout).padding(.top, 6)
        }
    }
}

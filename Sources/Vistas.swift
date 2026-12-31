// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// El medidor de la prueba de sonido de la bienvenida.
struct Medidor: View {
    let nombre: String, nivel: Float
    var body: some View {
        HStack(spacing: 10) {
            Text(nombre).font(Ola.letra(13)).frame(width: 58, alignment: .leading)
            GeometryReader { g in
                let n = Int(g.size.width / 7)
                HStack(spacing: 3) {
                    ForEach(0..<n, id: \.self) { i in Capsule().fill(Float(i) < nivel * Float(n) ? Ola.rojo : Color(hex: 0xE9D3A6)).frame(width: 4) }
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(nombre) level")
        .accessibilityValue("\(Int(nivel * 100)) percent")
    }
}

/// Una tarjeta crema con lo que ha pasado.
struct Nota: View {
    let titulo: String, detalle: String
    var bueno = false
    var accion: (String, () -> Void)?
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: bueno ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(bueno ? Ola.verde : Ola.vino)
            VStack(alignment: .leading, spacing: 2) {
                Text(titulo).font(Ola.letra(14, fuerte: true))
                Text(detalle).font(.callout).fixedSize(horizontal: false, vertical: true)
                if let a = accion { Button(a.0, action: a.1).buttonStyle(.plain).font(.callout.weight(.semibold)).underline().foregroundStyle(Ola.vino).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
        .modifier(Tarjeta())
    }
}

// MARK: - El panel de la barra de menús

struct Panel: View {
    @ObservedObject var m: Modelo
    var ajustes: () -> Void = {}, bienvenida: () -> Void = {}, salir: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Escena(mac: enMac, reunion: enMac ? m.estado.reunion : 0, tu: llevaMicro ? m.estado.tu : 0, ms: grabando ? m.estado.ms : nil,
                   anda: grabando && m.panelALaVista, etiquetas: enMac, conTu: enMac ? m.estado.conMicro : m.conMicro && !m.sinMic && !m.estado.vozKode)
            VStack(spacing: 10) {
                if m.pideAviso { recordatorio } else { principal }
            }
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 12)
            HStack(spacing: 14) {
                Button("Settings…", action: ajustes)
                Spacer()
                Button("Quit", action: salir)
            }
            .buttonStyle(.plain).font(Ola.letra(14)).foregroundStyle(Ola.crema)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            .background(Franja(fondo: Ola.rojo, capas: [Ola.vino], arriba: 6))
        }
        .frame(width: 300)
        .background(Ola.rojo)
        .environment(\.colorScheme, .light)
    }

    private var enMac: Bool { m.estado.grabando == .conMac || m.estado.grabando == .cerrando }
    private var grabando: Bool { enMac || m.estado.grabando == .conMicro }
    private var llevaMicro: Bool { enMac && m.estado.conMicro }
    /// Se quiere el micro y lo que se graba, o se grabaría ahora, va sin él.
    private var faltaMicro: Bool {
        guard m.hecho, m.conMicro, !m.estado.vozKode else { return false }
        switch m.estado.grabando {
        case .no: return m.sinMic
        case .conMac, .cerrando: return !m.estado.conMicro
        case .abriendo, .conMicro: return false
        }
    }

    @ViewBuilder private var principal: some View {
        // sobre el rojo, la crema solo se lee bien en grande: lo pequeño va en tarjetas
        Text(m.frase.texto).font(Ola.letra(19, fuerte: true)).foregroundStyle(Ola.crema).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        if let t = m.entra { etiqueta(t, 13) }
        if enMac && m.estado.vozKode { Text("Keep your Kode close to you").font(.callout).modifier(Tarjeta()) }
        if m.hecho && !m.audioOk && m.estado.grabando == .no && m.escuchar { sonidoSinPoner }
        if m.estado.kodes.count > 1 && m.estado.grabando == .no {
            Picker("Kode", selection: Binding(get: { m.kode ?? "" }, set: { m.kode = $0.isEmpty ? nil : $0 })) {
                if m.estado.kode == .elegir { Text("Choose…").tag("") }
                ForEach(m.estado.kodes) { Text($0.corto).tag($0.id) }
            }
            .modifier(Tarjeta())
        }
        if let a = m.estado.aviso, m.estado.grabando == .conMicro, m.escuchar {
            // grabando con el Kode sin haberlo pedido: por qué. El arreglo es el botón de abajo, y solo ese
            let t = m.texto(a); Nota(titulo: t.titulo, detalle: t.detalle, bueno: t.bueno)
        } else if enMac {
            if m.estado.reunionMuda || m.estado.sinSonido {
                Nota(titulo: m.estado.sinSonido ? "No sound from this Mac" : "No meeting audio yet", detalle: "If people are talking, this Mac may be blocking it.", accion: ("Open Privacy settings", { m.abrirAjustes("Privacy_AudioCapture") }))
            } else if llevaMicro && m.estado.micMudo {
                Nota(titulo: "Your mic is silent", detalle: "Check the microphone in Settings.")
            }
            if m.recuerda { Text("Remember to tell everyone you’re recording.").font(.callout).modifier(Tarjeta()) }
        } else if let a = m.estado.aviso, m.estado.grabando != .abriendo {
            let t = m.texto(a)
            Nota(titulo: t.titulo, detalle: t.detalle, bueno: t.bueno)
        } else if m.estado.kode == .viejo && m.estado.grabando == .no {
            Nota(titulo: "Update Minutes on your Kode", detalle: "This version records from here, but not with the Kode’s blue button, and it stops if you unplug it.")
        }
        if faltaMicro {
            if m.sinMic { Nota(titulo: "Your mic is off", detalle: enMac ? "This recording has the others, but not you." : "The others get recorded, but you don’t.", accion: ("Turn on my mic", m.activarMic)) }
            else { Nota(titulo: "Your mic is off", detalle: "It joins from your next recording.") }
        }
        botones
        if m.estado.grabando == .no && (m.frasePagina != nil || m.hayPagina) {
            if let t = m.frasePagina {
                HStack(spacing: 8) { if !m.estado.sinSitio { Image(systemName: "arrow.triangle.2.circlepath") }; Text(t).font(.callout).fixedSize(horizontal: false, vertical: true) }.modifier(Tarjeta())
            }
            if m.hayPagina { Button("See my recordings", action: m.verPagina).buttonStyle(Pildora()) }
        }
    }

    /// Texto pequeño sobre el rojo: en su píldora de vino, que sí se lee.
    private func etiqueta(_ t: String, _ n: CGFloat) -> some View {
        Text(t).font(Ola.letra(n)).foregroundStyle(Ola.crema).padding(.horizontal, 12).padding(.vertical, 4).background(Ola.vino, in: Capsule())
    }

    private var sonidoSinPoner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This Mac’s sound isn’t set up").font(Ola.letra(14, fuerte: true))
            switch m.audio {
            case .escuchando: Text("Listening. Choose Allow if your Mac asks. You’ll hear a short sound.").font(.callout).fixedSize(horizontal: false, vertical: true)
            case .silencio:
                Text("Nothing came through. Turn on Minutes for Mac under System Audio Recording.").font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open settings") { m.abrirAjustes("Privacy_AudioCapture") }
                    Button("Try again", action: m.probarAudio)
                }.buttonStyle(Pildora(borde: true, ancha: false))
            default:
                Text("Until you test it, a meeting could be recorded without it.").font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Allow and test", action: m.probarAudio).buttonStyle(Pildora(principal: true))
            }
        }
        .modifier(Tarjeta())
    }

    @ViewBuilder private var botones: some View {
        if !m.hecho {
            Button("Finish setting up", action: bienvenida).buttonStyle(Pildora(principal: true))
        } else {
            switch m.estado.grabando {
            case .no:
                Button("Record meeting", action: m.grabar).buttonStyle(Pildora(principal: true)).disabled(!m.puedeGrabar)
                if m.estado.kode == .listo && m.escuchar {
                    etiqueta("Or press the blue button on your Kode.", 12)
                }
            case .abriendo:
                Button("Starting…") {}.buttonStyle(Pildora(principal: true)).disabled(true)
            case .conMac:
                Button("Stop", action: m.parar).buttonStyle(Pildora(principal: true))
            case .cerrando:
                Button("Saving…") {}.buttonStyle(Pildora(principal: true)).disabled(true)
            case .conMicro:
                if m.estado.kode == .listo {
                    Button("Record this Mac", action: m.grabar).buttonStyle(Pildora(principal: true))
                    Button("Stop", action: m.parar).buttonStyle(Pildora())
                } else { Button("Stop", action: m.parar).buttonStyle(Pildora(principal: true)) }
            }
        }
    }

    @ViewBuilder private var recordatorio: some View {
        Text("Tell everyone first").font(Ola.letra(22, fuerte: true)).foregroundStyle(Ola.crema)
        Text("Let the people in the meeting know you’re recording. In many places you need their permission.")
            .font(.callout).fixedSize(horizontal: false, vertical: true).modifier(Tarjeta())
        Button("They know. Record", action: m.avisadoYa).buttonStyle(Pildora(principal: true))
        Button("Not now") { m.pideAviso = false }.buttonStyle(Pildora())
    }
}

// MARK: - Ajustes

struct VistaAjustes: View {
    @ObservedObject var m: Modelo
    var body: some View {
        VStack(spacing: 0) {
            Franja(fondo: Ola.ambar, capas: [Ola.naranja, Ola.rojo, Ola.crema]).frame(height: 46)
            formulario
        }
        .background(Ola.crema)
        .tint(Ola.naranja)
        .environment(\.colorScheme, .light)
        .frame(width: 460, height: 720)
        .onAppear { m.mirarPermisos() }
    }
    private var formulario: some View {
        Form {
            Section {
                Picker("Record", selection: $m.conMicro) {
                    Text("Meeting and my microphone").tag(true)
                    Text("Meeting only").tag(false)
                }
                if m.conMicro {
                    Picker("Microphone", selection: Binding(get: { m.micUid ?? "" }, set: { m.micUid = $0.isEmpty ? nil : $0 })) {
                        Text("Automatic").tag("")
                        ForEach(m.entradas) { Text($0.nombre).tag($0.id) }
                    }
                    segunda("This Mac’s mic. With headphones on, your voice comes from the Kode’s mic.")
                }
                Toggle(isOn: $m.escuchar) {
                    Text("Use this Mac’s audio when I record on my Kode")
                    segunda("If the Kode is connected when you press its blue button.")
                }
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { m.alInicio }, set: { m.ponerInicio($0) }))
                if m.inicioPendiente { Text("Turn it on in System Settings > General > Login Items.").font(.callout).foregroundStyle(.secondary) }
                Toggle(isOn: Binding(get: { m.copia }, set: { if $0 && m.carpeta == nil { m.elegirCarpeta() } else { m.copia = $0 } })) {
                    Text("Also save what this Mac hears, as it records")
                    segunda("About 115 MB per hour.")
                }
                if m.copia { LabeledContent("Folder") { Button(m.nombreCarpeta, action: m.elegirCarpeta) } }
            }
            Section {
                Toggle(isOn: $m.bajar) {
                    Text("Copy recordings to this Mac")
                    segunda("The new ones, every time you connect your Kode. They stay on the Kode too.")
                }
                if m.bajar {
                    LabeledContent("Folder") { Button(URL(fileURLWithPath: m.biblioteca).lastPathComponent, action: m.elegirBiblioteca) }
                    Toggle(isOn: $m.catalogar) {
                        Text("Name and tag them with Claude")
                        segunda(m.hayAgente ? "Turned into text on this Mac. The text goes to Claude, the audio doesn’t. Names show up on your Kode." : "Needs Claude Code and whisper.cpp on this Mac.")
                    }
                    .disabled(!m.hayAgente && !m.catalogar)
                    if let v = m.voces {
                        HStack {
                            Label(v ? "Tells speakers apart" : "Add the speakers model to tell voices apart", systemImage: v ? "person.2.fill" : "person.2")
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("How") { NSWorkspace.shared.open(URL(string: "https://github.com/luismiKode/minutes-for-mac#speakers")!) }
                                .accessibilityLabel("How to tell speakers apart")
                        }
                    }
                }
            }
            Section("Permissions") {
                if m.micPermiso == .sinPedir { LabeledContent("Microphone") { HStack { segunda("Not asked yet"); Button("Allow", action: m.pedirMicro) } } }
                else { permiso("Microphone", m.micPermiso == .si ? "Allowed" : "Off", "Privacy_Microphone") }
                LabeledContent("System audio") {
                    HStack {
                        segunda(m.audioOk ? "Working" : (m.audio == .escuchando ? "Listening…" : m.audio == .silencio ? "Nothing came through" : "Not checked yet"))
                        if !m.audioOk { Button("Allow and test", action: m.probarAudio) }
                        Button("Open") { m.abrirAjustes("Privacy_AudioCapture") }
                    }
                }
                LabeledContent("Notifications") {
                    HStack {
                        segunda(m.avisos == .si ? "Allowed" : m.avisos == .no ? "Off" : "Not asked yet")
                        if m.avisos != .si { Button(m.avisos == .sinPedir ? "Allow" : "Open", action: m.pedirAvisos) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
    /// La segunda línea de un ajuste, oscura: el gris del sistema no se lee bien sobre la crema.
    private func segunda(_ t: String) -> some View { Text(t).font(.subheadline).foregroundStyle(Color(hex: 0x5C4A36)) }
    private func permiso(_ n: String, _ v: String, _ panel: String) -> some View {
        LabeledContent(n) { HStack { segunda(v); Button("Open") { m.abrirAjustes(panel) } } }
    }
}

// MARK: - La bienvenida

struct Bienvenida: View {
    @ObservedObject var m: Modelo
    @State var paso = 0
    var cerrar: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Escena()
            ZStack {
                switch paso {
                case 0: pagina(nil, "Meetings, straight to your Kode", "Minutes records what your Mac plays and your microphone, and saves it on your Kode’s card. The audio never goes to the internet.") { kode }
                case 1: pagina("mic.fill", "Your side", "Minutes needs your microphone so your voice is in the recording.") { micro }
                case 2: pagina("speaker.wave.2.fill", "Their side", "Minutes needs this Mac’s sound to hear the others. It doesn’t change your volume or your headphones.") { sistema }
                default: pagina("checkmark.circle.fill", "You’re set", "Connect your Kode, open Minutes on it and press the blue button. Minutes for Mac never starts recording by itself.") { final }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button("Back") { m.pararPrueba(); paso -= 1 }.buttonStyle(Pildora(borde: true, ancha: false)).opacity(paso > 0 ? 1 : 0).disabled(paso == 0)
                Spacer()
                HStack(spacing: 6) { ForEach(0..<4, id: \.self) { Circle().fill($0 == paso ? Ola.tinta : Color(hex: 0xD9BE8C)).frame(width: 7, height: 7) } }
                    .accessibilityElement().accessibilityLabel("Step \(paso + 1) of 4")
                Spacer()
                Button(paso == 3 ? "Done" : (listo ? "Continue" : "Skip for now")) {
                    m.pararPrueba()
                    if paso == 3 { m.hecho = true; cerrar() } else { paso += 1 }
                }
                .buttonStyle(Pildora(principal: listo, borde: !listo, ancha: false))
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 480, height: 540)
        .background(Ola.crema)
        .foregroundStyle(Ola.tinta)
        .tint(Ola.naranja)
        .environment(\.colorScheme, .light)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in m.mirarPermisos() }
    }

    private var conectado: Bool { m.estado.kode == .listo || m.estado.kode == .viejo || m.estado.kode == .otraApp }
    private var listo: Bool { paso == 0 ? conectado : (paso == 1 ? m.micPermiso == .si : (paso == 2 ? m.audioOk : true)) }

    private func pagina<C: View>(_ icono: String?, _ t: String, _ d: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 10) {
            if let i = icono { Image(systemName: i).font(.system(size: 30)).foregroundStyle(paso == 3 ? Ola.verde : Ola.vino).frame(height: 36).accessibilityHidden(true) }
            Text(t).font(Ola.letra(23, fuerte: true)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text(d).multilineTextAlignment(.center).frame(maxWidth: 380).fixedSize(horizontal: false, vertical: true)
            c().padding(.top, 8)
        }
        .padding(.horizontal, 40)
    }

    private func estado(_ ok: Bool, _ t: String) -> some View {
        Label { Text(t).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dotted").foregroundStyle(ok ? Ola.verde : Ola.tinta)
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
        case .sinPedir: Button("Allow microphone", action: m.pedirMicro).buttonStyle(Pildora(principal: true, ancha: false))
        case .no:
            VStack(spacing: 10) {
                Text("The microphone is turned off for Minutes.").font(.callout)
                Button("Open Microphone settings") { m.abrirAjustes("Privacy_Microphone") }.buttonStyle(Pildora(principal: true, ancha: false))
            }
        }
    }
    @ViewBuilder private var sistema: some View {
        if m.audio == .escuchando {
            VStack(spacing: 10) {
                Medidor(nombre: "Meeting", nivel: m.nivelPrueba).frame(width: 260)
                Text("Listening. Choose Allow if your Mac asks. You’ll hear a short sound.").font(.callout).multilineTextAlignment(.center)
            }
        } else if m.audio == .silencio {
            VStack(spacing: 10) {
                Text("Nothing came through. Turn on Minutes for Mac under System Audio Recording.").font(.callout).multilineTextAlignment(.center)
                HStack {
                    Button("Open System Audio settings") { m.abrirAjustes("Privacy_AudioCapture") }
                    Button("Try again", action: m.probarAudio)
                }.buttonStyle(Pildora(borde: true, ancha: false))
            }
        } else if m.audioOk || m.audio == .oido {
            VStack(spacing: 10) {
                estado(true, "Minutes can hear this Mac")
                if m.audio == .oido { Medidor(nombre: "Meeting", nivel: m.nivelPrueba).frame(width: 260) }
            }
        } else {
            VStack(spacing: 8) {
                Button("Allow and test", action: m.probarAudio).buttonStyle(Pildora(principal: true, ancha: false))
                Text("Plays a short sound to check it works.").font(.caption)
            }
        }
    }
    private var final: some View {
        VStack(spacing: 10) {
            if m.alInicio { estado(true, "Opens when you log in") } else {
                Button("Open at login") { m.ponerInicio(true) }.buttonStyle(Pildora(borde: true, ancha: false))
                Text(m.inicioPendiente ? "Turn it on in System Settings > General > Login Items." : "The blue button only uses your Mac’s audio while this app is open.")
                    .font(.caption).multilineTextAlignment(.center)
            }
            if m.avisos == .si { estado(true, "Will tell you if it records without this Mac’s sound") }
            else if m.avisos == .sinPedir { Button("Allow notifications", action: m.pedirAvisos).buttonStyle(Pildora(borde: true, ancha: false)) }
            Text("Always tell people when you record them.").font(.callout).padding(.top, 6)
        }
    }
}

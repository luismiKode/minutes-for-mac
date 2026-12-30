// SPDX-License-Identifier: GPL-3.0-or-later
//
// Minutes for Mac: la app de la barra de menús que da al Kode el audio de una reunión. Con --cli, la línea de comandos de pruebas.

import AppKit
import SwiftUI
@preconcurrency import UserNotifications

Ola.registrarLetra()
if let i = CommandLine.arguments.firstIndex(of: "--cli") { exit(Ordenes.correr(Array(CommandLine.arguments[(i + 1)...]))) }

@MainActor
final class Aplicacion: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private let m = Modelo()
    private var barra: NSStatusItem!
    private let panel = NSPopover()
    private var ventanas = [String: NSWindow]()
    private var dibujo: Barra?, cerrado = Date.distantPast

    func applicationDidFinishLaunching(_ n: Notification) {
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 { NSApp.terminate(nil); return }
        NSApp.mainMenu = menu()
        barra = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        barra.button?.target = self
        barra.button?.action = #selector(pulsar)
        barra.button?.imagePosition = .imageLeading
        barra.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        panel.behavior = .transient
        panel.appearance = NSAppearance(named: .aqua)          // igual en claro y en oscuro
        m.panelALaVista = false
        panel.delegate = self
        let h = NSHostingController(rootView: Panel(m: m, ajustes: { [weak self] in self?.ajustes() }, bienvenida: { [weak self] in self?.bienvenida() }, salir: { NSApp.terminate(nil) }))
        h.sizingOptions = .preferredContentSize
        panel.contentViewController = h
        m.alEstado = { [weak self] in self?.pintar() }
        m.alAcabarMal = { [weak self] in self?.abrirPanel() }        // lo que ha pasado se dice, aunque el panel esté cerrado
        m.alAvisar = { [weak self] in self?.avisar($0) }
        m.pedirAvisos = { [weak self] in self?.pedirAvisos() }
        UNUserNotificationCenter.current().delegate = self
        mirarAvisos()
        m.empezar()
        pintar()
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { let s = DispatchSemaphore(value: 0); self?.m.motor.pedir(.irse(s)); _ = s.wait(timeout: .now() + 2) }
        }
        c.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.m.motor.despertar() } }
        if !m.hecho { bienvenida() }
    }

    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard barra != nil else { return .terminateNow }
        let g = m.estado.grabando
        if g == .conMac || g == .abriendo {
            let a = NSAlert()
            a.messageText = "Quit while recording?"
            a.informativeText = m.estado.adpcm ? "The recording will be closed and saved on your Kode." : "Your Kode will keep recording with its own mic."
            a.addButton(withTitle: "Quit"); a.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        let f = DispatchSemaphore(value: 0)
        m.motor.pedir(.adios(f)); _ = f.wait(timeout: .now() + 2)
        return .terminateNow
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool { if m.hecho { abrirPanel() } else { bienvenida() }; return false }

    private func pintar() {
        guard let b = barra?.button else { return }
        let e = m.estado, q = Barra.de(e)
        if q != dibujo { dibujo = q; b.image = Dibujos.barra(q) }
        let titulo = q.titulo(e.ms)
        if !titulo.isEmpty {
            b.attributedTitle = NSAttributedString(string: " " + titulo, attributes: [.foregroundColor: Dibujos.color(q), .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)])
        } else if !b.title.isEmpty { b.title = "" }
        let t = q.voz(e.ms) ?? "Minutes: " + m.frase.texto
        if b.toolTip != t { b.toolTip = t; b.setAccessibilityLabel(t) }
    }

    // MARK: Avisos

    private func mirarAvisos() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] s in
            let p: Permiso = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional ? .si : s.authorizationStatus == .notDetermined ? .sinPedir : .no
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.m.avisos = p } }
        }
    }
    private func pedirAvisos() {
        if m.avisos == .no { if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(u) }; return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.mirarAvisos() } } }
    }
    /// Notificación del sistema; sin permiso para ellas, el panel se abre solo (el vigía ya no repite).
    private func avisar(_ a: Alerta) {
        let n = UNMutableNotificationContent()
        n.title = a.titulo; n.body = a.detalle; n.sound = .default
        let centro = UNUserNotificationCenter.current()
        centro.getNotificationSettings { [weak self] s in
            if s.authorizationStatus == .authorized || s.authorizationStatus == .provisional {
                centro.add(UNNotificationRequest(identifier: a.clase.rawValue, content: n, trigger: nil)) { e in
                    if e != nil { DispatchQueue.main.async { MainActor.assumeIsolated { self?.abrirPanel() } } }
                }
            } else { DispatchQueue.main.async { MainActor.assumeIsolated { self?.abrirPanel() } } }
        }
    }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler f: @escaping (UNNotificationPresentationOptions) -> Void) { f([.banner, .sound]) }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler f: @escaping () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.abrirPanel() } }
        f()
    }

    @objc private func pulsar() { if panel.isShown { panel.performClose(nil) } else if Date().timeIntervalSince(cerrado) > 0.2 { abrirPanel(); NSApp.activate(ignoringOtherApps: true) } }
    private func abrirPanel() {
        guard let b = barra?.button, !panel.isShown else { return }
        m.mirarPermisos()
        mirarAvisos()
        m.panelALaVista = true
        panel.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }
    func popoverDidClose(_ n: Notification) { cerrado = Date(); m.pideAviso = false; m.panelALaVista = false }

    private func ventana(_ k: String, _ t: String, _ v: some View) {
        panel.performClose(nil)
        if ventanas[k] == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: v))
            w.appearance = NSAppearance(named: .aqua)
            w.title = t; w.styleMask = [.titled, .closable]; w.isReleasedWhenClosed = false; w.delegate = self
            w.center()
            ventanas[k] = w
        }
        NSApp.activate(ignoringOtherApps: true)
        ventanas[k]?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) { m.pararPrueba(); if let w = n.object as? NSWindow { ventanas = ventanas.filter { $0.value !== w } } }
    private func ajustes() { m.mirarPermisos(); mirarAvisos(); ventana("ajustes", "Minutes for Mac", VistaAjustes(m: m)) }
    private func bienvenida() { ventana("bienvenida", "Minutes for Mac", Bienvenida(m: m, cerrar: { [weak self] in self?.ventanas["bienvenida"]?.close(); self?.abrirPanel() })) }

    private func menu() -> NSMenu {      // no se ve (la app vive en la barra), pero da Cmd-Q y Cmd-W a las ventanas
        let r = NSMenu(), a = NSMenuItem(), s = NSMenu()
        s.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        s.addItem(withTitle: "Quit Minutes for Mac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        a.submenu = s; r.addItem(a)
        return r
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared, d = Aplicacion()
    app.delegate = d
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(d) { app.run() }
}

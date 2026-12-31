#!/usr/bin/env python3
"""Las pruebas de Minutes for Mac sin Kode, sin sonido y sin permisos: la app de verdad (su línea de comandos) contra un Kode de
mentira que lleva los mx.c y cose.c de verdad (kode_host.c), en un pseudoterminal. Alrededor de 1 min. Necesita numpy y scipy.
Los auriculares y el micro del Mac son de mentira (--headphones): la Captura de verdad, con WAV en el sitio de las tarjetas.

  probar.py [caso...]     sin nada, todos. Compila lo que haga falta en ../build/pruebas
  MINUTES_APP=<ruta> probar.py     lo mismo con otra app, la de Windows (windows/Cli), sin lo que solo es de la de Mac
"""
import traceback
import os, re, subprocess, sys, termios, threading, time, tty, wave
import numpy as np
import warnings; warnings.filterwarnings("ignore", message=".*encountered in matmul")      # Accelerate avisa en vano
from scipy import signal

AQUI = os.path.dirname(os.path.abspath(__file__))
MAC = os.path.dirname(AQUI)
MAIN = os.path.join(MAC, "kode")          # copia de los fuentes de Minutes que hablan con el Mac
B = os.path.join(MAC, "build", "pruebas")
DONDE = os.getcwd()
SINVOZ = "v1.3-beta.1"         # la de antes de «can voice»: el Kode 0.0.9 y la app de Mac 1.3
for d in ("v001", "sinvoz", "v13"): os.makedirs(os.path.join(B, d), exist_ok=True)
os.chdir(B)

OTRA = os.environ.get("MINUTES_APP")
if OTRA: OTRA = os.path.abspath(os.path.join(DONDE, OTRA))
PALABRAS = {"Saved": "guardada", "Unplugged": "desenchufadoSigue", "StoppedOnKode": "paradaEnKode", "CardFull": "tarjetaLlena", "NoMinutes": "sinMinutes", "Asleep": "dormido", "KodeMic": "conMicro", ": Pc ": ": conMac "}

def sh(*a): subprocess.run(a, check=True)

def compilar():
    if not os.path.exists("v001/main.swift"):
        for f in os.listdir(MAIN + "/v001"):          # lo último de Minutes 0.0.1: su mx.c y su ayudante
            open("v001/" + f, "wb").write(open(MAIN + "/v001/" + f, "rb").read())
    cc = ["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-DMX_SOLO_HOST", "-I" + AQUI]
    c = [AQUI + "/kode_host.c", AQUI + "/mx_prueba.c"]
    sh(*cc, "-I" + MAIN, '-DMETA_DIR=getenv("TARJETA")', *c, MAIN + "/saca.c", MAIN + "/cose.c", MAIN + "/cinta.c", "-lutil", "-o", "kode2")
    sh(*cc, "-DVIEJO", "-Iv001", *c, "v001/cinta.c", "-lutil", "-o", "kode1")
    def de_git(donde, f):
        t = subprocess.run(["git", "-C", MAC, "show", f"{SINVOZ}:{f}"], check=True, capture_output=True).stdout
        d = donde + "/" + os.path.basename(f)
        if not os.path.exists(d) or open(d, "rb").read() != t: open(d, "wb").write(t)
        return d
    if not OTRA:
        for f in ("mx.c", "mx.h", "cose.c", "cose.h"): de_git("sinvoz", "kode/" + f)
        sh(*cc, "-DSINVOZ", "-Isinvoz", "-I" + MAIN, '-DMETA_DIR=getenv("TARJETA")', *c, MAIN + "/saca.c", "sinvoz/cose.c", MAIN + "/cinta.c", "-lutil", "-o", "kode3")
    if OTRA:
        open("app2", "w").write(f'#!/bin/sh\nshift\nexec "{OTRA}" "$@"\n'); os.chmod("app2", 0o755); return
    sw = ["swiftc", "-swift-version", "5", "-target", os.uname().machine + "-apple-macos14.2", "-O"]
    if not os.path.exists("app1"): subprocess.run(sw + ["v001/main.swift", "-o", "app1"], check=True, stderr=subprocess.DEVNULL)
    if not os.path.exists("app13"):
        fu13 = subprocess.run(["git", "-C", MAC, "ls-tree", "--name-only", SINVOZ, "Sources/"], check=True, capture_output=True, text=True).stdout.split()
        subprocess.run(sw + [de_git("v13", f) for f in fu13] + ["-o", "app13"], check=True, stderr=subprocess.DEVNULL)
    fu = sorted(os.path.join(MAC, "Sources", f) for f in os.listdir(MAC + "/Sources"))
    if not os.path.exists("app2") or any(os.path.getmtime(f) > os.path.getmtime("app2") for f in fu): sh(*sw, *fu, "-o", "app2")

# ---- señales ----

def wav(f, x, hz):
    with wave.open(f, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(hz)
        w.writeframes(np.clip(np.round(x * 32767), -32768, 32767).astype("<i2").tobytes())

def lee(f):
    """La grabación, sea PCM (0.0.2) o ADPCM en 0.0.1 (se decodifica como la app)."""
    d = open(f, "rb").read()
    if d[20] == 1: return np.frombuffer(d[60:len(d) - len(d) % 2], "<i2").astype(float) / 32768
    paso = [int(x) for x in re.search(r"pasos: \[Int\] = \[(.*?)\]", open(MAC + "/Sources/Codigo.swift").read(), re.S)[1].replace("\n", " ").split(",")]
    sal = [-1, -1, -1, -1, 2, 4, 6, 8]; out = []
    for i in range(60, len(d) - 511, 512):
        b = d[i:i + 512]; p = int.from_bytes(b[:2], "little", signed=True); k = b[2]; out.append(p)
        for v in b[4:]:
            for c in (v & 15, v >> 4):
                s = paso[k]; q = s >> 3
                if c & 4: q += s
                if c & 2: q += s >> 1
                if c & 1: q += s >> 2
                p = max(-32768, min(32767, p - q if c & 8 else p + q)); k = max(0, min(88, k + sal[c & 7])); out.append(p)
    return np.array(out, float) / 32768

def voz(seg, hz, semilla, nivel):
    """Algo con la forma de una voz: sílabas de ruido con el espectro de la voz, y pausas."""
    r = np.random.default_rng(semilla); n = int(seg * hz)
    x = signal.sosfilt(signal.butter(2, [120, 3500], "band", fs=hz, output="sos"), r.normal(size=n)) + 0.12 * signal.sosfilt(signal.butter(4, [3500, 7000], "band", fs=hz, output="sos"), r.normal(size=n))
    e = np.zeros(n); t = 0.3
    while t < seg - 0.2:
        d = r.uniform(0.08, 0.3); a, b = int(t * hz), int(min(seg, t + d) * hz)
        e[a:b] = np.hanning(b - a) * r.uniform(0.5, 1); t += d + (r.uniform(0.5, 1.2) if r.random() < 0.12 else r.uniform(0, 0.08))
    x *= e
    act = e > 0.3
    return x * 10 ** (nivel / 20) / np.sqrt(np.mean(x[act] ** 2))

db = lambda v: 10 * np.log10(np.maximum(v, 1e-14))

# ---- correr ----

class Kode:
    def __init__(k, exe, nombre, *a):
        k.wav = nombre + ".wav"; k.log = []
        k.p = subprocess.Popen(["./" + exe, "--wav", k.wav, "--espera", *map(str, a)], stderr=subprocess.PIPE, text=True)
        linea = k.p.stderr.readline()
        assert len(linea.split()) > 1, f"el Kode de mentira {exe} no arranca: {linea!r}, salida {k.p.poll()}"
        k.tty = linea.split()[1]
        threading.Thread(target=lambda: [k.log.append(l.strip()) for l in k.p.stderr], daemon=True).start()
    def fin(k, t=40):
        try: k.p.wait(t)
        except subprocess.TimeoutExpired: k.p.kill(); k.log.append("NO ACABA")
        time.sleep(0.05); return "\n".join(k.log)

def app(k, *a, exe="app2", t=45):
    c = ["./" + exe, "--cli", "run", "--port", k.tty] if exe != "app1" else ["./app1", "run", "--port", k.tty]
    r = subprocess.run(c + [str(x) for x in a], capture_output=True, text=True, timeout=t)
    s = r.stdout + r.stderr
    if OTRA:
        for k, v in PALABRAS.items(): s = s.replace(k, v)
    return s

fallos = []; salida = {}; cerrojo = threading.Lock()
def di(caso, ok, txt):
    with cerrojo:
        salida.setdefault(caso, []).append(("  ok   " if ok else "  MAL  ") + txt)
        if not ok: fallos.append(caso)

def comparar(caso, f, ref, min_snr, max_nivel=0.5):
    """La grabación contra el original a 16 kHz: nivel y ruido por banda, y si falta o sobra alguna muestra."""
    x = lee(f); hz = 16000
    c = signal.correlate(x, ref[hz:hz * 3], "valid", method="fft"); d = int(np.argmax(np.abs(c))) - hz
    def desfase(t):          # cuánto se ha corrido a los t segundos, con decimales
        a = int(t * hz); r = ref[a:a + 8000]; s = x[a + d - 40:a + d + 8040]
        q = signal.correlate(s, r, "valid"); i = int(np.argmax(q)); i = min(max(i, 1), len(q) - 2)
        return i - 40 + 0.5 * (q[i - 1] - q[i + 1]) / (q[i - 1] - 2 * q[i] + q[i + 1])
    dur = len(ref) / hz
    ts = np.arange(1, dur - 1.2, 0.5); ts = [t for t in ts if np.sum(ref[int(t * hz):int(t * hz) + 8000] ** 2) > 2]; des = np.array([desfase(t) for t in ts])
    a, b = hz, int((dur - 1) * hz)
    frac = np.median(des); R = np.fft.rfft(ref); R *= np.exp(-2j * np.pi * np.fft.rfftfreq(len(ref)) * frac); rr = np.fft.irfft(R, len(ref))
    y = x[a + d:b + d]; r = rr[a:b]; e = y - r
    filas = []; ok = True
    for lo, hi in ((100, 1000), (1000, 4000), (4000, 6500), (6500, 7000)):
        s = signal.butter(6, [lo, hi], "band", fs=hz, output="sos"); g = lambda v: np.mean(signal.sosfilt(s, v)[800:] ** 2)
        dn, sn = db(g(y)) - db(g(r)), db(g(r)) - db(g(e)); filas.append(f"{lo}-{hi} Hz: nivel {dn:+.2f} dB, ruido {-sn:.0f} dB")
        ok &= bool(abs(dn) < max_nivel and (sn > min_snr or lo == 6500))      # en el borde manda la diferencia entre los dos filtros
    di(caso, ok, "; ".join(filas))
    di(caso, np.ptp(des) < 1, f"muestras perdidas o repetidas: {np.ptp(des):.2f} de variación en {dur:.0f} s")

def tramos_mudos(x, umbral=0.02):
    v = np.sqrt(np.convolve(x ** 2, np.ones(160) / 160, "valid")); m = v < umbral
    return int(m.sum())

def tono(hz_t, seg, hz, a=0.2): return a * np.sin(2 * np.pi * hz_t * np.arange(int(seg * hz)) / hz)

# ---- los casos ----

def pcm():
    k = Kode("kode2", "pcm", "--serie"); s = app(k, "--meeting", "m.wav", "--mic", "y.wav", "--flat", "--copy", "pcm-copia.wav"); l = k.fin()
    di("pcm", "pcm16" in s and "guardada" in s and "huecos=0 desbordes=0" in l, s.strip().splitlines()[-1])
    comparar("pcm", k.wav, REF, 45)
def adpcm():
    k = Kode("kode1", "adpcm", "--serie"); s = app(k, "--meeting", "m.wav", "--mic", "y.wav", "--flat"); l = k.fin()
    di("adpcm", "kode: viejo" in s and "adpcm" in s and "guardada" in s and "huecos=0 desbordes=0" in l, "app nueva, Minutes 0.0.1: " + s.strip().splitlines()[-1])
    comparar("adpcm", k.wav, REF, 8, 1.0)
def app_vieja():
    k = Kode("kode2", "app_vieja"); s = app(k, "--source", "wav:" + B + "/v.wav", "--seconds", 6, "--no-launch", "--now", exe="app1"); l = k.fin()
    x = lee(k.wav); di("app_vieja", "ACABA done" in l and "huecos=0 desbordes=0" in l and "FUENTE mac" in l and len(x) / 16000 > 5, f"ayudante viejo, Minutes 0.0.2: {l.splitlines()[-1]}")
def llamada():
    k = Kode("kode2", "llamada", "--serie", "--boton", 2500, "--mic", "k500.raw"); s = app(k, "--wait-call", "--meeting", "t1000.wav", "--flat", "--seconds", 7); l = k.fin()
    m = re.search(r"FUENTE mac (\d+)", l); x = lee(k.wav)
    di("llamada", bool(m) and int(m[1]) < 1200 and "ACABA done" in l, f"botón azul: pasa al Mac a los {m[1] if m else '?'} ms; {l.splitlines()[-1]}")
    di("llamada", tramos_mudos(x[200:-1000]) == 0, "sin un hueco en la costura")
def sin_app():
    k = Kode("kode2", "sin_app", "--boton", 100, "--mic", "k500.raw", "--parar", 2500); l = k.fin()
    di("sin_app", "FUENTE" not in l and "ACABA stop" in l, "sin la app, el micro del Kode de principio a fin")
def cable():
    k = Kode("kode2", "cable", "--serie", "--corta", 4000, "--parar", 8000, "--mic", "k500.raw"); s = app(k, "--meeting", "t1000.wav", "--flat"); l = k.fin(); x = lee(k.wav)
    m = re.search(r"FUENTE mic (\d+)", l); c = re.search(r"CORTA (\d+)", l)
    di("cable", "desenchufadoSigue" in s and bool(m), f"cable fuera a los {c[1] if c else '?'} ms, sigue el micro desde {m[1] if m else '?'} ms; {l.splitlines()[-1]}")
    di("cable", tramos_mudos(x[200:-1000]) == 0 and abs(len(x) / 16 - 8060) < 150, f"ni un hueco; dura {len(x) / 16:.0f} ms de unos 8000")
def matada():
    k = Kode("kode2", "matada", "--parar", 7000, "--mic", "k500.raw")
    p = subprocess.Popen(["./app2", "--cli", "run", "--port", k.tty, "--meeting", "t1000.wav", "--flat"], stdout=subprocess.DEVNULL); time.sleep(4); p.kill(); p.wait(); l = k.fin(); x = lee(k.wav)
    di("matada", "FUENTE mic" in l and "ACABA stop" in l and tramos_mudos(x[200:-1000]) == 0, f"la app se cierra de golpe: {l.splitlines()[-1]}, sin huecos")
def cambio():
    k = Kode("kode2", "cambio", "--boton", 100, "--mic", "k500.raw"); time.sleep(1.5); s = app(k, "--switch", "--meeting", "t1000.wav", "--flat", "--seconds", 4); l = k.fin(); x = lee(k.wav)
    m = re.search(r"FUENTE mac (\d+)", l)
    di("cambio", bool(m) and int(m[1]) > 1000 and "ACABA done" in l and tramos_mudos(x[200:-1000]) == 0, f"«Switch to Mac audio» a los {m[1] if m else '?'} ms, sin huecos")
def cambio_tarde():
    k = Kode("kode2", "cambio_tarde", "--boton", 100, "--mic", "k500.raw"); time.sleep(10); s = app(k, "--switch", "--playing", "--meeting", "t1000.wav", "--flat", "--seconds", 4); k.fin()
    di("cambio_tarde", "No sound from this Mac" not in barras(s) and any(b.startswith("Mac ") for b in barras(s)) and not alertas(s), f"cambiar al Mac a los 10 s: {barras(s)[-1:]}, avisos {alertas(s)}: los 8 s cuentan desde que entra el Mac")
def enchufar():
    k = Kode("kode2", "enchufar", "--boton", 100, "--mic", "k500.raw", "--parar", 6000); time.sleep(1.5); s = app(k, "--wait-call", "--meeting", "t1000.wav", "--seconds", 4); l = k.fin()
    di("enchufar", "conMicro" in s and "FUENTE mac" not in l, "enchufar con el micro ya grabando no cambia nada")
def parar_kode():
    k = Kode("kode2", "parar_kode", "--parar", 3000); s = app(k, "--meeting", "m.wav", "--flat"); l = k.fin()
    di("parar_kode", "paradaEnKode" in s and "ACABA stop" in l, "Stop en el Kode")
def llena():
    k = Kode("kode2", "llena", "--llena", 3000); s = app(k, "--meeting", "m.wav", "--flat"); k.fin(); di("llena", "tarjetaLlena" in s, "tarjeta llena")
def menu():
    k = Kode("kode2", "menu", "--menu"); s = app(k, "--meeting", "m.wav", "--flat", "--seconds", 5); l = k.fin()
    di("menu", "ABRE" in l and "conMac" in s and "ACABA done" in l, "desde el menú del Kode: abre Minutes y graba")
def sin_minutes():
    k = Kode("kode2", "sin_minutes", "--sin-minutes", "--dura", 7000); s = app(k, "--meeting", "m.wav", "--flat"); k.p.kill(); di("sin_minutes", "sinMinutes" in s, "Kode sin Minutes: lo dice")
def convivir():
    k = Kode("kode2", "convivir", "--serie", "--dura", 9000)
    p = subprocess.Popen(["./app2", "--cli", "run", "--port", k.tty, "--wait-call"], stdout=subprocess.PIPE, text=True); time.sleep(2)
    f = os.open(k.tty, os.O_RDWR | os.O_NOCTTY); tty.setraw(f); a = termios.tcgetattr(f); a[4] = a[5] = termios.B115200; termios.tcsetattr(f, termios.TCSANOW, a)
    bien = 0
    for _ in range(10):
        os.write(f, b"app_list\n"); r = b""; t = time.time()
        while b">ok" not in r and time.time() - t < 1: r += os.read(f, 4096)
        bien += r.count(b'name="acta"') == 1 and b'name="paint"' in r; time.sleep(0.1)
    os.close(f); time.sleep(0.2); p.terminate(); s = p.communicate(timeout=10)[0]; k.p.kill()
    di("convivir", bien == 10 and "enUso" in s, f"otro programa abre el puerto: {bien} de 10 respuestas enteras, la app lo suelta")
def ocupado():
    k = Kode("kode2", "ocupado", "--serie", "--dura", 9000)
    f = os.open(k.tty, os.O_RDWR | os.O_NOCTTY); tty.setraw(f); a = termios.tcgetattr(f); a[2] |= termios.CLOCAL; a[4] = a[5] = termios.B115200; termios.tcsetattr(f, termios.TCSANOW, a)
    p = subprocess.Popen(["./app2", "--cli", "run", "--port", k.tty, "--wait-call"], stdout=subprocess.PIPE, text=True); time.sleep(3)
    ig = termios.tcgetattr(f)[4] == termios.B115200; os.close(f); p.terminate(); s = p.communicate(timeout=10)[0]; k.p.kill()
    di("ocupado", ig and "enUso" in s and "listo" not in s, "el puerto ya lo tiene otro: no se le toca")
def dormir():
    k = Kode("kode2", "dormir", "--serie", "--parar", 7000, "--mic", "k500.raw"); s = app(k, "--meeting", "t1000.wav", "--flat", "--sleep", 4); l = k.fin(); x = lee(k.wav)
    m = re.search(r"FUENTE mic (\d+)", l); d = re.search(r"FUENTE mac (\d+)", l)
    di("dormir", bool(m) and int(m[1]) < 4700 and "dormido" in s and "ACABA stop" in l and tramos_mudos(x[200:-1000]) == 0, f"el Mac se duerme a los 4 s: avisa, y el micro sigue desde {m[1] if m else '?'} ms, sin huecos")
def eco():
    subprocess.run(["./app2", "--cli", "mix", "--meeting", "em.wav", "--mic", "ey.wav", "--copy", "eco.wav"], check=True, stdout=subprocess.PIPE)
    subprocess.run(["./app2", "--cli", "mix", "--mic", "ey.wav", "--copy", "eco-mic.wav"], check=True, stdout=subprocess.PIPE)
    # Lo que queda del eco: la parte de la mezcla que se parece a la reunión con el retraso del altavoz (180 ms), contra la directa
    x, m = lee44("eco.wav"), signal.resample_poly(E_REUNION, 1, 3); n = len(m)
    q = signal.correlate(x, m, "full", method="fft") / np.sum(m ** 2); c = int(np.argmax(np.abs(q)))
    directo = np.abs(q[c]); vuelto = np.max(np.abs(q[c + 2700:c + 3100]))
    di("eco", 20 * np.log10(vuelto / directo) < -20, f"eco que entra a -8 dB: queda a {20 * np.log10(vuelto / directo):.0f} dB de la voz directa")
    y = signal.resample_poly(E_YO, 1, 3); t = slice(int(14.5 * 16000), int(19.5 * 16000))      # la parte en la que solo hablo yo
    q = signal.correlate(x, y[t], "valid", method="fft"); d = int(np.argmax(np.abs(q))); s = x[d:d + len(y[t])]
    rs = []
    for i in range(1600, len(s) - 9600, 8000):        # medio segundo cada vez: el nivelado se mueve despacio y no cuenta
        A = np.stack([y[t][i + j:i + j + 8000] for j in range(-8, 9)], 1); w = np.linalg.lstsq(A, s[i:i + 8000], rcond=None)[0]; z = A @ w
        rs.append(db(np.mean(z ** 2)) - db(np.mean((s[i:i + 8000] - z) ** 2)))
    r = np.median(rs); di("eco", r > 20, f"mi voz, hablando solo yo, sale entera: {r:.0f} dB sobre lo que le cambia el quitaecos")
    dt = slice(int(9 * 16000), int(13.5 * 16000)); q = signal.correlate(x, y[dt], "valid", method="fft"); d2 = int(np.argmax(np.abs(q)))
    di("eco", abs(d2 - (d - t.start + dt.start)) < 3, "hablando los dos a la vez, la mía sigue ahí y en su sitio")
def lee44(f):
    with wave.open(f) as w: return np.frombuffer(w.readframes(w.getnframes()), "<i2").astype(float) / 32768
def niveles():
    r = subprocess.run(["./app2", "--cli", "mix", "--meeting", "nm.wav", "--mic", "ny.wav", "--copy", "niv.wav"], check=True, stdout=subprocess.PIPE, text=True)
    x = lee44("niv.wav")
    # primero habla uno y luego el otro, y al final los dos a gritos
    nivel = lambda a, b: db(np.percentile([np.mean(x[i:i + 800] ** 2) for i in range(int(a * 16000), int(b * 16000), 800)], 80))
    a, b = nivel(7, 10), nivel(17, 20); di("niveles", abs(a - b) < 5 and "off" in r.stdout, f"reunión a -38 dBFS y micro a -14: en la mezcla {a:.0f} y {b:.0f} dBFS; sin eco no toca nada")
    p = np.max(np.abs(x)); di("niveles", p < 0.97, f"los dos a la vez y fuerte: pico {20 * np.log10(p):.1f} dBFS, sin recortar")

# ---- con qué se graba, y los avisos ----

def barras(s): return [l[5:].strip() for l in s.splitlines() if l.startswith("bar: ") and l[5:].strip()]
def alertas(s): return [l.split()[1].rstrip(":") for l in s.splitlines() if l.startswith("alert:")]

def con_el_mac():
    k = Kode("kode2", "con_el_mac", "--serie", "--boton", 500, "--mic", "k500.raw"); s = app(k, "--wait-call", "--meeting", "t1000.wav", "--flat", "--seconds", 7); k.fin()
    di("con_el_mac", any(b.startswith("Mac ") for b in barras(s)) and not any(b.startswith("Mic ") for b in barras(s)) and not alertas(s), f"botón azul con todo en orden: {barras(s)[:1]}, sin avisos")
def sin_permiso():
    k = Kode("kode2", "sin_permiso", "--serie", "--boton", 500, "--mic", "k500.raw"); s = app(k, "--wait-call", "--not-allowed", "--seconds", 9); k.fin()
    di("sin_permiso", any(b.startswith("Mic ") for b in barras(s)) and not any(b.startswith("Mac ") for b in barras(s)) and alertas(s) == ["micro"] and "Finish setting up" in s, f"botón azul sin la bienvenida hecha: {barras(s)[:1]}, avisos {alertas(s)}")
def sin_captura():
    k = Kode("kode2", "sin_captura", "--serie", "--boton", 500, "--mic", "k500.raw"); s = app(k, "--wait-call", "--no-capture", "--seconds", 10); k.fin()
    n = s.count("otro intento")
    di("sin_captura", any(b.startswith("Mic ") for b in barras(s)) and not any(b.startswith("Mac ") for b in barras(s)) and alertas(s) == ["micro"] and "couldn’t start" in s, f"la captura falla: {barras(s)[:1]}, avisos {alertas(s)}")
    di("sin_captura", 2 <= n <= 7, f"lo vuelve a intentar solo, y lo deja a los 10 s: {n} intentos")

# ---- el micro es un extra, y el botón azul acaba en el Mac ----

def energia(x, f):
    """Cuánto hay de ese tono, en dB."""
    t = np.arange(len(x)) / 16000; return db((2 * abs(np.mean(x * np.exp(-2j * np.pi * f * t)))) ** 2)
def azul(caso, *a):
    k = Kode("kode2", caso, "--serie", "--boton", 500, "--mic", "k500.raw"); s = app(k, "--wait-call", "--meeting", "t1000.wav", "--mic", "t2000.wav", "--flat", "--seconds", 9, *a); l = k.fin()
    m = re.search(r"FUENTE mac (\d+)", l); x = lee(k.wav)
    return s, l, int(m[1]) if m else None, x, x[16 * int(m[1]) + 8000:-4000] if m else x[:0]
def sin_micro():      # entre que el Kode dice «mic» (mientras llama) y el Mac contesta puede verse «Mic 0:00» un instante
    s, l, ms, x, y = azul("sin_micro", "--no-mic-permission")
    di("sin_micro", ms is not None and ms < 1500 and barras(s)[-1].startswith("Mac ") and not alertas(s), f"sin permiso de micro, botón azul: acaba en Mac a los {ms} ms, {barras(s)[:1]}, avisos {alertas(s)}")
    di("sin_micro", ms is not None and energia(y, 1000) > -30 and energia(y, 2000) < -60, f"solo lo que suena en el Mac: {energia(y, 1000):.0f} dB la reunión, {energia(y, 2000):.0f} dB el micro")
def con_micro():
    s, l, ms, x, y = azul("con_micro")
    di("con_micro", ms is not None and energia(y, 1000) > -30 and energia(y, 2000) > -30, f"con permiso entran los dos: {energia(y, 1000):.0f} y {energia(y, 2000):.0f} dB")
def sin_micro_desde_el_mac():
    k = Kode("kode2", "sin_micro_desde_el_mac", "--serie"); s = app(k, "--no-mic-permission", "--meeting", "t1000.wav", "--flat", "--seconds", 4); l = k.fin()
    di("sin_micro_desde_el_mac", any(b.startswith("Mac ") for b in barras(s)) and "ACABA done" in l, "«Record meeting» sin permiso de micro: graba el Mac")
def reintento(caso, *a, desde=0, antes=""):
    s, l, ms, x, y = azul(caso, *a)
    di(caso, ms is not None and desde < ms < 10000 and barras(s)[-1].startswith("Mac ") and "ACABA done" in l and tramos_mudos(x[200:-1000]) == 0, f"{antes}: cambia solo al Mac a los {ms} ms, sin huecos; {barras(s)[-1:]}")
    reloj = [b for b in barras(s) if b.startswith("Mac ")]
    di(caso, bool(reloj) and ms is not None and int(reloj[0].split(":")[1]) >= ms // 1000, f"el reloj sigue, no vuelve a cero: {reloj[:1]}")
def mac_tarda(): reintento("mac_tarda", "--slow-capture", 3800, desde=3000, antes="el Mac tarda 3,8 s y el Kode ya no espera")
def falla_un_rato(): reintento("falla_un_rato", "--fail-capture", 8, desde=3000, antes="la captura falla 8 veces, más de lo que el Kode llama")
def elegido():
    k = Kode("kode2", "elegido", "--serie", "--boton", 500, "--mic", "k500.raw"); s = app(k, "--wait-call", "--no-listen", "--seconds", 8); k.fin()
    di("elegido", any(b.startswith("Mic ") for b in barras(s)) and not alertas(s), f"si ha pedido no usar el Mac, {barras(s)[:1]} y sin avisos")
def desenchufe():
    k = Kode("kode2", "desenchufe", "--serie", "--corta", 4000, "--parar", 8000, "--mic", "k500.raw"); s = app(k, "--meeting", "t1000.wav", "--flat"); k.fin()
    di("desenchufe", alertas(s) == ["desenchufado"], f"cable fuera a mitad: avisos {alertas(s)}")
def mudo(caso, *a):
    wav(caso + ".wav", np.zeros(48000 * 16), 48000)
    k = Kode("kode2", caso, "--serie"); s = app(k, "--meeting", caso + ".wav", "--flat", "--seconds", 12, *a); k.fin(); return s
def sin_sonido():
    s = mudo("sin_sonido", "--playing")
    di("sin_sonido", "No sound from this Mac" in barras(s) and alertas(s) == ["sinSonido"], f"8 s sin nada y algo sonando: {barras(s)[-1:]}, avisos {alertas(s)}")
def silencio():
    s = mudo("silencio")
    di("silencio", "No sound from this Mac" not in barras(s) and not alertas(s), "si no suena nada, el silencio no es un fallo")

# ---- con auriculares, tu voz la pone el Kode ----

def reglas():
    def c(*a): return subprocess.run(["./app2", "--cli", *a], capture_output=True, text=True, check=True).stdout.strip()
    ap = "AA-BB:output"
    salidas = [     # transporte, fuente, terminales, uid, aparatos con entrada, ¿auriculares?
        ("bltn", "ispk", "spkr", "BuiltInSpeakerDevice", "BuiltInMicrophoneDevice", "no"),
        ("bltn", "ispk", "769", "BuiltInSpeakerDevice", "-", "no"),           # así los da este Mac: el 0x0301 de USB
        ("bltn", "hdpn", "-", "BuiltInHeadphoneOutputDevice", "-", "yes"),
        ("bltn", "-", "hdph", "BuiltInHeadphoneOutputDevice", "-", "yes"),
        ("blue", "-", "hdph", ap, "-", "yes"),
        ("blue", "-", "-", ap, "AA-BB:input", "yes"),                          # sin tipo: tiene micro el mismo aparato
        ("blea", "-", "0", ap, "BuiltInMicrophoneDevice,AA-BB:input", "yes"),
        ("blue", "-", "-", ap, "BuiltInMicrophoneDevice", "no"),               # un altavoz Bluetooth sin micro
        ("blue", "-", "spkr", ap, "AA-BB:input", "no"),                        # un altavoz con micro: manda el tipo
        ("usb ", "-", "770", "u1", "-", "yes"), ("usb ", "-", "1026", "u1", "u1", "yes"), ("usb ", "-", "hmic", "u1", "u1", "yes"),
        ("usb ", "-", "769", "u1", "u1", "no"), ("usb ", "-", "-", "u1", "u1", "no"), ("hdmi", "-", "hdmi", "m1", "-", "no"),
    ]
    mal = [s for s in salidas if c("output", *s[:5]) != s[5]]
    di("reglas", not mal, f"{len(salidas)} salidas: auriculares o no" + (f"; fallan {mal}" if mal else ""))
    voces = [("yes", "-", "yes", "yes", "yes"), ("no", "-", "yes", "yes", "no"), ("yes", "usb1", "yes", "yes", "no"), ("yes", "-", "no", "yes", "no"), ("yes", "-", "yes", "no", "no")]
    mal = [v for v in voces if c("voice", *v[:4]) != v[4]]
    di("reglas", not mal, "la voz del Kode: quiere micro, en automático, el Kode sabe y auriculares" + (f"; fallan {mal}" if mal else ""))

def trozos(x, f):
    """Cuánto hay de ese tono cada 100 ms."""
    return np.array([energia(x[i:i + 1600], f) for i in range(0, len(x) - 1599, 1600)])

def auri(caso, *a, kode="kode2", exe="app2", kode_a=(), mic="t2000.wav", segs=8):
    k = Kode(kode, caso, "--serie", "--mic", "k500.raw", *kode_a)
    s = app(k, "--meeting", "t1000.wav", "--mic", mic, "--seconds", segs, *a, exe=exe); l = k.fin(); return s, l, lee(k.wav)
def tonos(x):     # reunión, micro del Mac, micro del Kode, sin el primer segundo ni el último
    y = x[16000:-8000]; return energia(y, 1000), energia(y, 2000), energia(y, 500)
def dice(x): r, m, k = tonos(x); return f"reunión {r:.0f}, micro del Mac {m:.0f}, micro del Kode {k:.0f} dB"

def voz_kode():
    k = Kode("kode2", "voz_kode", "--serie", "--mic", "voz-kode.raw")
    s = app(k, "--meeting", "voz-reunion.wav", "--mic", "t2000.wav", "--headphones", "yes", "--seconds", 21); l = k.fin(); x = lee(k.wav)
    nivel = lambda a, b: db(np.percentile([np.mean(x[i:i + 800] ** 2) for i in range(int(a * 16000), int(b * 16000), 800)], 80))
    r, y = nivel(5, 9.5), nivel(17, 20.5)
    di("voz_kode", "VOZ si" in l and "kode voice: yes" in s and "ACABA done" in l and "huecos=0 desbordes=0" in l, f"auriculares y Kode nuevo: {l.splitlines()[-1]}")
    di("voz_kode", abs(r - y) < 6 and y > -30, f"reunión a -30 dBFS y micro del Kode a -40: en la grabación {r:.0f} y {y:.0f} dBFS")
    di("voz_kode", "mac mic: open" not in s and energia(x[16000:], 2000) < -60, f"el Mac no abre ningún micro: {energia(x[16000:], 2000):.0f} dB de su tono")

def voz_sin_permiso():
    s, l, x = auri("voz_sin_permiso", "--headphones", "yes", "--no-mic-permission", "--wait-call", kode_a=("--boton", 500, "--rompe-voz"), segs=8)
    r, m, v = tonos(x[32000:])
    di("voz_sin_permiso", "ROTA" in l and "VOZ si" in l and r > -35 and v > -35 and m < -60 and "mac mic: open" not in s, f"botón azul, sin permiso de micro y la primera orden rota: hay voz; {dice(x[32000:])}")

def kode_sin_voz():
    s, l, x = auri("kode_sin_voz", "--headphones", "yes", kode="kode3")
    r, m, v = tonos(x)
    di("kode_sin_voz", r > -35 and m > -35 and v < -55 and "mac mic: open" in s and "kode voice: yes" not in s and "ACABA done" in l and "huecos=0 desbordes=0" in l, f"Kode sin «can voice»: el Mac usa su micro como antes; {dice(x)}")
    s, l, x = auri("kode_sin_voz_1", "--headphones", "yes", kode="kode1")
    r, m, v = tonos(x)
    di("kode_sin_voz", r > -35 and m > -35 and v < -55 and "mac mic: open" in s and "adpcm" in s, f"Kode 0.0.1: igual; {dice(x)}")

def mac_13():
    s, l, x = auri("mac_13", exe="app13")
    r, m, v = tonos(x)
    di("mac_13", "guardada" in s and "FUENTE mac" in l and "ACABA done" in l and "huecos=0 desbordes=0" in l and "VOZ si" not in l, f"app 1.3 con el Kode nuevo: {l.splitlines()[-1]}")
    di("mac_13", r > -35 and m > -35 and v < -55, dice(x))

def micro_elegido():
    s, l, x = auri("micro_elegido", "--headphones", "yes", "--mic-uid", "USB-mic")
    r, m, v = tonos(x)
    di("micro_elegido", r > -35 and m > -35 and v < -55 and "mac mic: open" in s and "VOZ si" not in l, f"con un micro elegido a mano manda ese; {dice(x)}")

def quita_y_pone():
    s, l, x = auri("quita_y_pone", "--headphones", "0:yes,4:no,8.5:yes", segs=13)     # los tonos duran 14 s
    r, m, v = trozos(x, 1000), trozos(x, 2000), trozos(x, 500)
    hay_m, hay_k = m > -40, v > -40
    def tramo(a, b, q): return bool(np.all(q[int(a * 10):int(b * 10)]))
    di("quita_y_pone", s.count("mac mic: open") == 1 and "ACABA done" in l and "huecos=0 desbordes=0" in l, f"se quita y se pone los auriculares: {l.splitlines()[-1]}")
    di("quita_y_pone", tramo(1, 3.5, hay_k & ~hay_m) and tramo(5.5, 8, hay_m & ~hay_k) and tramo(10, 12.5, hay_k & ~hay_m),
       "Kode, micro del Mac, Kode: " + "".join("2" if a and b else "M" if a else "K" if b else "." for a, b in zip(hay_m, hay_k)))
    dos, nada = int(np.sum(hay_m & hay_k)), int(np.sum(~hay_m & ~hay_k & (np.arange(len(m)) > 5) & (np.arange(len(m)) < len(m) - 3)))
    di("quita_y_pone", dos <= 5 and nada <= 8 and np.all(r[10:-5] > -40), f"voz doble {dos / 10:.1f} s, sin ninguna {nada / 10:.1f} s en total; la reunión no se corta")

def costura(caso, l, x, que):
    """La voz del Kode sigue de 20 en 20 ms, de la mezcla al micro a secas: ni un hueco."""
    v = np.array([energia(x[i:i + 320], 500) for i in range(4800, len(x) - 1600, 320)])
    mudos = int(np.sum(v < -40))
    di(caso, "VOZ si" in l and len(v) > 100 and mudos == 0, f"{que}: {mudos} trozos sin voz de {len(v)}, el más flojo {v.min():.0f} dB")

def voz_costuras():
    k = Kode("kode2", "voz_cable", "--serie", "--corta", 4000, "--parar", 8000, "--mic", "k500.raw")
    app(k, "--meeting", "t1000.wav", "--headphones", "yes"); l = k.fin()
    costura("voz_costuras", l, lee(k.wav), "cable fuera a mitad")
    k = Kode("kode2", "voz_matada", "--parar", 7000, "--mic", "k500.raw")
    q = subprocess.Popen(["./app2", "--cli", "run", "--port", k.tty, "--meeting", "t1000.wav", "--headphones", "yes"], stdout=subprocess.DEVNULL); time.sleep(4); q.kill(); q.wait(); l = k.fin()
    costura("voz_costuras", l, lee(k.wav), "la app se cierra de golpe")
    s, l, x = auri("voz_para", "--headphones", "yes", segs=6)
    costura("voz_costuras", l, x, "parar desde el Mac, hasta el final")

# ---- traer las grabaciones ----

def tarjeta(nombre, n=4, kb=260, vieja=0):
    """Una tarjeta con n grabaciones de dos tramos, la primera con nombre, y lo que no hay que traer: una sin cerrar."""
    import json, shutil
    d = nombre + "-sd"; shutil.rmtree(d, ignore_errors=True); shutil.rmtree(nombre + "-mac", ignore_errors=True); os.makedirs(d)
    r = np.random.default_rng(len(nombre)); idx = []
    for i in range(n):
        g = f"20261222-10{i:02d}"; tr = []
        for k in range(2):
            f = f"{g}-{k + 1:03d}.wav"; tr.append({"file": f}); x = r.integers(0, 256, kb * 1024 // (k + 1) + i, np.uint8).tobytes()
            open(f"{d}/{f}", "wb").write(b"RIFF" + (len(x) + 0).to_bytes(4, "little") + b"WAVE" + x)
        json.dump({"id": g, "title": "Con nombre" if i == 0 else "", "duration_ms": 1000 * (i + 1), "closed": True, "segments": tr, "flags_ms": []}, open(f"{d}/{g}.json", "w"))
        idx += [g + ".json"] + [t["file"] for t in tr]
    json.dump({"id": "20261222-1159", "title": "", "duration_ms": 5, "closed": False, "segments": [], "flags_ms": []}, open(d + "/20261222-1159.json", "w"))
    open(d + "/index.txt", "w").write("\n".join(["minutes-index 1"] + idx + [f"end {len(idx)}"]) + "\n")
    return d

def traer(nombre, *a, app_args=(), casa=None, t=60, mata=None):
    k = subprocess.Popen(["./kode2", "--wav", nombre + "-k.wav", "--tarjeta", *map(str, a)], stderr=subprocess.PIPE, text=True, env={**os.environ, "TARJETA": nombre + "-sd"})
    l1 = k.stderr.readline()
    if not l1.startswith("PUERTO"): raise RuntimeError(f"el Kode de mentira no arranca: {l1!r} {k.poll()}")
    tty_ = l1.split()[1]; threading.Thread(target=lambda: [0 for _ in k.stderr], daemon=True).start()
    env = {**os.environ, "CFFIXED_USER_HOME": os.path.abspath(casa)} if casa else None
    p = subprocess.Popen(["./app2", "--cli", "sync", "--to", nombre + "-mac", "--port", tty_, "--seconds", str(t), *app_args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
    if mata: time.sleep(mata); p.kill()
    s = p.communicate(timeout=t + 10)[0]; k.kill(); k.wait(); return p.returncode, s

def iguales(nombre):
    """Cuántos WAV de la tarjeta están idénticos en el Mac, cuántos distintos, y cuántos .part quedan."""
    import glob
    mac = {os.path.basename(f): f for f in glob.glob(nombre + "-mac/*/*.wav")}; sd = glob.glob(nombre + "-sd/*.wav")
    bien = sum(os.path.basename(f) in mac and open(f, "rb").read() == open(mac[os.path.basename(f)], "rb").read() for f in sd)
    return bien, len(mac) - bien, len(glob.glob(nombre + "-mac/*/*.part")), len(sd)

def bajar():
    tarjeta("bajar"); c, s = traer("bajar", "--rompe", 40); b = iguales("bajar")
    di("bajar", c == 0 and b == (8, 0, 0, 8), f"con una línea rota por el camino: {b[0]} de {b[3]} idénticas, {b[2]} a medias")
    di("bajar", not any("1159" in x for x in os.listdir("bajar-mac")), "la que aún se está grabando no se trae")
    c, s = traer("bajar"); di("bajar", c == 0 and ".wav" not in s, "al volver a enchufar no baja nada otra vez")
    import shutil
    v = [x for x in os.listdir("bajar-mac") if "1002" in x][0]; shutil.rmtree("bajar-mac/" + v)
    traer("bajar"); di("bajar", not any("1002" in x for x in os.listdir("bajar-mac")), "la que borras en el Mac no vuelve")

def cortes(nombre, *modo):
    tarjeta(nombre); r = np.random.default_rng(9); malas = 0; medias = 0; n = 0
    while iguales(nombre)[0] < 8 and n < 40:
        traer(nombre, *modo, "--corta-bytes", int(r.integers(0, 420_000)), t=3); b = iguales(nombre); malas += b[1]; medias += b[2] > 0; n += 1
    c, s = traer(nombre, *modo); b = iguales(nombre)
    di(nombre, c == 0 and malas == 0 and medias > 0 and b == (8, 0, 0, 8), f"cable quitado {n} veces al azar ({medias} a mitad de una): al final {b[0]} de {b[3]} idénticas y ninguna mala por el camino ({malas})")
def cortes_minutes(): cortes("cortes_minutes")
def cortes_menu(): cortes("cortes_menu", "--menu")

def app_muerta():
    tarjeta("app_muerta", kb=900); m = 0
    for t in (0.6, 0.9, 1.3, 0.7): traer("app_muerta", "--lenta", 300, mata=t); b = iguales("app_muerta"); m += b[1]
    c, s = traer("app_muerta"); b = iguales("app_muerta")
    di("app_muerta", c == 0 and m == 0 and b == (8, 0, 0, 8), f"la app matada 4 veces copiando: {b[0]} de {b[3]} idénticas, {m} malas")

def agente():
    import glob, json
    casa = "casa-agente"; os.makedirs(casa + "/.local/bin", exist_ok=True)
    m = casa + "/Library/Application Support/Minutes for Mac"; os.makedirs(m, exist_ok=True); open(m + "/ggml-x.bin", "w").close()
    guion = {"whisper-cli": """#!/usr/bin/python3
import json, sys
a = sys.argv; json.dump({"result": {"language": "es"}, "transcription": [{"text": "Hay que cambiar la junta del agua antes del viernes y llamar al del taller", "offsets": {"from": 0}}]}, open(a[a.index("-of") + 1] + ".json", "w"))
""", "claude": """#!/usr/bin/python3
import json, sys
sys.stdin.read(); o = {"title": "Junta del agua: taller" + chr(10) + "#mx rec", "summary": "Cambiar la junta.", "category": "task", "tags": ["agua", "taller"]}
print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": json.dumps(o), "structured_output": o}))
"""}
    for n, t in guion.items(): open(f"{casa}/.local/bin/{n}", "w").write(t); os.chmod(f"{casa}/.local/bin/{n}", 0o755)
    d = tarjeta("agente", 3, 40)
    for f in glob.glob(d + "/*.wav"): wav(f, np.zeros(16000), 16000)
    traer("agente", "--menu", casa=casa, app_args=["--agent"]); tit = lambda: [json.load(open(f))["title"] for f in sorted(glob.glob(d + "/20261222-10*.json"))]
    di("agente", tit() == ["Con nombre", "", ""] and len(glob.glob("agente-mac/*/*.notes.json")) == 3, "en el menú del Kode: catalogadas, y el nombre espera a que se abra Minutes")
    c, s = traer("agente", casa=casa, app_args=["--agent"]); t = tit()
    di("agente", c == 0 and t[0] == "Con nombre" and all(x.startswith("Junta del agua") and "\n" not in x and len(x.encode()) <= 48 for x in t[1:]), f"nombres en la tarjeta: {t}")
    ca = sorted(x for x in os.listdir("agente-mac") if x.startswith("2026")); di("agente", all("Junta" in x for x in ca[1:]) and "Con nombre" in ca[0], f"carpetas: {ca}")
    h = open("agente-mac/Minutes.html").read(); di("agente", "Cambiar la junta" in h and "taller" in h, "la página con el resumen y las etiquetas")

if __name__ == "__main__":
    t0 = time.time(); compilar()
    hz = 48000; m, y = voz(12, hz, 1, -22), voz(12, hz, 2, -24)
    wav("m.wav", m, hz); wav("y.wav", y, hz); REF = signal.resample_poly(lee44("m.wav") + lee44("y.wav"), 1, 3, window=("kaiser", 9))
    wav("v.wav", signal.resample_poly(m, 1, 3), 16000); wav("t1000.wav", tono(1000, 14, hz), hz); wav("t2000.wav", tono(2000, 14, hz), hz)
    np.round(tono(500, 60, 16000) * 32767).astype("<i2").tofile("k500.raw")
    E_REUNION = voz(20, hz, 3, -22); E_REUNION[14 * hz:] = 0; E_YO = voz(20, hz, 4, -26); E_YO[:8 * hz] = 0
    sala = np.zeros(int(0.35 * hz)); r = np.random.default_rng(5); k = int(0.18 * hz); sala[k] = 1
    co = np.arange(len(sala) - k); sala[k:] += r.normal(size=len(co)) * np.exp(-co / (0.03 * hz)) * 0.04
    e = signal.fftconvolve(E_REUNION, sala)[:len(E_REUNION)] * 10 ** (-8 / 20); wav("em.wav", E_REUNION, hz); wav("ey.wav", E_YO + e + r.normal(size=len(e)) * 3e-4, hz)
    a, b = voz(25, hz, 6, -38), voz(25, hz, 7, -14); a[10 * hz:20 * hz] = 0; b[:10 * hz] = 0; a[20 * hz:] *= 25
    wav("nm.wav", np.clip(a, -1, 1), hz); wav("ny.wav", np.clip(b, -1, 1), hz)
    a, b = voz(23, hz, 11, -30), voz(23, 16000, 12, -40); a[10 * hz:] = 0; b[:11 * 16000] = 0
    wav("voz-reunion.wav", a, hz); np.clip(np.round(b * 32767), -32768, 32767).astype("<i2").tofile("voz-kode.raw")
    print(f"compilado en {time.time() - t0:.0f} s"); t0 = time.time()
    casos = [pcm, adpcm, app_vieja, llamada, sin_app, cable, matada, cambio, cambio_tarde, enchufar, parar_kode, llena, menu, sin_minutes, convivir, ocupado, dormir, eco, niveles, bajar, cortes_minutes, cortes_menu, app_muerta, agente, con_el_mac, sin_permiso, sin_captura, elegido, desenchufe, sin_sonido, silencio, sin_micro, con_micro, sin_micro_desde_el_mac, mac_tarda, falla_un_rato, reglas, voz_kode, voz_sin_permiso, kode_sin_voz, mac_13, micro_elegido, quita_y_pone, voz_costuras]
    if OTRA: casos = [c for c in casos if c not in (adpcm, app_vieja, convivir, ocupado, bajar, cortes_minutes, cortes_menu, app_muerta, agente, cambio_tarde, con_el_mac, sin_permiso, sin_captura, elegido, desenchufe, sin_sonido, silencio, sin_micro, con_micro, sin_micro_desde_el_mac, mac_tarda, falla_un_rato, reglas, voz_kode, voz_sin_permiso, kode_sin_voz, mac_13, micro_elegido, quita_y_pone, voz_costuras)]
    if len(sys.argv) > 1: casos = [c for c in casos if c.__name__ in sys.argv[1:]]
    def corre(c):
        try: c()
        except Exception as x: di(c.__name__, False, f"{type(x).__name__}: {x}\n{traceback.format_exc()}")
    h = [threading.Thread(target=corre, args=(c,)) for c in casos]
    [x.start() for x in h]; [x.join() for x in h]
    for c in casos: print(c.__name__); print("\n".join(salida.get(c.__name__, ["  MAL  nada"])))
    print(f"{'FALLA: ' + ', '.join(sorted(set(fallos))) if fallos else 'PASA'} en {time.time() - t0:.0f} s"); sys.exit(bool(fallos))

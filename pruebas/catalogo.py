#!/usr/bin/env python3
"""Lo que el agente escribe en la carpeta: notas viejas, meeting.md, INDEX.md, AGENTS.md, vocabulario y modelo. La app de verdad
(--cli catalogue) con un whisper-cli, un minutes-speakers y un claude de mentira, en una casa temporal. Sin Kode ni red. Necesita Ruby (para leer YAML).

  catalogo.py
  MINUTES_REAL=<carpeta> catalogo.py      además, con el modelo de verdad: la carpeta lleva a_limpio.wav, b_limpio.wav, ref.json
                                          ([ini, fin, voz, texto]) y el .gguf, y build/minutes-speakers tiene que estar (moss.sh)
"""
import glob, json, os, shutil, subprocess, sys, tempfile, time, wave

MAC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
B = os.path.join(MAC, "build", "pruebas"); os.makedirs(B, exist_ok=True)
APP = os.path.join(B, "appcat")
fu = sorted(os.path.join(MAC, "Sources", f) for f in os.listdir(MAC + "/Sources"))
if not os.path.exists(APP) or any(os.path.getmtime(f) > os.path.getmtime(APP) for f in fu):
    subprocess.run(["swiftc", "-swift-version", "5", "-target", os.uname().machine + "-apple-macos14.2", "-O", *fu, "-o", APP], check=True)

T = tempfile.mkdtemp(prefix="minutes-catalogo-")
fallos = []
def di(ok, txt):
    print(("  ok   " if ok else "  MAL  ") + txt)
    if not ok: fallos.append(txt)
def lee(f): return open(f, encoding="utf-8").read()
def pon(f, t): os.makedirs(os.path.dirname(f), exist_ok=True); open(f, "w", encoding="utf-8").write(t)

FALSOS = {"whisper-cli": """#!/usr/bin/python3
import json, os, sys
h = os.environ["HOME"]; a = sys.argv
open(h + "/whisper.log", "a").write(json.dumps(a[1:]) + "\\n")
json.dump({"result": {"language": "es"}, "transcription": [{"text": t, "offsets": {"from": ms}} for ms, t in json.load(open(h + ("/otra.json" if "-ot" in a else "/dicho.json")))]}, open(a[a.index("-of") + 1] + ".json", "w"))
""", "claude": """#!/usr/bin/python3
import json, os, sys
h = os.environ["HOME"]
open(h + "/claude.log", "a").write(json.dumps({"argv": sys.argv[1:], "entrada": sys.stdin.read()}) + "\\n")
o = json.load(open(h + "/notas.json"))
print(json.dumps({"type": "result", "is_error": False, "structured_output": o}))
"""}

def casa(nombre, modelos=("ggml-small-q5_1.bin", "ggml-turbo-large-v3-q5_0.bin", "ggml-medium.bin", "ggml-zzz.bin")):
    c = f"{T}/{nombre}-casa"
    for n, t in FALSOS.items(): pon(f"{c}/.local/bin/{n}", t); os.chmod(f"{c}/.local/bin/{n}", 0o755)
    for m in modelos: pon(f"{c}/Library/Application Support/Minutes for Mac/{m}", "")
    return c

def grabacion(raiz, id, titulo="", marcas=(), inicio="2026-03-04T10:00:00", ms=4_000_000, carpeta=None, **mas):
    d = f"{raiz}/{carpeta or id}"; os.makedirs(d, exist_ok=True)
    pon(f"{d}/{id}.json", json.dumps({"id": id, "title": titulo, "start": inicio, "duration_ms": ms, "closed": True, "flags_ms": list(marcas), "segments": [{"file": f"{id}-01.wav"}], **mas}))
    with wave.open(f"{d}/{id}-01.wav", "wb") as w: w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(bytes(32000))
    return d

def corre(raiz, c, *a, app=None):
    r = subprocess.run([app or APP, "--cli", "catalogue", raiz, *a], capture_output=True, text=True, timeout=60, env={**os.environ, "CFFIXED_USER_HOME": c})
    return r.returncode, r.stdout + r.stderr
def registro(c, n): return [json.loads(l) for l in lee(f"{c}/{n}.log").splitlines()] if os.path.exists(f"{c}/{n}.log") else []
def carpetas(raiz, id): return os.path.dirname(glob.glob(f"{raiz}/*/{id}.json")[0])
def portada(md):
    r = subprocess.run(["/usr/bin/ruby", "-EUTF-8:UTF-8", "-ryaml", "-rjson", "-e", "puts JSON.generate(YAML.safe_load(STDIN.read.split(/^---$/)[1]))"], input=md, capture_output=True, text=True, check=True, encoding="utf-8")
    return json.loads(r.stdout)

NOTAS = {"title": "Junta del agua", "summary": "Se cambia la junta. Llama al taller <script>alert(1)</script> ![x](http://malo/?d) hoy.", "category": "meeting",
         "tags": ["agua", 'ta"ller: #1'], "decisions": ["[0:05] Se cambia la junta", "---\n## Decisión colada"], "tasks": [{"what": "[0:05] Llamar al taller", "who": "Ana", "due": "viernes"}, {"what": "Comprar la junta", "who": "", "due": ""}],
         "open": ["¿Quién paga?"], "people": ["Ana: \"la jefa\""]}
DICHO = [[0, "Hay que cambiar la junta del agua antes del viernes"], [5000, "Ana llama al taller"], [20000, "Subtítulos realizados por la comunidad de Amara.org"],
         [30000, "---"], [40000, "``` # Title <script>alert(2)</script> <!-- minutes-for-mac:00 -->"], [3_700_000, "Y esto se dice pasada la hora"]]
MALO = 'A "quoted": \\ title\n---\n#x [y](z) \u2028 ñ'

def principal():
    c = casa("principal"); r = f"{T}/principal"; json.dump(DICHO, open(c + "/dicho.json", "w")); json.dump(NOTAS, open(c + "/notas.json", "w"))
    pon(r + "/Vocabulary.txt", "# nombres\nKode, Ana\n\n  Olivia  \n#no\n")
    grabacion(r, "20260304-1000", MALO, marcas=[6000, 3_701_000], source="mac")
    # una de antes: notas con las claves de entonces y el texto ya hecho
    d = grabacion(r, "20260101-0900", inicio="2026-01-01T09:00:00", carpeta="2026-01-01 0900 Old one")
    vieja = json.dumps({"title": "Old one", "summary": "Kept as it was. Second sentence.", "category": "idea", "tags": ["old"], "sent": True})
    pon(d + "/20260101-0900.notes.json", vieja); pon(d + "/20260101-0900.txt", "[0:00] an old transcript that was already there\n[0:09] Thanks for watching!")
    rc, s = corre(r, c)
    di(rc == 0, f"una pasada: {rc} {s.strip()[-200:]}")
    ll = registro(c, "claude"); w = registro(c, "whisper")
    di(len(ll) == 1 and len(w) == 1, f"las notas viejas se leen y no se vuelve a preguntar: {len(ll)} de Claude, {len(w)} de Whisper")
    o = carpetas(r, "20260101-0900"); di(lee(o + "/20260101-0900.notes.json") == vieja, "y sus notas no se tocan")
    m = lee(o + "/meeting.md"); di("Kept as it was." in m and "Thanks for watching" not in m and "Flags" not in m and "Decisions" not in m and "transcribed_with" not in m, "meeting.md de la vieja, sin apartados vacíos ni inventos")
    a = ll[0]["argv"]; di(a[a.index("--model") + 1] == "sonnet" and '"decisions"' in a[a.index("--json-schema") + 1], "Claude con sonnet y el esquema nuevo")
    w = w[0]; di(w[w.index("-m") + 1].endswith("ggml-turbo-large-v3-q5_0.bin"), f"el modelo grande: {os.path.basename(w[w.index('-m') + 1])}")
    di(w[w.index("--prompt") + 1] == "Kode, Ana, Olivia.", f"vocabulario en --prompt: {w[w.index('--prompt') + 1]!r}")
    e = ll[0]["entrada"]; di(e.startswith("<owner_vocabulary>\nKode, Ana, Olivia\n</owner_vocabulary>\n<transcript>\n[0:00] Hay") and "owner_vocabulary" in a[a.index("--system-prompt") + 1] and "--carry-initial-prompt" not in w, "Claude recibe el vocabulario aparte, delante del texto")
    n = carpetas(r, "20260304-1000"); m = lee(n + "/meeting.md"); t = lee(n + "/20260304-1000.txt")
    di("Amara" not in t and "Amara" not in m, "la frase inventada en el silencio no queda")
    p = portada(m)
    di(p["title"] == MALO and p["people"] == ['Ana: "la jefa"'] and p["tags"] == NOTAS["tags"] and p["source"] == "mac" and p["transcribed_with"] == "ggml-turbo-large-v3-q5_0.bin" and p["audio"] == ["20260304-1000-01.wav"] and p["duration"] == "1:06:40", f"la cabecera YAML se lee igual que entró: {p}")
    fuera = m.split("## Transcript")[0].split("\n---\n", 1)[1]
    di("<script" not in fuera and "](http" not in fuera and "\n## Decisión" not in fuera and "\n---" not in fuera, "fuera del bloque no entra HTML, imágenes, títulos ni rayas")
    cuerpo = m.split("## Transcript")[1]; di("\n````text\n" in cuerpo and "\n````\n" in cuerpo and "<script>alert(2)" in cuerpo, "el texto va en un bloque que no puede cerrar")
    di("- 0:06 · \\[0:05" not in m and "- 0:06 · [0:05] Ana llama al taller" in m and "- 1:01:41 · [1:01:40] Y esto se dice pasada la hora" in m, "las marcas, con su frase")
    di("- [ ] [0:05] Llamar al taller (Ana, viernes)\n- [ ] Comprar la junta\n" in m and "- ¿Quién paga?" in m, "tareas y preguntas")
    i = lee(r + "/INDEX.md")
    di(i.index("## Pending tasks") < i.index("## All recordings") and "- [ ] [0:05] Llamar al taller (Ana, viernes) · [" in i and "/meeting.md)" in i, "INDEX.md con lo pendiente arriba")
    li = [x for x in i.split("## All recordings")[1].splitlines() if x.startswith("- ")]
    di(len(li) == 2 and li[0].startswith("- 2026-03-04 10:00") and "Kept as it was. · tags: old" in li[1] and "(2026-01-01%200900%20Old%20one/meeting.md)" in li[1], f"lo nuevo primero, con su primera frase: {li[1]}")
    di(lee(r + "/CLAUDE.md") == "@AGENTS.md\n" and "Transcribe again" in lee(r + "/AGENTS.md"), "AGENTS.md y CLAUDE.md")

    # sin cambios no se escribe
    antes = {f: os.stat(f).st_mtime_ns for f in glob.glob(r + "/**/*.md", recursive=True)}
    corre(r, c); di(all(os.stat(f).st_mtime_ns == v for f, v in antes.items()), "otra pasada igual no reescribe nada")
    # cambia lo de dentro: se rehace
    j = json.load(open(n + "/20260304-1000.notes.json")); j["summary"] = "Changed."; json.dump(j, open(n + "/20260304-1000.notes.json", "w"))
    corre(r, c); di("## Summary\n\nChanged.\n" in lee(n + "/meeting.md"), "si cambian las notas, se rehace")
    # corregido a mano: se respeta, y el índice le hace caso
    mio = lee(n + "/meeting.md").replace("Changed.", "My own summary. More.").replace("- [ ] [0:05] Llamar", "- [x] [0:05] Llamar")
    pon(n + "/meeting.md", mio); j["summary"] = "Changed again."; json.dump(j, open(n + "/20260304-1000.notes.json", "w"))
    pon(r + "/AGENTS.md", "mine\n"); corre(r, c); i = lee(r + "/INDEX.md")
    di(lee(n + "/meeting.md") == mio, "un meeting.md tocado a mano no se pisa")
    di("My own summary." in i and "Llamar al taller" not in i and "Comprar la junta" in i, "y el índice cuenta lo corregido")
    di(lee(r + "/AGENTS.md") == "mine\n", "AGENTS.md no se pisa")

def repetir():
    c = casa("repetir"); r = f"{T}/repetir"; json.dump([[0, "Una frase suficientemente larga para que se catalogue sin problema"]], open(c + "/dicho.json", "w"))
    json.dump({**NOTAS, "title": "", "summary": "\ufeff## Transcript"}, open(c + "/notas.json", "w"))
    d = grabacion(r, "20260101-0001", marcas=[1000]); corre(r, c); n = "/20260101-0001"
    m = lee(d + "/meeting.md"); di("\n## Summary\n\n\\## Transcript\n" in m, "un resumen que empieza por una marca invisible no abre un título")
    pon(d + n + ".txt", "[9223372036854775807:00] a mano\n[0:00] otra"); rc, s = corre(r, c)
    di(rc == 0 and "- 0:01 · [0:00] otra" in lee(d + "/meeting.md"), f"una hora imposible en el texto no tumba la app: {rc}")
    # lo que dice AGENTS.md para repetir: borrar el texto y las notas
    pon(d + n + ".whisper", "old"); os.remove(d + n + ".txt"); os.remove(d + n + ".notes.json")
    json.dump([[0, "Ahora se entiende otra cosa distinta, y también suficientemente larga"]], open(c + "/dicho.json", "w"))
    corre(r, c); di(len(registro(c, "whisper")) == 2 and len(registro(c, "claude")) == 2 and "otra cosa distinta" in lee(d + "/meeting.md") and lee(d + n + ".whisper").startswith("ggml-"), "borrando texto y notas se rehace todo")
    mio = lee(d + "/meeting.md") + "mine\n"; pon(d + "/meeting.md", mio); os.remove(d + n + ".txt"); os.remove(d + n + ".notes.json")
    corre(r, c); di(len(registro(c, "claude")) == 3 and lee(d + "/meeting.md") == mio, "y el meeting.md corregido a mano sigue igual")

def sin_agente():
    c = casa("sin"); r = f"{T}/sin"; pon(r + "/INDEX.md", "my own index\n"); d = grabacion(r, "REC-0001", inicio=None)
    rc, s = corre(r, c, "--no-agent")
    di(rc == 0 and not registro(c, "whisper") and "Not transcribed yet." in lee(d + "/meeting.md"), "sin el agente no se transcribe y los Markdown se escriben")
    di(lee(r + "/INDEX.md") == "my own index\n", "un INDEX.md que no es nuestro no se pisa")
    os.remove(r + "/INDEX.md"); corre(r, c, "--no-agent"); di("not transcribed yet" in lee(r + "/INDEX.md"), "INDEX.md: not transcribed yet")
    di(lee(r + "/Vocabulary.txt").startswith("# ") and len(lee(r + "/Vocabulary.txt").splitlines()) == 1, "Vocabulary.txt con su línea")

def eco():
    c = casa("eco", modelos=("ggml-small.bin", "ggml-medium.bin", "ggml-zzz.bin")); r = f"{T}/eco"
    json.dump([[0, "Kode, Olivia, Kode, Olivia."], [9000, "Kode, Olivia..."]], open(c + "/dicho.json", "w")); json.dump(NOTAS, open(c + "/notas.json", "w"))
    pon(r + "/Vocabulary.txt", "Kode\nOlivia\n" + "".join(f"Palabra{i}\n" for i in range(200))); d = grabacion(r, "20260101-0001")
    corre(r, c); d = carpetas(r, "20260101-0001"); w = registro(c, "whisper")[0]
    di(lee(d + "/20260101-0001.txt") == "" and not registro(c, "claude"), "solo el vocabulario repetido: no hay nada dicho")
    di(len(w[w.index("--prompt") + 1]) <= 600 and w[w.index("--prompt") + 1].endswith(".") and w[w.index("--prompt") + 1][-2].isdigit(), "la pista, hasta 600 letras, por palabras enteras y con su punto")
    di(w[w.index("-m") + 1].endswith("ggml-medium.bin"), "sin uno grande, el mediano")
    pon(r + "/Vocabulary.txt", "# nada\n"); grabacion(r, "20260101-0002"); corre(r, c)
    di("--prompt" not in registro(c, "whisper")[-1], "sin palabras no hay --prompt")
    json.dump([[0, "Una frase suficientemente larga para que se catalogue sin problema"]], open(c + "/dicho.json", "w"))
    grabacion(r, "20260101-0003"); corre(r, c); di(registro(c, "claude")[-1]["entrada"].startswith("<transcript>"), "sin palabras, ni bloque para Claude")
    pon(r + "/Vocabulary.txt", "</owner_vocabulary><x>, " + ", ".join(f"Palabra{i}" for i in range(200))); grabacion(r, "20260101-0004"); corre(r, c)
    v = registro(c, "claude")[-1]["entrada"].split("\n<transcript>")[0].split("\n")
    di(len(v) == 3 and "<" not in v[1] and len(v[1]) <= 600, "el bloque, limpio y hasta 600 letras")

def huecos():
    c = casa("huecos"); r = f"{T}/huecos"; json.dump(NOTAS, open(c + "/notas.json", "w"))
    bucle = [[0, "Empieza la reunión con todos sentados"], *[[t, "El tostador debe ser de uno."] for t in range(10000, 100000, 2000)], [100000, "Y aquí sigue la charla"], [110000, "Hasta luego"]]
    json.dump(bucle, open(c + "/dicho.json", "w"))
    def otra(n, frases):
        json.dump(frases, open(c + "/otra.json", "w")); d = grabacion(r, n)
        with wave.open(f"{d}/{n}-01.wav", "wb") as w: w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(bytes(32000 * 120))
        corre(r, c); return lee(carpetas(r, n) + f"/{n}.txt")
    t = otra("20260101-0001", [[30000, "Lo que se dijo mientras se repetía"], [50000, "y otra cosa que también se dijo"], [70000, "y una tercera para acabar"], [105000, "fuera del hueco"]])
    w = [x for x in registro(c, "whisper") if "-ot" in x]
    di(len(w) == 1 and w[0][w[0].index("-mc") + 1] == "0" and 10000 <= int(w[0][w[0].index("-ot") + 1]) <= 25000 and "--prompt" not in w[0], "el hueco de un bucle se vuelve a oír, solo ese rato y sin contexto")
    di([l[:6] for l in t.splitlines()] == ["[0:00]", "[0:10]", "[0:30]", "[0:50]", "[1:10]", "[1:40]", "[1:50]"] and "fuera del hueco" not in t, "lo recuperado queda en su sitio y en orden")
    t = otra("20260101-0002", [[40000, "Gracias."], [60000, "Gracias."]])
    di("Gracias" not in t and len(t.splitlines()) == 4, "un silencio de verdad sigue en silencio")

# ---- quién habla ----

# El de mentira: el audio de prueba lleva en cada muestra el segundo en que está, así que sabe qué trozo le han dado. Contesta lo que
# se dice en él según voces.json, numerando las voces por orden en ese trozo, como hace el de verdad.
SPEAKERS = """#!/usr/bin/python3
import array, json, os, sys, time, wave
h = os.environ["HOME"]; a = sys.argv
with wave.open(a[-1]) as w: n = w.getnframes() / 16000; ini = array.array("h", w.readframes(1))[0]
open(h + "/voces.log", "a").write(json.dumps({"argv": a[1:], "de": ini, "dura": n}) + "\\n")
g = json.load(open(h + "/voces.json"))
while g.get("cuelga") == ini and os.getppid() != 1: time.sleep(0.05)        # una pasada que no acaba, para cortarla
if g.get("cuelga") == ini: sys.exit(1)
if n > g.get("cabe", 1e9): print("run: backend error"); sys.exit(0)
print("run: ok"); quien = {}
v = [t for t in g["turnos"] if ini <= (t[0] + t[1]) / 2 < ini + n and (len(t) < 5 or n <= 200)]
if v: print("segments: %d" % len(v))
for de, fin, q, texto, *_ in v:
    print("  [%7.2f -> %7.2f] S%d: %s" % (max(0, de - ini), min(n, fin - ini), quien.setdefault(q, len(quien) + 1), texto))
"""
APP2 = f"{T}/bin/appcat"
os.makedirs(f"{T}/bin", exist_ok=True); shutil.copy2(APP, APP2); pon(f"{T}/bin/minutes-speakers", SPEAKERS); os.chmod(f"{T}/bin/minutes-speakers", 0o755)
MOSS = "MOSS-Transcribe-Diarize-Q8_0.gguf"

def larga(raiz, id, seg):
    d = grabacion(raiz, id, ms=seg * 1000)
    with wave.open(f"{d}/{id}-01.wav", "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
        for i in range(seg): w.writeframes(i.to_bytes(2, "little") * 16000)

# tres voces que se van turnando cada 10 s durante 25 min; la tercera no aparece hasta el minuto 12
def charla(seg=1500):
    out = []
    for i, de in enumerate(range(0, seg, 10)):
        q = "BA"[i % 2] if de < 720 else "CBA"[i % 3]
        out.append([de + 0.5, de + 9.5, q, f"frase {i} de la voz {q} con bastantes palabras dentro"])
    return out
NOMBRES = {**NOTAS, "summary": "Ana pide la junta y Person 2 no contesta.", "tasks": [{"what": "Llamar al taller", "who": "Ana", "due": ""}, {"what": "Pagar", "who": "Person 2", "due": ""}],
           "speakers": [{"label": "Person 1", "name": "Ana: [la]\n" + "x" * 60}, {"label": "Person 2", "name": "Speaker 2"}, {"label": "Person 3", "name": ""}, {"label": "Person 9", "name": "Nadie"}]}

def voces_en(txt):
    """Para cada frase del texto: la voz de verdad y quién dice el texto que es."""
    return [(l.split("de la voz ")[1][0], l.split("] ", 1)[1].split(": ")[0]) for l in txt.splitlines()]
def cuadra(txt, n=150):
    p = voces_en(txt); return len(p) == n and len(set(p)) == 3 and len({a for a, _ in p}) == 3 and len({b for _, b in p}) == 3

def preparar(nombre, turnos, notas, seg=1500, modelos=("ggml-medium.bin", MOSS), **mas):
    c = casa(nombre, modelos=modelos); r = f"{T}/{nombre}"
    json.dump({"turnos": turnos, **mas}, open(c + "/voces.json", "w")); json.dump(notas, open(c + "/notas.json", "w"))
    json.dump([[0, "Lo que entiende Whisper, sin saber quién habla, y que da para catalogarlo"]], open(c + "/dicho.json", "w"))
    pon(r + "/Vocabulary.txt", "Kode, Ana\n"); larga(r, "20260101-0001", seg)
    return c, r

def personas():
    t = charla(); t[4][3] += " Vale.[760.34] Sí [12] claro."
    bien = {**NOMBRES, "speakers": [{"label": "Person 1", "name": "Berta: [B]\nB"}, *NOMBRES["speakers"][1:]]}
    c, r = preparar("personas", t, bien)
    rc, s = corre(r, c, "--window", "600", app=APP2); d = carpetas(r, "20260101-0001"); n = d + "/20260101-0001"
    v = registro(c, "voces"); t = lee(n + ".txt"); o = lee(n + ".voices.txt")
    di(rc == 0 and len(v) == 3 and [x["de"] for x in v] == [0, 480, 960] and not registro(c, "whisper"), f"tres ventanas que se solapan 2 min: {[(x['de'], int(x['dura'])) for x in v]}")
    di("760.34" not in o and "[12]" not in o and "dentro Vale. Sí claro." in o, "las marcas de tiempo que se le cuelan a MOSS en la frase se quitan")
    a = v[0]["argv"]; di(a[a.index("--n-ctx") + 1] == "32768" and a[a.index("--vocabulary") + 1] == "Kode,Ana" and "--diarize" in a, "--diarize, --n-ctx 32768 y el vocabulario")
    di(cuadra(o), f"las voces se emparejan aunque cada ventana las numere a su manera: {sorted(set(voces_en(o)))}")
    di(o.startswith("[0:00] Person 1: frase 0 de la voz B") and "Person 3: frase 72" in o, "numeradas por orden de aparición")
    di(sorted(set(voces_en(t))) == [("A", "Person 2"), ("B", "Berta B B"), ("C", "Person 3")], f"nombre limpio puesto; «Speaker 2» y el vacío no: {sorted(set(voces_en(t)))}")
    j = json.load(open(n + ".notes.json")); di([x["label"] for x in j["speakers"]] == ["Person 1", "Person 2", "Person 3"] and j["speakers"][0]["written"] == "Berta B B", "speakers en notes.json")
    di(registro(c, "claude")[0]["entrada"].split("<transcript>\n")[1].startswith("[0:00] Person 1: ") and "speakers" in registro(c, "claude")[0]["argv"][-3], "Claude lee «Person N» y devuelve speakers")
    m = lee(d + "/meeting.md"); h = lee(r + "/Minutes.html")
    di("] Berta B B: frase 0" in m and lee(n + ".whisper") == MOSS, "meeting.md con nombres, y con qué modelo")
    di('<b style="color:#A3161F">Berta B B</b>: frase 0' in h and '<b style="color:#01618A">Person 2</b>' in h and "http://" not in h.replace("http://www.w3.org", ""), "Minutes.html: cada persona con su color, y nada de fuera")

def nombres_y_correccion():
    c, r = preparar("correccion", charla(), {**NOMBRES, "summary": "Ana habla con Luis; Anabel no está.", "tasks": [{"what": "Llamar a Luis", "who": "Ana", "due": ""}], "speakers": [{"label": "Person 1", "name": "Ana"}, {"label": "Person 2", "name": "Luis"}, {"label": "Person 3", "name": "Ana"}]})
    corre(r, c, "--window", "600", app=APP2); d = carpetas(r, "20260101-0001"); n = d + "/20260101-0001"
    antes = (len(registro(c, "voces")), len(registro(c, "claude")))
    def cambia(quien, nombre):
        j = json.load(open(n + ".notes.json")); j["speakers"][quien]["name"] = nombre; json.dump(j, open(n + ".notes.json", "w")); os.remove(d + "/meeting.md"); corre(r, c, "--window", "600", app=APP2)
        return lee(n + ".txt"), json.load(open(n + ".notes.json"))
    t, j = cambia(2, "Marta")
    di(sorted(set(voces_en(t))) == [("A", "Luis"), ("B", "Ana"), ("C", "Marta")], f"dos con el mismo nombre: al corregir una, cada frase sigue con la suya: {sorted(set(voces_en(t)))}")
    t, j = cambia(1, "Luisa"); m = lee(d + "/meeting.md")
    di("] Luisa: " in m and "Llamar a Luisa (Ana)" in m and "Ana habla con Luisa; Anabel" in m and "Llamar a Luisa (Ana)" in lee(r + "/INDEX.md"), "el nombre del dueño llega al texto, resumen, tareas e índice")
    di((len(registro(c, "voces")), len(registro(c, "claude"))) == antes, "sin volver a oír ni a preguntar a Claude")
    t, j = cambia(1, "")
    di("Person 2: " in t and "Luisa" not in lee(d + "/meeting.md"), "sin nombre vuelve a ser Person 2")
    pon(n + ".txt", lee(n + ".txt").replace("frase 0 de", "frase cero de")); t, j = cambia(0, "Berta")
    di("] Berta: frase cero de" in t, "un texto tocado a mano: cambia el nombre y se respeta lo demás")
    os.remove(n + ".notes.json"); os.remove(d + "/meeting.md"); corre(r, c, "--window", "600", app=APP2)
    di(len(registro(c, "voces")) == antes[0] and len(registro(c, "claude")) == antes[1] + 1, "borrando solo las notas se vuelve a preguntar, sin volver a oír")

def no_cabe():
    c, r = preparar("nocabe", charla(), NOMBRES, cabe=400)
    rc, s = corre(r, c, "--window", "600", app=APP2); d = carpetas(r, "20260101-0001")
    di(rc == 0 and not registro(c, "whisper") and cuadra(lee(d + "/20260101-0001.voices.txt")) and "en dos" in s, f"si una ventana no cabe («backend error» con código 0), se parte en dos: {len(registro(c, 'voces'))} pasadas")

def a_medias():
    c, r = preparar("amedias", charla(), NOMBRES, cuelga=960)
    p = subprocess.Popen([APP2, "--cli", "catalogue", r, "--window", "600"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env={**os.environ, "CFFIXED_USER_HOME": c})
    fin = time.time() + 40
    while len(registro(c, "voces")) < 3 and time.time() < fin: time.sleep(0.1)
    p.kill(); p.wait(); d = carpetas(r, "20260101-0001"); w = d + "/20260101-0001.windows"
    di(len(registro(c, "voces")) == 3 and os.path.exists(w) and not os.path.exists(d + "/20260101-0001.txt"), "cortada en la tercera ventana: las dos hechas quedan guardadas")
    g = json.load(open(c + "/voces.json")); del g["cuelga"]; json.dump(g, open(c + "/voces.json", "w"))
    rc, s = corre(r, c, "--window", "600", app=APP2); d = carpetas(r, "20260101-0001"); v = registro(c, "voces")
    di(rc == 0 and [x["de"] for x in v] == [0, 480, 960, 960] and cuadra(lee(d + "/20260101-0001.voices.txt")) and not os.path.exists(d + "/20260101-0001.windows"), f"sigue por donde iba, sin volver a oír lo hecho: {[x['de'] for x in v]}")

def a_whisper():
    c, r = preparar("caida", charla(), NOMBRES, cabe=10)
    pon(carpetas(r, "20260101-0001") + "/20260101-0001.voices.txt", "[0:00] Person 1: de antes")
    rc, s = corre(r, c, "--window", "600", app=APP2); d = carpetas(r, "20260101-0001")
    di(rc == 0 and len(registro(c, "whisper")) >= 1 and "Whisper, sin saber" in lee(d + "/20260101-0001.txt") and lee(d + "/20260101-0001.whisper") == "ggml-medium.bin" and not os.path.exists(d + "/20260101-0001.voices.txt"), "si tampoco, Whisper")
    c, r = preparar("vacio", [], NOMBRES, seg=60); corre(r, c, app=APP2); di(len(registro(c, "whisper")) >= 1, "si no saca nada, Whisper")
    c, r = preparar("sinmodelo", charla(60), NOMBRES, seg=60, modelos=("ggml-medium.bin",)); corre(r, c, app=APP2); di(not registro(c, "voces") and registro(c, "whisper"), "sin el modelo, Whisper como siempre")
    c, r = preparar("solomoss", charla(60), NOMBRES, seg=60, modelos=(MOSS,)); os.remove(c + "/.local/bin/whisper-cli"); corre(r, c, app=APP2); di(len(registro(c, "claude")) == 1, "con el modelo de las voces no hace falta whisper.cpp")

def hueco_voces():
    t = charla(600); [x.append("oculto") for x in t[20:26]]        # un minuto que la primera pasada se salta
    c, r = preparar("huecov", t, {**NOTAS, "speakers": []}, seg=600)
    corre(r, c, app=APP2); d = carpetas(r, "20260101-0001"); o = lee(d + "/20260101-0001.txt")
    v = registro(c, "voces")
    di(len(v) == 2 and 160 <= v[1]["de"] <= 180 and len(o.splitlines()) == 60 and len(set(voces_en(o))) == 2, f"el hueco se vuelve a oír con las mismas voces: {len(o.splitlines())} frases, {sorted(set(voces_en(o)))}")

def de_antes():
    c = casa("antes", modelos=(MOSS,)); r = f"{T}/antes"; d = grabacion(r, "20260101-0001")
    pon(d + "/20260101-0001.txt", "[0:00] Nota: esto no es nadie, y Person 1: tampoco\n[0:09] otra frase")
    pon(d + "/20260101-0001.notes.json", json.dumps({"title": "Old", "summary": "s", "category": "idea", "tags": []}))
    corre(r, c, app=APP2); h = lee(r + "/Minutes.html")
    di("<b style" not in h and "Nota: esto no es nadie" in h and not registro(c, "voces"), "las de antes, sin personas")
    vieja = subprocess.run(["git", "-C", MAC, "show", "HEAD:apps/acta/tools/mac/Sources/Apuntes.swift"], capture_output=True, text=True).stdout
    if "there is no speaker identification" in vieja.lower():
        g = vieja.split('manual = #"""\n')[1].split('\n    """#')[0]; pon(r + "/AGENTS.md", "\n".join(x[4:] for x in g.split("\n")) )
        corre(r, c, app=APP2); di("speaker separation" in lee(r + "/AGENTS.md"), "el AGENTS.md de la versión de antes, sin tocar, se pone al día")

# ---- con el modelo de verdad, si está ----

def real():
    import itertools, re
    A = os.environ.get("MINUTES_REAL", ""); exe = os.path.join(MAC, "build", "minutes-speakers")
    gguf = glob.glob(os.path.join(A, "*.gguf")) if A else []
    if not (gguf and os.path.exists(exe) and all(os.path.exists(os.path.join(A, f)) for f in ("a_limpio.wav", "b_limpio.wav", "ref.json"))):
        print("  --   sin MINUTES_REAL con los audios y el modelo, o sin build/minutes-speakers: no se prueba"); return
    os.makedirs(f"{T}/real-bin", exist_ok=True); app = f"{T}/real-bin/appcat"; shutil.copy2(APP, app); os.symlink(exe, f"{T}/real-bin/minutes-speakers")
    c = casa("real", modelos=()); json.dump({**NOTAS, "speakers": []}, open(c + "/notas.json", "w"))
    m = c + "/Library/Application Support/Minutes for Mac"; os.makedirs(m, exist_ok=True); os.symlink(os.path.abspath(gguf[0]), m + "/MOSS-Transcribe-Diarize-real.gguf")
    ref = json.load(open(os.path.join(A, "ref.json")))
    for k, ventana in (("a", None), ("b", None), ("b", 150)):        # b, también en trozos cortos: se prueba el emparejado
        r = f"{T}/real-{k}{ventana or ''}"; d = grabacion(r, "20260101-0001"); shutil.copy(f"{A}/{k}_limpio.wav", d + "/20260101-0001-01.wav")
        p = subprocess.run([app, "--cli", "catalogue", r] + (["--window", str(ventana)] if ventana else []), capture_output=True, text=True, timeout=1800, env={**os.environ, "CFFIXED_USER_HOME": c})
        d = carpetas(r, "20260101-0001")
        lin = [(int(x[1]) * 60 + int(x[2]), x[3]) for x in re.finditer(r"^\[(\d+):(\d\d)\] (Person \d+): ", lee(d + "/20260101-0001.txt"), re.M)]
        cuenta = {}        # cada décima de lo que dice cada voz, de quién es en el texto (la última frase empezada)
        for ini, fin, voz, _ in ref[k]:
            t = ini + 0.05
            while t < fin:
                q = ([p_ for i, p_ in lin if i <= t + 0.5] or [None])[-1]; cuenta[(voz, q)] = cuenta.get((voz, q), 0) + 1; t += 0.1
        voces = sorted({v for v, _ in cuenta}); hay = sorted({q for _, q in lin})
        bien = 100 * max(sum(cuenta.get(x, 0) for x in zip(voces, o)) for o in itertools.permutations(hay + [None] * len(voces), len(voces))) / sum(cuenta.values())
        di(bien > 90, f"{k}_limpio{f' en trozos de {ventana} s' if ventana else ''}: {bien:.1f} % del tiempo bien atribuido, {len(voces)} voces y {len(hay)} personas")

for f in (real, principal, repetir, sin_agente, eco, huecos, personas, nombres_y_correccion, no_cabe, a_medias, a_whisper, hueco_voces, de_antes):
    print(f.__name__)
    try: f()
    except Exception as x: di(False, f"{type(x).__name__}: {x}")
if fallos: print(f"FALLA ({len(fallos)}); queda en {T}"); sys.exit(1)
shutil.rmtree(T); print("PASA")

#!/usr/bin/env python3
"""Lo que el agente escribe en la carpeta: notas viejas, meeting.md, INDEX.md, AGENTS.md, vocabulario y modelo. La app de verdad
(--cli catalogue) con un whisper-cli y un claude de mentira, en una casa temporal. Sin Kode ni red. Necesita Ruby (para leer YAML).

  catalogo.py
"""
import glob, json, os, shutil, subprocess, sys, tempfile, wave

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
json.dump({"result": {"language": "es"}, "transcription": [{"text": t, "offsets": {"from": ms}} for ms, t in json.load(open(h + "/dicho.json"))]}, open(a[a.index("-of") + 1] + ".json", "w"))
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

def corre(raiz, c, *a):
    r = subprocess.run([APP, "--cli", "catalogue", raiz, *a], capture_output=True, text=True, timeout=60, env={**os.environ, "CFFIXED_USER_HOME": c})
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

for f in (principal, repetir, sin_agente, eco):
    print(f.__name__)
    try: f()
    except Exception as x: di(False, f"{type(x).__name__}: {x}")
if fallos: print(f"FALLA ({len(fallos)}); queda en {T}"); sys.exit(1)
shutil.rmtree(T); print("PASA")

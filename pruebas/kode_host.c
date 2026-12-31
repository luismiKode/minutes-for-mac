/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * Un Kode de mentira en un pseudoterminal: la consola imitada y, detrás, los mx.c, cose.c y cinta.c de verdad. Escribe por
 * stderr «PUERTO <tty>» y lo que va pasando; por --wav deja la grabación como quedaría en la tarjeta.
 *   --mic <s16 a 16 kHz>   lo que oye su micro (si no, silencio)      --boton N   botón azul a los N ms
 *   --parar N              Stop en el Kode a los N ms de grabación    --corta N   el cable se va a los N ms de grabación
 *   --llena N              tarjeta llena a los N ms                   --menu      está en su menú: Minutes se abre con app_run
 *   --sin-minutes          en el menú y sin Minutes instalada         --dura N    acaba a los N ms
 *   --serie                 el puerto, con los ajustes con los que macOS abre un puerto serie (no los de un pseudoterminal)
 *   --espera               al acabar la grabación, sale
 *   --tarjeta               hay grabaciones en $TARJETA: con Minutes abierta las da saca.c, el de verdad; en el menú, un file_get imitado
 *   --corta-bytes N         el cable se va tras N bytes de grabaciones     --rompe N   la línea N sale con un byte cambiado
 *   --lenta US              espera por línea de datos     --rompe-voz   la primera trama «suma tu micro» llega rota
 * Con -DVIEJO se compila contra el mx.c de Minutes 0.0.1. Con -DSINVOZ, contra el mx.c y el cose.c de antes de «can voice».
 */
#include <errno.h>
#include <sys/ttydefaults.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <util.h>

#include "cinta.h"
#include "mx.h"
#ifndef VIEJO
#include "cose.h"
#include "saca.h"
#include "meta.h"
#endif

static int      amo = -1;
static int64_t  us(void) { return (int64_t)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000U); }
static uint32_t ms(void) { return (uint32_t)(us() / 1000); }

static void manda(const char * t)
{
    size_t n = strlen(t);
    while (n > 0U && amo >= 0) {
        const ssize_t k = write(amo, t, n);
        if (k > 0) { t += k; n -= (size_t)k; } else if (errno == EAGAIN) { usleep(200); } else { return; }
    }
}

/* Lo que sale de la tarjeta, con sus percances. */
static bool     tarjeta;
static long     corta_bytes = -1, dados; static int rompe = -1, n_linea, lenta;
__attribute__((unused)) static void datos(const char * t)
{
    static char c[1400];
    snprintf(c, sizeof c, "%s", t);
    if (++n_linea == rompe) { c[strlen(c) - 9U] ^= 1; }
    if (lenta > 0) { usleep((useconds_t)lenta); }
    if (corta_bytes >= 0 && dados >= corta_bytes && amo >= 0) { fprintf(stderr, "CORTA tras %ld bytes\n", dados); manda("#mx d 0"); close(amo); amo = -1; }
    dados += (long)(strlen(c) * 3U / 4U);
    manda(c);
}

static bool     crudo, dentro = true, hay_minutes = true, vivo = true;
static bool     graba, pide_mac;
static int64_t  t_ini;
static cinta_w_t w;
static uint64_t total;
static const char * ruta = "kode.wav";
static int16_t * mic; static size_t n_mic, i_mic;
static void guardar(const int16_t * x, size_t n) { (void)cinta_w_escribir(&w, x, (uint32_t)n); total += n; }
static uint32_t grabado(void) { return (uint32_t)(total / 16U); }

#ifndef VIEJO
static int      fase;
static cose_t   c;
static int16_t  an_mic[COSE_ANILLO], an_mac[COSE_ANILLO];
static bool     mac, llama, del_mac;
#ifndef SINVOZ
static bool     voz;
#endif
static int64_t  t_dato, t_llama;
static void     pon_fase(int f) { fase = f; mx_fase((mx_fase_t)f, grabado()); }
#endif

static void empieza(void)
{
    if (!cinta_w_abrir(&w, ruta)) { fprintf(stderr, "no se puede escribir %s\n", ruta); exit(2); }
    total = 0U; t_ini = us(); graba = true; i_mic = 0U;
#ifndef VIEJO
    cose_iniciar(&c, an_mic, an_mac);
    if (!mx_abierto()) { mx_sesion_nueva(); }
    mac = false; del_mac = false; t_dato = 0; t_llama = 0;
#ifndef SINVOZ
    voz = false;
#endif
    llama = mx_presente() && !mx_abierto();
    pon_fase(MX_LLAMA);
    if (!llama && !mx_abierto()) { pon_fase(MX_MIC); }
#endif
    fprintf(stderr, "EMPIEZA\n");
}

static void acaba(const char * como)
{
    (void)cinta_w_cerrar(&w);
    graba = false;
    fprintf(stderr, "ACABA %s %u ms huecos=%u desbordes=%u\n", como, (unsigned)grabado(), (unsigned)mx_huecos(), (unsigned)mx_desbordes());
#ifndef VIEJO
    mx_cerrar(como);
    mx_despedir();
    pon_fase(MX_LIBRE);
#else
    mx_cerrar();
#endif
}

/* Lo mismo que sesion() de grab.c, sin tarjeta ni pantalla. */
static void sesion(const char * parar)
{
    const int64_t ahora = us();
#ifndef VIEJO
    mx_ms(grabado());
    const uint64_t toca = (uint64_t)((ahora - t_ini) * 16 / 1000);
    static int16_t x[1600];
    while (c.mic.n + 160U <= toca) {
        for (size_t i = 0U; i < 160U; i++) { x[i] = (i_mic < n_mic) ? mic[i_mic] : 0; i_mic++; }
        cose_mic(&c, x, 160U, ahora);
    }
#ifndef SINVOZ
    cose_voz(&c, mx_voz());
    if (mx_voz() != voz) { voz = mx_voz(); fprintf(stderr, "VOZ %s %u ms\n", voz ? "si" : "no", (unsigned)grabado()); }
#endif
    if (mx_fin()) { parar = "done"; }
    if (mx_abierto() && !mac && parar == NULL) { mac = true; t_dato = ahora; cose_mac_abrir(&c, MX_RETRASO_US); }
    if (mac) {
        static int16_t pcm[CINTA_MPB]; static uint8_t adp[CINTA_BLOQUE];
        const bool cr = mx_crudo(); const size_t tam = cr ? MX_TRAMA : CINTA_BLOQUE;
        while (cose_mac_cabe(&c) >= CINTA_MPB) {
            size_t n = tam;
            if (cr && mx_hay() < n) { n = mx_hay() & ~(size_t)1U; }
            if (n == 0U || !mx_sacar(cr ? (uint8_t *)pcm : adp, n)) { break; }
            if (!cr) { cinta_decodificar(adp, pcm); }
            cose_mac(&c, pcm, cr ? n / 2U : CINTA_MPB, ahora);
            t_dato = ahora;
        }
        const bool vacio = mx_hay() < (cr ? 2U : tam);
        const bool sigue = !(vacio && (mx_se_va() || (ahora - t_dato) > (int64_t)MX_CORTE_MS * 1000));
        if (!sigue || parar != NULL) {
            cose_mac_fuera(&c, ahora); mac = false; llama = false;
            if (parar == NULL) { mx_cerrar("cut"); mx_despedir(); if (!del_mac) { pon_fase(MX_MIC); } }
        }
    }
    if (llama && !mac) {
        if ((ahora - t_ini) > (int64_t)MX_LLAMADA_MS * 1000) { llama = false; pon_fase(MX_MIC); }
        else if ((ahora - t_llama) >= 500000) { t_llama = ahora; mx_llamar(); }
    }
    size_t k;
    while ((k = cose_sacar(&c, x, 1600U, ahora)) > 0U) { guardar(x, k); }
    if (cose_del_mac(&c) != del_mac) {
        del_mac = !del_mac; llama = false;
        pon_fase(del_mac ? MX_MAC : MX_MIC);
        fprintf(stderr, "FUENTE %s %u ms\n", del_mac ? "mac" : "mic", (unsigned)grabado());
    }
    if (parar != NULL) {     /* como en el Kode: el micro sigue un instante hasta alcanzar el momento de parar */
        const int64_t fin = us();
        while (cose_del_mac(&c) || (us() - fin) < 60000) {
            const uint64_t t = (uint64_t)((us() - t_ini) * 16 / 1000);
            while (c.mic.n + 160U <= t) { for (size_t i = 0U; i < 160U; i++) { x[i] = (i_mic < n_mic) ? mic[i_mic] : 0; i_mic++; } cose_mic(&c, x, 160U, us()); }
            while ((k = cose_sacar(&c, x, 1600U, us())) > 0U) { guardar(x, k); }
            if ((us() - fin) > 2000000) { fprintf(stderr, "ATASCADA\n"); break; }
            usleep(2000);
        }
        acaba(parar);
    }
#else
    static uint8_t adp[CINTA_BLOQUE]; static int16_t pcm[CINTA_MPB]; static int64_t t_d;
    if (t_d < t_ini) { t_d = ahora; }
    while (mx_sacar(adp, CINTA_BLOQUE)) { cinta_decodificar(adp, pcm); guardar(pcm, CINTA_MPB); t_d = ahora; }
    if (parar == NULL && mx_fin()) { parar = "done"; }
    if (parar == NULL && (ahora - t_d) > 3000000) { parar = "cut"; }
    if (parar != NULL) { acaba(parar); }
#endif
}

#ifndef VIEJO
static bool libre(void) { return !graba; }
static void decir(const char * t) { if (strncmp(t, "#mx d ", 6) == 0) { datos(t); } else { manda(t); } }

/* El file_get de kodeOS: base64 en registros de 162 bytes, el fichero entero y sin poder pararlo. */
static bool file_get(const char * nombre)
{
    static const char L[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    char r[300]; uint8_t b[162]; size_t n;
    if (strncmp(nombre, "minutes/", 8) != 0) { return false; }
    snprintf(r, sizeof r, "%s/%s", META_DIR, nombre + 8);
    FILE * f = fopen(r, "rb"); if (f == NULL) { return false; }
    fseek(f, 0, SEEK_END); const long tam = ftell(f); rewind(f);
    if (tam == 0) { fclose(f); return false; }
    snprintf(r, sizeof r, ">|file name=\"%s\" size=%ld medium=sd\r\n", nombre, tam); manda(r);
    while (amo >= 0 && (n = fread(b, 1U, sizeof b, f)) > 0U) {
        size_t k = 5U; memcpy(r, ">|d=", 4); k = 4U;
        for (size_t i = 0U; i < n; i += 3U) {
            const uint32_t v = ((uint32_t)b[i] << 16) | ((i + 1U < n ? (uint32_t)b[i + 1U] : 0U) << 8) | (i + 2U < n ? b[i + 2U] : 0U);
            r[k++] = L[v >> 18]; r[k++] = L[(v >> 12) & 63U]; r[k++] = i + 1U < n ? L[(v >> 6) & 63U] : '='; r[k++] = i + 2U < n ? L[v & 63U] : '=';
        }
        memcpy(&r[k], "\r\n", 3); datos(r);
    }
    fclose(f);
    return true;
}

/* Lo que hacen ui_ao.c y lib.c con un nombre propuesto. */
static void nombrar(void)
{
    char id[META_ID_MAX], t[META_TITULO_MAX], r[300], tmp[310]; static char j[20000];
    if (graba || !saca_nombre(id, sizeof id, t, sizeof t)) { return; }
    saca_nombre_visto();
    snprintf(r, sizeof r, "%s/%s.json", META_DIR, id); snprintf(tmp, sizeof tmp, "%s/%s.tmp", META_DIR, id);
    FILE * f = fopen(r, "rb"); if (f == NULL) { saca_nombrada(id, "fail"); return; }
    j[fread(j, 1U, sizeof j - 1U, f)] = 0; fclose(f);
    char * p = strstr(j, "\"title\": \"\"");
    if (p == NULL) { saca_nombrada(id, "has"); return; }
    f = fopen(tmp, "wb"); fprintf(f, "%.*s\"title\": \"%s\"%s", (int)(p - j), j, t, p + 11); fclose(f); rename(tmp, r);
    fprintf(stderr, "NOMBRE %s %s\n", id, t);
    saca_nombrada(id, "ok");
}
#endif

static void responde(const char * s) { manda(s); manda("\r\n\033[0mkode> "); }

static void linea(char * l)
{
    char arg[300] = "";
    const char * a = strstr(l, "arg=\"");
    if (a != NULL) { snprintf(arg, sizeof arg, "%s", a + 5); char * f = strrchr(arg, '"'); if (f) { *f = 0; } }
#define FN(n) (dentro && strstr(l, "function name=\"" n "\"") == l)
    bool ok = true;
    if (strcmp(l, "app_list") == 0 && dentro && tarjeta) { responde(">err code=4 msg=absent"); return; }
#ifndef VIEJO
    if (strstr(l, "file_get name=\"") == l) {
        char n2[200]; snprintf(n2, sizeof n2, "%s", l + 15); char * f = strchr(n2, '"'); if (f) { *f = 0; }
        responde(tarjeta && !dentro && file_get(n2) ? ">ok" : ">err code=5 msg=file_get"); return;
    }
    if (FN("mx_list")) { responde(tarjeta && saca_pedir_lista() ? ">ok" : ">err code=5 msg=mx_list"); return; }
    if (FN("mx_get")) { responde(saca_pedir_trozo(arg) ? ">ok" : ">err code=5 msg=mx_get"); return; }
    if (FN("mx_name")) { responde(saca_pedir_nombre(arg) ? ">ok" : ">err code=5 msg=mx_name"); return; }
#endif
    if (strcmp(l, "app_list") == 0) {
        manda(">|name=\"paint\" version=\"00.00.03\" size_kb=900 category=\"tool\" display=\"Paint\"\r\n");
        if (hay_minutes) { manda(">|name=\"acta\" version=\"00.00.02\" size_kb=2100 category=\"tool\" display=\"Minutes\"\r\n"); }
    } else if (strstr(l, "app_run") == l) {
        if (hay_minutes) { responde(">ok"); usleep(400000); dentro = true; fprintf(stderr, "ABRE\n");
#ifndef VIEJO
            manda("#mx hello 2\n");
#endif
            return; }
    } else if (strcmp(l, "function_list") == 0) {
        if (dentro) { manda(">|function=\"mx_start\" arg=string desc=\"Mac stream\"\r\n"); }
#ifndef VIEJO
        if (dentro) { manda(">|function=\"mx_here\" arg=string desc=\"x\"\r\n"); }
#endif
    } else if (FN("mx_start")) {
        ok = !graba;
        if (ok) { mx_abrir(); pide_mac = true; }
    } else if (FN("mx")) { ok = mx_linea(arg) == 0; }
#ifndef VIEJO
    else if (FN("mx_here")) { extern void prueba_aqui(void); prueba_aqui(); }
    else if (FN("mx_stop")) { extern void prueba_fin(void); prueba_fin(); }
    else if (FN("mx_pcm")) {
        const bool nueva = strcmp(arg, "start") == 0;
        ok = !mx_abierto() && (nueva ? !graba : (strcmp(arg, "call") == 0 ? fase == MX_LLAMA : (strcmp(arg, "switch") == 0 && (fase == MX_LLAMA || fase == MX_MIC))));
        if (ok) { responde(">ok"); crudo = true; mx_raw_armar(nueva, ms()); return; }
    }
#else
    else if (FN("mx_stop")) { extern void prueba_fin(void); prueba_fin(); }
#endif
    else if (strstr(l, "function ") == l) {
        char t[120]; const char * n = strstr(l, "name=\"");
        snprintf(t, sizeof t, ">err code=2 msg=name"); (void)n;
        responde(t); return;
    }
    responde(ok ? ">ok" : ">err code=5 msg=mx_pcm");
}

int main(int n, char ** v)
{
    int boton = -1, parar = -1, corta = -1, llena = -1, dura = 60000; bool espera = false, menu = false, serie = false, rompe_voz = false;
    for (int i = 1; i < n; i++) {
#define OP(s) (strcmp(v[i], s) == 0)
        if (OP("--wav")) { ruta = v[++i]; } else if (OP("--boton")) { boton = atoi(v[++i]); } else if (OP("--parar")) { parar = atoi(v[++i]); }
        else if (OP("--corta")) { corta = atoi(v[++i]); } else if (OP("--llena")) { llena = atoi(v[++i]); } else if (OP("--dura")) { dura = atoi(v[++i]); }
        else if (OP("--tarjeta")) { tarjeta = true; } else if (OP("--corta-bytes")) { corta_bytes = atol(v[++i]); } else if (OP("--rompe")) { rompe = atoi(v[++i]); }
        else if (OP("--lenta")) { lenta = atoi(v[++i]); } else if (OP("--espera")) { espera = true; } else if (OP("--serie")) { serie = true; } else if (OP("--menu")) { menu = true; } else if (OP("--sin-minutes")) { menu = true; hay_minutes = false; }
        else if (OP("--rompe-voz")) { rompe_voz = true; }
        else if (OP("--mic")) {
            FILE * f = fopen(v[++i], "rb"); if (f == NULL) { return 2; }
            fseek(f, 0, SEEK_END); n_mic = (size_t)ftell(f) / 2U; rewind(f);
            mic = malloc(n_mic * 2U); (void)!fread(mic, 2U, n_mic, f); fclose(f);
        } else { fprintf(stderr, "opcion %s\n", v[i]); return 64; }
    }
    if (menu) { dentro = false; }
    int esclavo; char tty[128];
    int abierto = -1;
    for (int i = 0; i < 50 && abierto != 0; i++) { abierto = openpty(&amo, &esclavo, tty, NULL, NULL); if (abierto != 0) { usleep(20000); } }   /* con muchos a la vez, macOS falla alguno */
    if (abierto != 0) { perror("openpty"); return 2; }
    fcntl(amo, F_SETFL, O_NONBLOCK);
    if (serie) {      /* IOSerialBSDClient.cpp: iflag, oflag y lflag a cero, TTYDEF_CFLAG, 9600. Se queda abierto para que no se pierdan */
        struct termios t; tcgetattr(esclavo, &t);
        t.c_iflag = 0; t.c_oflag = 0; t.c_lflag = 0; t.c_cflag = TTYDEF_CFLAG; cfsetspeed(&t, TTYDEF_SPEED);
        tcsetattr(esclavo, TCSANOW, &t);
    } else { close(esclavo); }
    mx_iniciar();
#ifndef VIEJO
    mx_decir = &decir; saca_puede = &libre;
#endif
    fprintf(stderr, "PUERTO %s\n", tty);
    const uint32_t t0 = ms();
    bool hubo = false, pulsado = false;
    char l[400]; size_t nl = 0U;

    while (vivo && (ms() - t0) < (uint32_t)dura) {
        uint8_t b[512]; ssize_t k = 0;
        if (amo >= 0
#ifndef VIEJO
            && (!crudo || mx_raw_cabe())
#endif
        ) { k = read(amo, b, sizeof b); }
        if (k < 0) { k = 0; }
        for (ssize_t i = 0; rompe_voz && crudo && i + 7 < k; i++) {   /* un byte del CRC cambiado: esa trama se pierde */
            if (b[i] == 0xA5 && b[i + 1] == 0x5A && b[i + 2] == 4) { b[i + 6] ^= 1; rompe_voz = false; fprintf(stderr, "ROTA la de la voz\n"); }
        }
        if (crudo) {
#ifndef VIEJO
            if (!mx_raw_paso(b, (size_t)k, ms())) { crudo = false; nl = 0U; manda("kode> "); }
#endif
        } else {
            for (ssize_t i = 0; i < k; i++) {
                if (b[i] == '\n' || b[i] == '\r') { l[nl] = 0; if (nl > 0U) { manda(l); manda("\r\n"); linea(l); } nl = 0U; if (crudo) { break; } }
                else if (nl < 240U) { l[nl++] = (char)b[i]; }
            }
        }
        if ((mx_pide_empezar() || pide_mac) && !graba) {
            pide_mac = false; empieza(); hubo = true; }
        if (boton >= 0 && !pulsado && (ms() - t0) >= (uint32_t)boton) { pulsado = true; fprintf(stderr, "BOTON\n"); empieza(); hubo = true; }
        if (graba) {
            const uint32_t g = (uint32_t)((us() - t_ini) / 1000);
            if (corta >= 0 && g >= (uint32_t)corta && amo >= 0) { fprintf(stderr, "CORTA %u ms\n", (unsigned)grabado()); close(amo); amo = -1; }
            sesion((parar >= 0 && g >= (uint32_t)parar) ? "stop" : ((llena >= 0 && g >= (uint32_t)llena) ? "full" : NULL));
        } else if (hubo && espera && !crudo) { const uint32_t t = ms(); static uint32_t tf; if (tf == 0U) { tf = t; } if ((t - tf) > 1500U) { break; } }
#ifndef VIEJO
        if (tarjeta && !crudo) { (void)saca_paso(); nombrar(); if (amo < 0 && !graba) { break; } }
#endif
        if (k == 0) { usleep(1000); }
    }
    if (graba) { sesion("stop"); }
    return 0;
}

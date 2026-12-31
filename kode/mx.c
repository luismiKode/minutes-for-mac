/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "mx.h"

#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

#ifndef MX_SOLO_HOST
#include "esp_heap_caps.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "khal_console.h"
#include "kode_sys.h"

#include "grab.h"
#include "lib.h"
#include "saca.h"
#endif

#define ANILLO MX_ANILLO

static uint8_t *   l_anillo;
static atomic_uint l_cab, l_cola;     /* escribe la consola, lee el grabador */
static atomic_bool l_abierto, l_fin, l_pide;
static atomic_uint l_huecos, l_desbordes, l_bytes;
static unsigned    l_seq;
static bool        l_seq_vale;
static unsigned    l_deuda;         /* líneas tiradas con el anillo lleno: se reponen en ceros, que los bloques no se descoloquen */

static atomic_bool l_crudo;
static atomic_bool l_aqui, l_se_va;
static atomic_bool l_voz;
static atomic_uint l_saludos;
static atomic_int  l_fase;
static atomic_uint l_fase_ms;
static const char * _Atomic l_motivo = "done";

void (*mx_decir)(const char * linea);

int mx_b64(const char * txt, uint8_t * const out, const size_t cap)
{
    uint32_t acc = 0U;
    int      bits = 0;
    size_t   n = 0U;

    for (; *txt != '\0'; txt++) {
        const char c = *txt;
        int v;
        if ((c >= 'A') && (c <= 'Z')) { v = c - 'A'; }
        else if ((c >= 'a') && (c <= 'z')) { v = c - 'a' + 26; }
        else if ((c >= '0') && (c <= '9')) { v = c - '0' + 52; }
        else if (c == '+') { v = 62; }
        else if (c == '/') { v = 63; }
        else if (c == '=') { break; }
        else { return -1; }
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (n >= cap) { return -1; }
            out[n++] = (uint8_t)(acc >> bits);
        }
    }
    return (int)n;
}

static void meter(const uint8_t * const d, const size_t n)
{
    const unsigned cab = atomic_load(&l_cab);
    if ((ANILLO - (cab - atomic_load(&l_cola))) < n) {   /* no cabe: se apunta y se devuelve en ceros cuando haya sitio */
        atomic_fetch_add(&l_desbordes, 1U);
        l_deuda++;
        return;
    }
    for (size_t i = 0U; i < n; i++) {
        l_anillo[(cab + i) & (ANILLO - 1U)] = (d != NULL) ? d[i] : 0U;
    }
    atomic_store(&l_cab, cab + (unsigned)n);
}

size_t mx_hay(void) { return (size_t)(atomic_load(&l_cab) - atomic_load(&l_cola)); }

bool mx_sacar(uint8_t * const out, const size_t n)
{
    const unsigned cola = atomic_load(&l_cola);
    if ((atomic_load(&l_cab) - cola) < n) {
        return false;
    }
    for (size_t i = 0U; i < n; i++) {
        out[i] = l_anillo[(cola + i) & (ANILLO - 1U)];
    }
    atomic_store(&l_cola, cola + (unsigned)n);
    return true;
}

static void abrir(const bool crudo)
{
    atomic_store(&l_crudo, crudo);
    atomic_store(&l_cola, atomic_load(&l_cab));
    atomic_store(&l_fin, false);
    atomic_store(&l_se_va, false);
    atomic_store(&l_huecos, 0U);
    atomic_store(&l_desbordes, 0U);
    atomic_store(&l_bytes, 0U);
    l_seq_vale = false;
    l_deuda    = 0U;
    atomic_store(&l_abierto, true);
}

void mx_abrir(void) { abrir(false); }

void mx_cerrar(const char * const motivo)
{
    atomic_store(&l_voz, false);
    atomic_store(&l_motivo, motivo);
    atomic_store(&l_abierto, false);
}

static void decir_txt(const char * const t) { if (mx_decir != NULL) { mx_decir(t); } }

static void decir_fase(void)
{
    static const char * const N[] = { "idle", "mic", "mic", "mac" };
    char txt[40];
    (void)snprintf(txt, sizeof txt, "#mx rec %s %u\n", N[atomic_load(&l_fase)], atomic_load(&l_fase_ms));
    decir_txt(txt);
}

bool mx_abierto(void)  { return atomic_load(&l_abierto); }
bool mx_presente(void) { return atomic_load(&l_aqui); }
uint32_t mx_saludos(void) { return atomic_load(&l_saludos); }
bool mx_se_va(void)    { return atomic_load(&l_se_va); }
bool mx_voz(void)      { return atomic_load(&l_voz); }
void mx_ms(const uint32_t ms) { atomic_store(&l_fase_ms, (unsigned)ms); }
void mx_llamar(void)   { decir_txt("#mx call\n"); }
void mx_sesion_nueva(void) { atomic_store(&l_fin, false); atomic_store(&l_se_va, false); }

void mx_fase(const mx_fase_t f, const uint32_t ms)
{
    const int antes = atomic_exchange(&l_fase, (int)f);
    atomic_store(&l_fase_ms, (unsigned)ms);
    if (antes != (int)f) { decir_fase(); }
}

void mx_aqui(void)
{
    atomic_store(&l_aqui, true);
    atomic_fetch_add(&l_saludos, 1U);
    decir_txt("#mx can voice\n");   /* en línea aparte: las de siempre no cambian, las apps de antes no la miran */
    decir_fase();
}

static void decir_fin(void)
{
    char txt[32];
    (void)snprintf(txt, sizeof txt, "#mx end %s\n", atomic_load(&l_motivo));
    decir_txt(txt);
}

void mx_despedir(void)
{
    if (!atomic_load(&l_crudo)) { decir_fin(); }   /* en crudo lo dice mx_raw_paso, que es quien suelta la consola */
}

bool     mx_crudo(void)     { return atomic_load(&l_crudo); }
bool     mx_fin(void)       { return atomic_load(&l_fin); }
uint32_t mx_huecos(void)    { return atomic_load(&l_huecos); }
uint32_t mx_desbordes(void) { return atomic_load(&l_desbordes); }
uint32_t mx_bytes(void)     { return atomic_load(&l_bytes); }
bool     mx_pide_empezar(void) { return atomic_exchange(&l_pide, false); }

static int hex(const char c)
{
    if ((c >= '0') && (c <= '9')) { return c - '0'; }
    if ((c >= 'a') && (c <= 'f')) { return c - 'a' + 10; }
    if ((c >= 'A') && (c <= 'F')) { return c - 'A' + 10; }
    return -1;
}

/* Una línea del flujo. 0 = dentro; -1 = no se acepta (no se graba del Mac o viene mal). */
int mx_linea(const char * const arg)
{
    uint8_t d[MX_LINEA];

    if (!atomic_load(&l_abierto) || atomic_load(&l_crudo) || (arg == NULL) || (hex(arg[0]) < 0) || (hex(arg[1]) < 0)) {
        return -1;
    }
    const unsigned seq = (unsigned)((hex(arg[0]) << 4) | hex(arg[1]));
    const int n = mx_b64(&arg[2], d, sizeof d);
    if (n <= 0) {
        return -1;
    }
    if (l_seq_vale) {   /* las líneas que faltan se rellenan con ceros: los bloques siguen en su sitio */
        const unsigned faltan = (seq - l_seq) & 0xFFU;
        for (unsigned k = 0U; k < faltan; k++) {
            meter(NULL, MX_LINEA);
        }
        atomic_fetch_add(&l_huecos, faltan);
    }
    l_seq      = (seq + 1U) & 0xFFU;
    l_seq_vale = true;
    while ((l_deuda > 0U) && ((ANILLO - mx_hay()) >= (2U * MX_LINEA))) {
        l_deuda--;
        meter(NULL, MX_LINEA);
    }
    meter(d, (size_t)n);
    atomic_fetch_add(&l_bytes, (unsigned)n);
    return 0;
}

/* ---- El modo crudo: tramas binarias con CRC ---- */

#define RAW_CAB        6U
#define RAW_ESPERA_MS  2000U   /* de «ready» a la primera trama buena */
#define RAW_CALLA_MS   300U    /* al acabar, silencio en el cable antes de volver a las líneas: lo que venía de camino se tira */

typedef enum { RAW_NADA = 0, RAW_ESPERA, RAW_GRABA, RAW_VACIA } raw_estado_t;

static raw_estado_t l_raw;
static uint8_t      l_tr[RAW_CAB + MX_TRAMA + 2U];
static size_t       l_tr_n;
static bool         l_raw_pide;     /* con la primera trama hay que empezar a grabar */
static bool         l_tr_lista;     /* trama entera que aún no cabe en el anillo */
static uint8_t      l_raw_seq;
static uint32_t     l_raw_t, l_raw_acks;

uint16_t mx_crc(const uint8_t * const d, const size_t n)
{
    uint16_t c = 0xFFFFU;
    for (size_t i = 0U; i < n; i++) {
        c = (uint16_t)((c >> 8) | (c << 8));
        c ^= d[i];
        c ^= (uint16_t)((c & 0xFFU) >> 4);
        c ^= (uint16_t)(c << 12);
        c ^= (uint16_t)((c & 0xFFU) << 5);
    }
    return c;
}

void mx_raw_armar(const bool empezar, const uint32_t ahora)
{
    char txt[32];

    l_tr_n = 0U; l_tr_lista = false; l_raw_acks = 0U; l_raw_t = ahora;
    l_raw_pide = empezar;
    atomic_store(&l_voz, false);
    l_raw = RAW_ESPERA;
    (void)snprintf(txt, sizeof txt, "#mx ready win=%u\n", (unsigned)MX_VENTANA);
    decir_txt(txt);
}

bool mx_raw_cabe(void) { return !l_tr_lista; }

/* La trama de l_tr, ya comprobada. false = no cabe todavía. */
static bool trama(void)
{
    const uint8_t tipo = l_tr[2];
    const size_t  lon  = (size_t)l_tr[4] | ((size_t)l_tr[5] << 8);
    char          txt[32];

    if (l_raw == RAW_VACIA) {
        return true;
    }
    if ((tipo == 4U) || (tipo == 5U)) {   /* solo apuntan la bandera: ni secuencia, ni ack, ni cambian lo que se espera */
        atomic_store(&l_voz, tipo == 4U);
        return true;
    }
    if (tipo != 1U) {
        if (l_raw == RAW_GRABA) {
            atomic_store((tipo == 2U) ? &l_fin : &l_se_va, true);
        } else {
            atomic_store(&l_motivo, "done");
            l_raw = RAW_VACIA;
            decir_fin();
        }
        return true;
    }
    if (l_raw == RAW_ESPERA) {
        abrir(true);
        l_raw_seq = l_tr[3];
        l_raw     = RAW_GRABA;
        if (l_raw_pide) { atomic_store(&l_pide, true); }
    }
    const size_t faltan = (size_t)(uint8_t)(l_tr[3] - l_raw_seq);
    if ((ANILLO - mx_hay()) < ((faltan + 1U) * MX_TRAMA)) {
        return false;
    }
    for (size_t k = 0U; k < faltan; k++) {   /* una trama rota en el cable: silencio en su sitio */
        meter(NULL, lon);
    }
    atomic_fetch_add(&l_huecos, (unsigned)faltan);
    meter(&l_tr[RAW_CAB], lon);
    atomic_fetch_add(&l_bytes, (unsigned)lon);
    l_raw_seq   = (uint8_t)(l_tr[3] + 1U);
    l_raw_acks += (uint32_t)faltan + 1U;
    (void)snprintf(txt, sizeof txt, "#mx ack %u\n", (unsigned)l_raw_acks);
    decir_txt(txt);
    return true;
}

/* Quita de l_tr los bytes que no pueden ser el principio de una trama. */
static void alinear(size_t desde)
{
    while ((desde < l_tr_n) && ((l_tr[desde] != 0xA5U) || (((desde + 1U) < l_tr_n) && (l_tr[desde + 1U] != 0x5AU)))) {
        desde++;
    }
    memmove(l_tr, &l_tr[desde], l_tr_n - desde);
    l_tr_n -= desde;
}

/* Hasta dónde hay que llenar l_tr para poder decidir; 0 = lo que hay no es una trama. */
static size_t meta_trama(void)
{
    if (l_tr_n < RAW_CAB) {
        return RAW_CAB;
    }
    const size_t lon = (size_t)l_tr[4] | ((size_t)l_tr[5] << 8);
    const bool   ok  = ((l_tr[2] == 1U) && (lon > 0U) && (lon <= MX_TRAMA) && ((lon & 1U) == 0U)) || ((l_tr[2] >= 2U) && (l_tr[2] <= 5U) && (lon == 0U));
    return ok ? (RAW_CAB + lon + 2U) : 0U;
}

/* Resuelve lo que ya hay entero en l_tr. */
static void mirar(void)
{
    for (;;) {
        alinear(0U);
        const size_t m = meta_trama();
        if (m == 0U) { alinear(1U); continue; }
        if (l_tr_n < m) { return; }
        if (mx_crc(&l_tr[2], m - 4U) != (uint16_t)(l_tr[m - 2U] | ((unsigned)l_tr[m - 1U] << 8))) { alinear(1U); continue; }
        if (!trama()) { l_tr_lista = true; return; }
        l_tr_lista = false;
        memmove(l_tr, &l_tr[m], l_tr_n - m);
        l_tr_n -= m;
    }
}

bool mx_raw_paso(const uint8_t * d, size_t n, const uint32_t ahora)
{
    if (l_raw == RAW_NADA) {
        return false;
    }
    if ((l_raw == RAW_GRABA) && !atomic_load(&l_abierto)) {   /* el grabador ha cerrado: se le dice al Mac y se vacía el cable */
        l_raw      = RAW_VACIA;
        l_raw_t    = ahora;
        l_tr_lista = false;
        decir_fin();
    }
    if (l_raw == RAW_VACIA) {
        if (n > 0U) { l_raw_t = ahora; }
        if ((ahora - l_raw_t) >= RAW_CALLA_MS) { l_raw = RAW_NADA; }
        return l_raw != RAW_NADA;
    }
    if (l_tr_lista) {
        mirar();
    }
    while ((n > 0U) && !l_tr_lista) {
        const size_t m = meta_trama();
        size_t       k = (m > l_tr_n) ? (m - l_tr_n) : 1U;
        if (k > n) { k = n; }
        memcpy(&l_tr[l_tr_n], d, k);
        l_tr_n += k; d += k; n -= k;
        mirar();
    }
    if ((l_raw == RAW_ESPERA) && ((ahora - l_raw_t) >= RAW_ESPERA_MS)) {   /* el Mac no llegó a mandar nada: no se graba */
        atomic_store(&l_motivo, "timeout");
        l_raw   = RAW_VACIA;
        l_raw_t = ahora;
        decir_fin();
    }
    return true;
}

#ifndef MX_SOLO_HOST
static kode_status_t fn_start(const kode_value_t * const arg)
{
    (void)arg;
    if ((grab_estado() != GRAB_LIBRE) || !lib_sd() || (lib_libres_mb() < 50U)) {
        return KODE_ERROR;
    }
    mx_abrir();                    /* el flujo entra desde ya: el Mac no espera */
    atomic_store(&l_pide, true);   /* la interfaz lo recoge en su siguiente pasada; si no está en el inicio, lo cierra */
    return KODE_OK;
}

static uint32_t ms(void) { return (uint32_t)(esp_timer_get_time() / 1000); }

/* En la tarea lectora de la consola, mientras dura el modo crudo. */
static void raw_bomba(void)
{
    static uint8_t buf[512];
    int32_t        n = 0;

    if (mx_raw_cabe()) {
        n = khal_console_read_raw(buf, sizeof buf, 20U);
    } else {
        vTaskDelay(pdMS_TO_TICKS(5));   /* el anillo está lleno: sin confirmar, el Mac espera */
    }
    if (!mx_raw_paso(buf, (n > 0) ? (size_t)n : 0U, ms())) {
        khal_console_raw_end();
    }
}

static atomic_bool l_empieza;
static void raw_armado(void) { mx_raw_armar(atomic_load(&l_empieza), ms()); }

static void decir(const char * const txt) { khal_console_write(txt, strlen(txt)); }

static kode_status_t fn_pcm(const kode_value_t * const arg)
{
    const char * const modo  = (arg != NULL) ? arg->s : "";
    const int          fase  = atomic_load(&l_fase);
    const bool         nueva = strcmp(modo, "start") == 0;
    bool               vale;

    if (atomic_load(&l_abierto)) {
        vale = false;
    } else if (nueva) {
        vale = (grab_estado() == GRAB_LIBRE) && lib_sd() && (lib_libres_mb() >= 50U);
    } else if (strcmp(modo, "call") == 0) {
        vale = fase == (int)MX_LLAMA;
    } else {
        vale = (strcmp(modo, "switch") == 0) && ((fase == (int)MX_LLAMA) || (fase == (int)MX_MIC));
    }
    if (!vale) {
        return KODE_ERROR;
    }
    atomic_store(&l_empieza, nueva);
    return khal_console_raw_begin(&raw_bomba, &raw_armado);
}

static kode_status_t fn_aqui(const kode_value_t * const arg)
{
    (void)arg;
    mx_aqui();
    return KODE_OK;
}

static kode_status_t fn_linea(const kode_value_t * const arg)
{
    return ((arg != NULL) && (mx_linea(arg->s) == 0)) ? KODE_OK : KODE_ERROR;
}

static kode_status_t fn_stop(const kode_value_t * const arg)
{
    (void)arg;
    atomic_store(&l_fin, true);
    return KODE_OK;
}

static kode_status_t fn_lista(const kode_value_t * const arg)  { (void)arg; return saca_pedir_lista() ? KODE_OK : KODE_ERROR; }
static kode_status_t fn_trozo(const kode_value_t * const arg)  { return ((arg != NULL) && saca_pedir_trozo(arg->s)) ? KODE_OK : KODE_ERROR; }
static kode_status_t fn_nombre(const kode_value_t * const arg) { return ((arg != NULL) && saca_pedir_nombre(arg->s)) ? KODE_OK : KODE_ERROR; }

/* El SDK rechaza la tabla entera si una sola descripción pasa de KODE_ROW_DESC_MAX, y entonces el Mac no encuentra Minutes: que no compile. */
#define DESC(s) (&(s)[0U * sizeof(char[(sizeof(s) - 1U <= KODE_ROW_DESC_MAX) ? 1 : -1])])

static const kode_function_t FUNCIONES[] = {
    { .name = "mx_start", .arg = KODE_TYPE_STRING, .run = fn_start, .desc = DESC("Mac stream: ask to start recording") },
    { .name = "mx_here", .arg = KODE_TYPE_STRING, .run = fn_aqui, .desc = DESC("Minutes for Mac is listening") },
    { .name = "mx_pcm", .arg = KODE_TYPE_STRING, .run = fn_pcm, .desc = DESC("Mac audio, PCM frames: start, call, switch") },
    { .name = "mx", .arg = KODE_TYPE_STRING, .run = fn_linea, .desc = DESC("Mac stream: 2 hex seq + base64 of 128 bytes") },
    { .name = "mx_stop", .arg = KODE_TYPE_NONE, .run = fn_stop, .desc = DESC("stop recording") },
    { .name = "mx_list", .arg = KODE_TYPE_NONE, .run = fn_lista, .desc = DESC("list the recordings") },
    { .name = "mx_get", .arg = KODE_TYPE_STRING, .run = fn_trozo, .desc = DESC("read a recording: file, offset") },
    { .name = "mx_name", .arg = KODE_TYPE_STRING, .run = fn_nombre, .desc = DESC("name a recording that has none: id, name") },
};

void mx_iniciar(void)
{
    l_anillo = heap_caps_malloc(ANILLO, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (l_anillo != NULL) {
        mx_decir = &decir;
        if (KODE_FUNCTIONS_ADD(FUNCIONES) == KODE_OK) {
            decir("#mx hello 2\n");
        } else {
            KLOG_E("mx", "sin órdenes por el cable: el audio del Mac no va");
        }
    }
}
#else
static uint8_t l_anillo_host[ANILLO];
void mx_iniciar(void) { l_anillo = l_anillo_host; }
#endif

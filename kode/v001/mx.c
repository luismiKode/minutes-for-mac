/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "mx.h"

#include <stdatomic.h>
#include <string.h>

#ifndef MX_SOLO_HOST
#include "esp_heap_caps.h"
#include "kode_sys.h"

#include "grab.h"
#include "lib.h"
#endif

#define ANILLO 32768U   /* 4 s de flujo: potencia de dos */

static uint8_t *   l_anillo;
static atomic_uint l_cab, l_cola;     /* escribe la consola, lee el grabador */
static atomic_bool l_abierto, l_fin, l_pide;
static atomic_uint l_huecos, l_desbordes, l_bytes;
static unsigned    l_seq;
static bool        l_seq_vale;
static unsigned    l_deuda;         /* líneas tiradas con el anillo lleno: se reponen en ceros, que los bloques no se descoloquen */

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

void mx_abrir(void)
{
    atomic_store(&l_cola, atomic_load(&l_cab));
    atomic_store(&l_fin, false);
    atomic_store(&l_huecos, 0U);
    atomic_store(&l_desbordes, 0U);
    atomic_store(&l_bytes, 0U);
    l_seq_vale = false;
    l_deuda    = 0U;
    atomic_store(&l_abierto, true);
}

void     mx_cerrar(void)    { atomic_store(&l_abierto, false); }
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

    if (!atomic_load(&l_abierto) || (arg == NULL) || (hex(arg[0]) < 0) || (hex(arg[1]) < 0)) {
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

static const kode_function_t FUNCIONES[] = {
    { .name = "mx_start", .arg = KODE_TYPE_STRING, .run = fn_start, .desc = "Mac stream: ask to start recording" },
    { .name = "mx", .arg = KODE_TYPE_STRING, .run = fn_linea, .desc = "Mac stream: 2 hex seq + base64 of 128 bytes" },
    { .name = "mx_stop", .arg = KODE_TYPE_NONE, .run = fn_stop, .desc = "Mac stream: end, close the tape" },
};

void mx_iniciar(void)
{
    l_anillo = heap_caps_malloc(ANILLO, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (l_anillo != NULL) {
        (void)KODE_FUNCTIONS_ADD(FUNCIONES);
    }
}
#else
static uint8_t l_anillo_host[ANILLO];
void mx_iniciar(void) { l_anillo = l_anillo_host; }
#endif

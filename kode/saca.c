/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "saca.h"

#include <dirent.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

#include "meta.h"
#include "mx.h"

#ifndef MX_SOLO_HOST
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#include "grab.h"
#include "lib.h"
#include "play.h"
#endif

enum { S_NADA = 0, S_LISTA, S_TROZO };

#define FICHERO_MAX (META_ID_MAX + 8U)
#define BLOQUE      (SACA_LINEA * 16U)

static atomic_int  l_que;                     /* lo pone la consola con el hueco libre; lo quita la tarea al acabar */
static char        l_fichero[FICHERO_MAX];
static uint32_t    l_desde;
static atomic_bool l_nom;
static char        l_nom_id[META_ID_MAX], l_nom_txt[META_TITULO_MAX];

static bool siempre(void) { return true; }
bool (*saca_puede)(void) = siempre;

static void avisa(void);
static void dice(const char * const t) { if (mx_decir != NULL) { mx_decir(t); } }

static bool de_id(const char c)
{
    return ((c >= '0') && (c <= '9')) || ((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) || (c == '-') || (c == '_');
}

/* Una ficha o un tramo nuestros, y nada más: ni rutas ni otros ficheros. */
static bool nuestro(const char * const n)
{
    const size_t k = strlen(n);
    size_t       p = 0U;

    while (de_id(n[p])) { p++; }
    return (p > 0U) && (k < FICHERO_MAX) && ((strcasecmp(&n[p], ".json") == 0) || (strcasecmp(&n[p], ".wav") == 0));
}

static void ruta_de(char * const out, const size_t cap, const char * const n) { (void)snprintf(out, cap, "%s/%.31s", META_DIR, n); }

/* El primer trozo de `arg`, hasta el espacio; devuelve lo que sigue, o NULL. */
static const char * palabra(const char * const arg, char * const out, const size_t cap)
{
    const char * const e = (arg != NULL) ? strchr(arg, ' ') : NULL;
    const size_t       k = (e != NULL) ? (size_t)(e - arg) : 0U;

    if ((k == 0U) || (k >= cap)) { return NULL; }
    memcpy(out, arg, k);
    out[k] = '\0';
    return e + 1;
}

bool saca_pedir_lista(void)
{
    if ((atomic_load(&l_que) != S_NADA) || !saca_puede()) { return false; }
    atomic_store(&l_que, S_LISTA);
    avisa();
    return true;
}

bool saca_pedir_trozo(const char * const arg)
{
    if ((atomic_load(&l_que) != S_NADA) || !saca_puede()) { return false; }
    const char * const n = palabra(arg, l_fichero, sizeof l_fichero);
    if ((n == NULL) || !nuestro(l_fichero) || (n[0] < '0') || (n[0] > '9')) { return false; }
    l_desde = (uint32_t)strtoul(n, NULL, 10);
    atomic_store(&l_que, S_TROZO);
    avisa();
    return true;
}

bool saca_pedir_nombre(const char * const arg)
{
    if (atomic_load(&l_nom)) { return false; }
    const char * n = palabra(arg, l_nom_id, sizeof l_nom_id);
    size_t       k = 0U;

    if (n == NULL) { return false; }
    for (const char * c = l_nom_id; *c != '\0'; c++) { if (!de_id(*c)) { return false; } }
    while (*n == ' ') { n++; }
    for (; (*n != '\0') && (k < (sizeof l_nom_txt - 1U)); n++) {   /* ASCII y nada que estorbe en la ficha */
        if ((*n >= ' ') && (*n <= '~') && (*n != '"') && (*n != '\\')) { l_nom_txt[k++] = *n; }
    }
    while ((k > 0U) && (l_nom_txt[k - 1U] == ' ')) { k--; }
    l_nom_txt[k] = '\0';
    if (k == 0U) { return false; }
    atomic_store(&l_nom, true);
    return true;
}

bool saca_nombre(char * const id, const size_t cap_id, char * const nombre, const size_t cap_nombre)
{
    if (!atomic_load(&l_nom)) { return false; }
    (void)snprintf(id, cap_id, "%s", l_nom_id);
    (void)snprintf(nombre, cap_nombre, "%s", l_nom_txt);
    return true;
}

void saca_nombre_visto(void) { atomic_store(&l_nom, false); }

void saca_nombrada(const char * const id, const char * const como)
{
    char t[64];
    (void)snprintf(t, sizeof t, "#mx named %s %s\n", id, como);
    dice(t);
}

static void lista(void)
{
    char          ruta[96], t[80];
    unsigned      n = 0U;
    DIR * const   d = opendir(META_DIR);

    if (d != NULL) {
        for (struct dirent * e = readdir(d); (e != NULL) && saca_puede(); e = readdir(d)) {
            struct stat st;
            if (!nuestro(e->d_name)) { continue; }
            ruta_de(ruta, sizeof ruta, e->d_name);
            if (stat(ruta, &st) != 0) { continue; }
            (void)snprintf(t, sizeof t, "#mx f %.31s %lu\n", e->d_name, (unsigned long)st.st_size);
            dice(t);
            n++;
        }
        (void)closedir(d);
    }
    atomic_store(&l_que, S_NADA);   /* antes de decirlo: con el cierre, el Mac pide lo siguiente en el acto */
    if (saca_puede()) {   /* sin este cierre, el Mac no se cree la lista */
        (void)snprintf(t, sizeof t, "#mx fend %u\n", n);
        dice(t);
    }
}

static size_t b64(char * const out, const uint8_t * const d, const size_t n)
{
    static const char L[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    size_t            k = 0U;

    for (size_t i = 0U; i < n; i += 3U) {
        const uint32_t v = ((uint32_t)d[i] << 16) | (((i + 1U) < n) ? ((uint32_t)d[i + 1U] << 8) : 0U) | (((i + 2U) < n) ? d[i + 2U] : 0U);
        out[k++] = L[(v >> 18) & 63U];
        out[k++] = L[(v >> 12) & 63U];
        out[k++] = ((i + 1U) < n) ? L[(v >> 6) & 63U] : '=';
        out[k++] = ((i + 2U) < n) ? L[v & 63U] : '=';
    }
    return k;
}

static void trozo(void)
{
    static char     t[((SACA_LINEA / 3U) * 4U) + 40U];
    static uint8_t  buf[BLOQUE];
    char            ruta[96];
    uint32_t        va = l_desde;
    const uint32_t  tope = l_desde + SACA_TROZO;

    ruta_de(ruta, sizeof ruta, l_fichero);
    FILE * const f = fopen(ruta, "rb");
    if (f != NULL) {
        (void)setvbuf(f, NULL, _IONBF, 0);   /* ya se lee en bloques */
        bool sigue = fseek(f, (long)va, SEEK_SET) == 0;
        while (sigue && (va < tope) && saca_puede()) {
            const size_t queda = (size_t)(tope - va);
            const size_t n     = fread(buf, 1U, (queda < BLOQUE) ? queda : BLOQUE, f);
            sigue = n == BLOQUE;
            for (size_t i = 0U; i < n; i += SACA_LINEA) {
                const size_t m = ((n - i) < SACA_LINEA) ? (n - i) : SACA_LINEA;
                size_t       k = (size_t)snprintf(t, sizeof t, "#mx d %x %04x ", (unsigned)va, (unsigned)mx_crc(&buf[i], m));
                k += b64(&t[k], &buf[i], m);
                t[k] = '\n'; t[k + 1U] = '\0';
                dice(t);
                va += (uint32_t)m;
            }
        }
        (void)fclose(f);
    }
    atomic_store(&l_que, S_NADA);
    (void)snprintf(t, sizeof t, "#mx dend %u\n", (unsigned)va);
    dice(t);
}

bool saca_paso(void)
{
    const int q = atomic_load(&l_que);
    if (q == S_NADA) { return false; }
    if (q == S_LISTA) { lista(); } else { trozo(); }
    return true;
}

#ifndef MX_SOLO_HOST
static TaskHandle_t l_tarea;
static void avisa(void) { if (l_tarea != NULL) { xTaskNotifyGive(l_tarea); } }

static bool buen_momento(void)
{
    return (grab_estado() == GRAB_LIBRE) && (play_estado() != PLAY_SONANDO) && (play_estado() != PLAY_CARGANDO) && lib_sd();
}

static void tarea(void * const arg)
{
    (void)arg;
    for (;;) {
        (void)ulTaskNotifyTake(pdTRUE, portMAX_DELAY);   /* dormida mientras no se pida nada */
        (void)saca_paso();
    }
}

void saca_iniciar(void)
{
    saca_puede = &buen_momento;
    (void)xTaskCreate(tarea, "saca", 5120, NULL, 2, &l_tarea);   /* por debajo de todo: copiar nunca le quita nada a nadie */
}
#else
static void avisa(void) { }
#endif

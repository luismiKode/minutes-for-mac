/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "cinta.h"

#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const int16_t PASOS[89] = {
    7,     8,     9,     10,    11,    12,    13,    14,    16,    17,    19,    21,    23,    25,    28,
    31,    34,    37,    41,    45,    50,    55,    60,    66,    73,    80,    88,    97,    107,   118,
    130,   143,   157,   173,   190,   209,   230,   253,   279,   307,   337,   371,   408,   449,   494,
    544,   598,   658,   724,   796,   876,   963,   1060,  1166,  1282,  1411,  1552,  1707,  1878,  2066,
    2272,  2499,  2749,  3024,  3327,  3660,  4026,  4428,  4871,  5358,  5894,  6484,  7132,  7845,  8630,
    9493,  10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767
};
static const int8_t SALTO[8] = { -1, -1, -1, -1, 2, 4, 6, 8 };

static inline int acotar(const int v, const int lo, const int hi)
{
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

/* Lo que reconstruye el descodificador con el código `c` y el paso `paso`. */
static inline int delta(const int c, const int paso)
{
    int d = paso >> 3;
    if ((c & 4) != 0) { d += paso; }
    if ((c & 2) != 0) { d += paso >> 1; }
    if ((c & 1) != 0) { d += paso >> 2; }
    return ((c & 8) != 0) ? -d : d;
}

void cinta_codificar(const int16_t * const in, uint8_t * const bloque, int * const indice)
{
    int pred = in[0];
    int idx  = acotar(*indice, 0, 88);

    bloque[0] = (uint8_t)pred;
    bloque[1] = (uint8_t)((unsigned)pred >> 8);
    bloque[2] = (uint8_t)idx;
    bloque[3] = 0U;
    for (uint32_t i = 1U; i < CINTA_MPB; i++) {
        const int paso = PASOS[idx];
        int       dif  = (int)in[i] - pred;
        int       c    = 0;

        if (dif < 0) {
            c   = 8;
            dif = -dif;
        }
        if (dif >= paso)        { c |= 4; dif -= paso; }
        if (dif >= (paso >> 1)) { c |= 2; dif -= paso >> 1; }
        if (dif >= (paso >> 2)) { c |= 1; }
        pred = acotar(pred + delta(c, paso), -32768, 32767);
        idx  = acotar(idx + SALTO[c & 7], 0, 88);
        const uint32_t k = 4U + ((i - 1U) >> 1);
        if (((i - 1U) & 1U) == 0U) {
            bloque[k] = (uint8_t)c;                       /* el nibble bajo va primero */
        } else {
            bloque[k] |= (uint8_t)(c << 4);
        }
    }
    *indice = idx;
}

void cinta_decodificar(const uint8_t * const bloque, int16_t * const out)
{
    int pred = (int16_t)((uint16_t)bloque[0] | ((uint16_t)bloque[1] << 8));
    int idx  = acotar((int)bloque[2], 0, 88);

    out[0] = (int16_t)pred;
    for (uint32_t i = 1U; i < CINTA_MPB; i++) {
        const uint32_t k = 4U + ((i - 1U) >> 1);
        const int      c = (((i - 1U) & 1U) == 0U) ? (bloque[k] & 0x0F) : (bloque[k] >> 4);

        pred   = acotar(pred + delta(c, PASOS[idx]), -32768, 32767);
        idx    = acotar(idx + SALTO[c & 7], 0, 88);
        out[i] = (int16_t)pred;
    }
}

/* ---- Escribir ---- */

static void le16(uint8_t * const p, const uint32_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
static void le32(uint8_t * const p, const uint32_t v) { le16(p, v); le16(&p[2], v >> 16); }

static bool cabecera(cinta_w_t * const w)
{
    uint8_t        h[CINTA_CAB];
    const uint32_t datos = w->bloques * CINTA_BPCM;

    memcpy(&h[0], "RIFF", 4);        le32(&h[4], (CINTA_CAB - 8U) + datos);
    memcpy(&h[8], "WAVEfmt ", 8);    le32(&h[16], 16U);
    le16(&h[20], 1U);                le16(&h[22], 1U);                         /* PCM, mono */
    le32(&h[24], CINTA_HZ);          le32(&h[28], CINTA_BPS);
    le16(&h[32], 2U);                le16(&h[34], 16U);
    memcpy(&h[36], "JUNK", 4);       le32(&h[40], 8U);  memset(&h[44], 0, 8);  /* relleno: la cabecera mide lo de siempre */
    memcpy(&h[52], "data", 4);       le32(&h[56], datos);
    if (fseek(w->f, 0L, SEEK_SET) != 0) {
        return false;
    }
    const bool ok = fwrite(h, 1U, sizeof h, w->f) == sizeof h;
    return (fseek(w->f, 0L, SEEK_END) == 0) && ok;
}

bool cinta_w_abrir(cinta_w_t * const w, const char * const ruta)
{
    memset(w, 0, sizeof *w);
    w->f = fopen(ruta, "w+b");
    if (w->f == NULL) {
        return false;
    }
    (void)setvbuf(w->f, NULL, _IOFBF, 8192U);
    return cinta_w_sellar(w);
}

static bool bloque_fuera(cinta_w_t * const w)
{
    w->n_pend = 0U;
    if (fwrite(w->pend, 1U, CINTA_BPCM, w->f) != CINTA_BPCM) {   /* el P4 y el Mac son little-endian, como el WAV */
        return false;
    }
    w->bloques++;
    return true;
}

bool cinta_w_bloque(cinta_w_t * const w, const uint8_t * const bloque)
{
    if ((w->f == NULL) || (w->n_pend != 0U)) {
        return false;
    }
    cinta_decodificar(bloque, w->pend);
    if (!bloque_fuera(w)) {
        return false;
    }
    w->muestras += CINTA_MPB;
    return true;
}

bool cinta_w_escribir(cinta_w_t * const w, const int16_t * x, uint32_t n)
{
    if (w->f == NULL) {
        return false;
    }
    while (n > 0U) {
        uint32_t k = CINTA_MPB - w->n_pend;
        if (k > n) {
            k = n;
        }
        memcpy(&w->pend[w->n_pend], x, k * sizeof(int16_t));
        w->n_pend   += k;
        w->muestras += k;
        x += k;
        n -= k;
        if ((w->n_pend == CINTA_MPB) && !bloque_fuera(w)) {
            return false;
        }
    }
    return true;
}

bool cinta_w_sellar(cinta_w_t * const w)
{
    if (w->f == NULL) {
        return false;
    }
    bool ok = cabecera(w);
    ok = (fflush(w->f) == 0) && ok;
    ok = (fsync(fileno(w->f)) == 0) && ok;
    return ok;
}

bool cinta_w_recortar(cinta_w_t * const w, const uint32_t muestras)
{
    const uint32_t b = (muestras + CINTA_MPB - 1U) / CINTA_MPB;

    if ((w->f == NULL) || (muestras >= w->muestras) || (b > w->bloques)) {   /* nada que tirar, o cae en el bloque a medias */
        return false;
    }
    if ((fflush(w->f) != 0) || (ftruncate(fileno(w->f), (off_t)(CINTA_CAB + (b * CINTA_BPCM))) != 0)) {
        return false;
    }
    w->bloques  = b;
    w->muestras = muestras;
    w->n_pend   = 0U;
    return fseek(w->f, 0L, SEEK_END) == 0;
}

bool cinta_w_cerrar(cinta_w_t * const w)
{
    if (w->f == NULL) {
        return false;
    }
    bool ok = true;
    if (w->n_pend > 0U) {
        const int16_t ult = w->pend[w->n_pend - 1U];
        for (uint32_t i = w->n_pend; i < CINTA_MPB; i++) {
            w->pend[i] = ult;
        }
        ok = bloque_fuera(w);
    }
    ok = cinta_w_sellar(w) && ok;
    ok = (fclose(w->f) == 0) && ok;
    w->f = NULL;
    return ok;
}

/* ---- Leer ---- */

bool cinta_r_abrir(cinta_r_t * const r, const char * const ruta)
{
    struct stat st;
    uint8_t     h[CINTA_CAB];

    r->bloques = 0U;
    r->pcm     = false;
    r->f = fopen(ruta, "rb");
    if (r->f == NULL) {
        return false;
    }
    if ((fread(h, 1U, sizeof h, r->f) != sizeof h) || (memcmp(&h[0], "RIFF", 4) != 0) || (memcmp(&h[52], "data", 4) != 0) ||
        ((h[20] != 0x11U) && (h[20] != 1U)) || (fstat(fileno(r->f), &st) != 0)) {
        (void)fclose(r->f);
        r->f = NULL;
        return false;
    }
    r->pcm     = h[20] == 1U;
    r->bloques = (uint32_t)((st.st_size - (long)CINTA_CAB) / (long)(r->pcm ? CINTA_BPCM : CINTA_BLOQUE));
    return true;
}

uint32_t cinta_r_bloque(cinta_r_t * const r, const uint32_t i, int16_t * const out)
{
    uint8_t        b[CINTA_BLOQUE];
    const uint32_t tam = r->pcm ? CINTA_BPCM : CINTA_BLOQUE;

    if ((r->f == NULL) || (i >= r->bloques) || (fseek(r->f, (long)(CINTA_CAB + (i * tam)), SEEK_SET) != 0)) {
        return 0U;
    }
    if (r->pcm) {
        return (fread(out, 1U, CINTA_BPCM, r->f) == CINTA_BPCM) ? CINTA_MPB : 0U;
    }
    if (fread(b, 1U, sizeof b, r->f) != sizeof b) {
        return 0U;
    }
    cinta_decodificar(b, out);
    return CINTA_MPB;
}

void cinta_r_cerrar(cinta_r_t * const r)
{
    if (r->f != NULL) {
        (void)fclose(r->f);
        r->f = NULL;
    }
}

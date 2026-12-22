/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef CINTA_H_
#define CINTA_H_
/*
 * Un tramo de audio en la SD: WAV PCM de 16 bits, 16 kHz mono, sin comprimir (115 MB por hora). Hasta el 22-12-2026 era IMA
 * ADPCM de 4 bits (29 MB por hora): su ruido quedaba a solo 9 dB de las consonantes y ningún filtro lo quitaba. Los ficheros
 * viejos se siguen leyendo (lo dice su cabecera). En los dos se va por bloques de 1017 muestras (63,6 ms): 2034 bytes en PCM,
 * 512 en ADPCM. El flujo del Mac llega en PCM o en ADPCM (mx.h) y se guarda en PCM.
 * Se puede leer desde cualquiera (saltar a una marca) y un fichero cortado vale hasta
 * su último bloque entero. cinta_w_sellar deja la cabecera al día y todo en la tarjeta (fflush + fsync).
 * C puro con stdio: se prueba en el Mac (test/test_cinta.c).
 */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

#define CINTA_HZ      16000U
#define CINTA_BLOQUE  512U     /* un bloque ADPCM: ficheros viejos y flujo del Mac */
#define CINTA_MPB     1017U    /* muestras por bloque: 1 en la cabecera + (512 - 4) * 2 */
#define CINTA_CAB     60U      /* RIFF + fmt (20) + fact + data */
#define CINTA_BPCM    (CINTA_MPB * 2U)   /* un bloque en PCM: lo que se escribe */
#define CINTA_BPS     (CINTA_HZ * 2U)    /* bytes por segundo: 32000 */

typedef struct {
    FILE *   f;
    uint32_t bloques;            /* escritos */
    uint32_t muestras;           /* recibidas (las del bloque a medias incluidas) */
    int16_t  pend[CINTA_MPB];
    uint32_t n_pend;
} cinta_w_t;

bool cinta_w_abrir(cinta_w_t * w, const char * ruta);
bool cinta_w_escribir(cinta_w_t * w, const int16_t * x, uint32_t n);
/* Un bloque ADPCM (el flujo del Mac): se descomprime y se guarda. Solo entre bloques: sin muestras a medias. */
bool cinta_w_bloque(cinta_w_t * w, const uint8_t * bloque);
bool cinta_w_sellar(cinta_w_t * w);
bool cinta_w_recortar(cinta_w_t * w, uint32_t muestras);   /* antes de cerrar: tira lo que pase de ahí (al bloque, 64 ms) */
bool cinta_w_cerrar(cinta_w_t * w);   /* completa el último bloque repitiendo la última muestra */

typedef struct {
    FILE *   f;
    uint32_t bloques;
    bool     pcm;                /* sin comprimir; si no, el ADPCM de antes */
} cinta_r_t;

bool     cinta_r_abrir(cinta_r_t * r, const char * ruta);   /* cuenta los bloques por el tamaño del fichero: vale para uno cortado */
uint32_t cinta_r_bloque(cinta_r_t * r, uint32_t i, int16_t * out);   /* CINTA_MPB muestras, o 0 */
void     cinta_r_cerrar(cinta_r_t * r);

/* El códec, bloque a bloque. */
void cinta_codificar(const int16_t * in, uint8_t * bloque, int * indice);
void cinta_decodificar(const uint8_t * bloque, int16_t * out);

static inline uint32_t cinta_ms(const uint32_t muestras) { return (uint32_t)(((uint64_t)muestras * 1000ULL) / CINTA_HZ); }

#endif

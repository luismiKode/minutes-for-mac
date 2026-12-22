/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef COSE_H_
#define COSE_H_
/*
 * Una grabación con dos fuentes: el micro del Kode y el audio del Mac (mx.h). Sale un solo hilo de muestras a 16 kHz, sin huecos
 * ni repeticiones en la costura y con un fundido de 40 ms.
 *
 * El micro no se cierra mientras se graba del Mac: sigue llenando un anillo de RAM (8 s) que no se escribe ni se oye. Es la red:
 * si el Mac desaparece se retoma desde el instante exacto en que se cortó, aunque se tarde un segundo en darse cuenta.
 *
 * Cada fuente dice «con esta tanda van n muestras» y a qué hora llegó. La llegada menos temprana de los últimos segundos fija
 * cuándo empezó su cuenta (el retraso de una tarea ocupada solo suma), y con eso se pasa del reloj de una al de la otra.
 * C puro: se prueba en el Mac (test/test_cose.c).
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define COSE_HZ       16000U
#define COSE_ANILLO   131072U   /* 8,2 s por fuente: potencia de dos */
#define COSE_FUNDIDO  640U      /* 40 ms */
#define COSE_FIRMES   4096U     /* audio del Mac que tiene que haber llegado antes de cambiar: 256 ms */
#define COSE_VENTANA  2000000   /* us: lo que dura cada tanda del reloj */

typedef struct {
    int16_t * d;
    uint64_t  n;                /* muestras metidas desde el principio */
    int64_t   min_a, min_b, t_vent;
    bool      hay;
} cose_pista_t;

typedef enum { COSE_MIC = 0, COSE_A_MAC, COSE_MAC, COSE_A_MIC } cose_estado_t;

typedef struct {
    cose_pista_t  mic, mac;
    cose_estado_t est;
    uint64_t      r_mic, r_mac;     /* lo siguiente que toca sacar */
    int64_t       retraso;          /* us: lo que tarda el Mac en mandar lo que oye */
    int64_t       t_espera;
    unsigned      cambios;
} cose_t;

void   cose_iniciar(cose_t * c, int16_t * anillo_mic, int16_t * anillo_mac);
void   cose_mic(cose_t * c, const int16_t * x, size_t n, int64_t t_us);
void   cose_mac_abrir(cose_t * c, int64_t retraso_us);
size_t cose_mac_cabe(const cose_t * c);
void   cose_mac(cose_t * c, const int16_t * x, size_t n, int64_t t_us);
void   cose_mac_fuera(cose_t * c, int64_t t_us);          /* se acabó el Mac: a seguir con el micro */
size_t cose_sacar(cose_t * c, int16_t * out, size_t cap, int64_t t_us);
bool   cose_del_mac(const cose_t * c);                    /* lo que sale ahora es del Mac */

#endif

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
 * Con auriculares el Mac no abre ningún micro (cose_voz): a lo que manda se le suma el del Kode del mismo instante, nivelado.
 * Lleva su propio puntero, seguido: un desajuste pequeño se corrige estirando como mucho una muestra por trozo, y solo si pasa de
 * 30 ms se salta, con fundido. Si al micro le falta esa muestra se le espera, hasta medio segundo; luego sigue el Mac solo.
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
#define COSE_SALTO    480       /* 30 ms: un desajuste mayor del micro no se estira, se salta */
#define COSE_HOLGURA  4         /* lo que tiembla la cuenta: no se persigue */
#define COSE_BLOQUE   256U      /* el nivelado de la voz mira de 16 en 16 ms, como el de la app del Mac */
#define COSE_TECHO    30000.0F  /* la suma no pasa de aquí; la app del Mac ya manda por debajo */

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
    /* la voz del micro sumada al Mac */
    bool          voz;              /* se pide */
    bool          voz_viva;         /* r_voz vale */
    bool          voz_usada;        /* ha llegado a sumarse alguna vez en esta grabación */
    bool          plano;            /* solo pruebas: sin nivelado ni limitador */
    bool          falta;            /* se está esperando al micro desde t_falta */
    int64_t       t_falta;
    uint64_t      r_voz, r_viejo;   /* lo siguiente del micro que se suma, y de dónde venía antes de un salto */
    uint32_t      cruce;            /* muestras que quedan de fundir el salto */
    float         entra;            /* 0..1: cuánto de la voz está en la mezcla */
    float         techo;            /* la ganancia del limitador */
    float         n_voz, n_fondo, n_db, n_gan, n_inc, n_suma;   /* el nivelado (Nivelado, en Mezcla.swift) */
    uint32_t      n_veces, n_cuenta;
} cose_t;

void   cose_iniciar(cose_t * c, int16_t * anillo_mic, int16_t * anillo_mac);
void   cose_mic(cose_t * c, const int16_t * x, size_t n, int64_t t_us);
void   cose_mac_abrir(cose_t * c, int64_t retraso_us);
size_t cose_mac_cabe(const cose_t * c);
void   cose_mac(cose_t * c, const int16_t * x, size_t n, int64_t t_us);
void   cose_mac_fuera(cose_t * c, int64_t t_us);          /* se acabó el Mac: a seguir con el micro */
void   cose_voz(cose_t * c, bool si);                     /* sumar el micro al Mac; entra y sale con 40 ms de fundido */
size_t cose_sacar(cose_t * c, int16_t * out, size_t cap, int64_t t_us);
bool   cose_del_mac(const cose_t * c);                    /* lo que sale ahora es del Mac */

#endif

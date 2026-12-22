/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef MX_H_
#define MX_H_
/*
 * «Minutes online»: el audio llega del Mac por el cable, ya mezclado (sistema + micro) y codificado en los mismos bloques
 * IMA ADPCM de 512 bytes que escribe la app. El ayudante del Mac (tools/mac/) habla por la consola de la app con tres
 * funciones propias:
 *
 *   function name="mx_start" arg="1"          pide empezar; >ok si la app puede (en el inicio, con tarjeta y sin grabar)
 *   function name="mx" arg="<ss><base64>"     128 bytes del flujo; ss = número de línea en hex (00..ff, da la vuelta)
 *   function name="mx_stop"                   fin del flujo: se cierra la cinta
 *
 * `mx` contesta >err en cuanto la app ya no graba del Mac (Stop en el Kode, tarjeta llena): así sabe el ayudante que tiene
 * que callar. Si el flujo se corta sin `mx_stop` (cable fuera, Mac dormido), el grabador cierra la cinta sola a los
 * MX_CORTE_MS. Una línea perdida se rellena con ceros para que los bloques no se descoloquen.
 *
 * Las funciones corren en la tarea de la consola: solo dejan bytes en un anillo y banderas; el grabador (grab.c) los saca.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define MX_LINEA      128U     /* bytes del flujo por línea de consola */
#define MX_CORTE_MS   3000U    /* sin datos tanto tiempo: el flujo se ha cortado */
#define MX_ARRANQUE_MS 8000U   /* lo que se espera al primer bloque tras mx_start */

void     mx_iniciar(void);              /* registra las funciones; tras kode_init() */
bool     mx_pide_empezar(void);         /* el Mac ha pedido empezar (se consume al leerlo) */
void     mx_abrir(void);                /* el grabador empieza a aceptar el flujo: anillo vacío */
void     mx_cerrar(void);               /* deja de aceptarlo */
size_t   mx_hay(void);                  /* bytes en el anillo */
bool     mx_sacar(uint8_t * out, size_t n);   /* exactamente n, o nada */
bool     mx_fin(void);                  /* llegó mx_stop */
uint32_t mx_huecos(void);               /* líneas perdidas (rellenas con ceros) */
uint32_t mx_desbordes(void);            /* líneas tiradas porque el anillo estaba lleno */
uint32_t mx_bytes(void);                /* recibidos en esta sesión */

/* Para la prueba de host: lo que hace `mx` con su argumento. */
int mx_b64(const char * txt, uint8_t * out, size_t cap);
int mx_linea(const char * arg);

#endif

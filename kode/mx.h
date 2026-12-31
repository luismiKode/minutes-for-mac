/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef MX_H_
#define MX_H_
/*
 * El audio del Mac: «Minutes for Mac» (tools/mac/) manda por el cable lo que suena en el Mac más su micrófono, ya mezclado.
 *
 * Quién decide la fuente: se decide AL EMPEZAR. Si al pulsar el botón azul la app del Mac está ahí, el Kode la llama y la
 * grabación sale del Mac; si no contesta en MX_LLAMADA_MS, se queda en el micro. Una grabación que ya va con el micro no cambia
 * sola al enchufar (quizá es para cargarlo): solo si lo piden en el Mac («switch»). Si el Mac desaparece, la grabación sigue con
 * el micro, sin corte (cose.h), y no vuelve sola.
 *
 * Consola, del Mac al Kode (funciones de la app):
 *   function name="mx_here" arg="2"          la app del Mac está escuchando; contesta con una línea `#mx rec`
 *   function name="mx_pcm" arg="<modo>"      manda audio. start: empezar a grabar; call: contesta a la llamada; switch: cambiar la
 *                                            grabación en curso. >err code=5 si ahora no se puede; msg=name si no existe (0.0.1)
 *   function name="mx_stop"                  parar la grabación, venga de donde venga
 *   function name="mx_start" arg="1" y       lo de Minutes 0.0.1: bloques IMA ADPCM de 512 bytes, en líneas de 128 en base64 con
 *   function name="mx" arg="<ss><base64>"    su número en hex (00..ff). Se sigue aceptando
 *
 * Del Kode al Mac, líneas sueltas:
 *   #mx hello 2                    Minutes se acaba de abrir
 *   #mx can voice                  en respuesta a mx_here, antes de «rec»: sabe sumar su micro (tramas 4 y 5)
 *   #mx call                       han pulsado el botón azul y se quiere el audio del Mac
 *   #mx rec <idle|mic|mac> <ms>    qué se está haciendo
 *   #mx ready win=6144             ya se leen tramas
 *   #mx ack <n>                    tramas ya en el anillo; el Mac no lleva más de `win` bytes por delante: nada se tira
 *   #mx end <motivo>               ya no se quiere más audio: stop, card, full, done, cut, busy, timeout
 *
 * El audio va en PCM de 16 bits, 32 KB/s. Por líneas no cabe con holgura (cada byte es un evento y un eco de la consola), así que
 * va en binario, con el modo crudo con el que kodeOS recibe firmware (khal_console_raw_begin); mientras dura no hay consola:
 *   A5 5A tipo seq lon(2) datos crc(2)     CRC-16/CCITT de tipo a datos. tipo 1: audio s16le, hasta 1024 bytes. tipo 2: parar la
 *                                          grabación. tipo 3: el Mac se va (se duerme, se cierra); la grabación sigue sin él.
 *                                          tipo 4: el Mac no abre ningún micro, suma el tuyo. tipo 5: deja de sumarlo. Los dos sin
 *                                          datos; valen también antes del primer audio, se repiten y no cuentan en los ack
 *
 * Todo esto corre en la tarea de la consola o en la lectora: solo dejan bytes en un anillo y banderas; grab.c los saca.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define MX_LINEA      128U     /* bytes del flujo por línea de consola */
#define MX_ANILLO     262144U  /* 8 s de PCM, 32 s de ADPCM: potencia de dos */
#define MX_TRAMA      1024U    /* audio por trama, como mucho */
#define MX_VENTANA    6144U    /* lo que el Mac puede llevar sin confirmar: cabe en los 8192 del driver USB */
#define MX_CORTE_MS   1500U    /* sin datos tanto tiempo: el Mac se ha ido, sigue el micro */
#define MX_LLAMADA_MS 3000U    /* lo que se espera al Mac al empezar */
#define MX_TARDE_MS   10000U   /* si el Mac se presenta con la grabación recién empezada (se acaba de enchufar), se le llama igual */
#define MX_RETRASO_US 100000   /* lo que tarda la app del Mac en mandar lo que oye (su colchón) */

void     mx_iniciar(void);              /* registra las funciones; tras kode_init() */
bool     mx_pide_empezar(void);         /* el Mac ha pedido empezar (se consume al leerlo) */
void     mx_abrir(void);                /* el grabador empieza a aceptar el flujo: anillo vacío */
void     mx_cerrar(const char * motivo);   /* deja de aceptarlo; el motivo (una palabra) es para el Mac */
void     mx_despedir(void);             /* el fichero ya está cerrado: se le dice el motivo al Mac */
bool     mx_crudo(void);                /* la sesión abierta es PCM (si no, bloques ADPCM) */
size_t   mx_hay(void);                  /* bytes en el anillo */
bool     mx_sacar(uint8_t * out, size_t n);   /* exactamente n, o nada */
bool     mx_fin(void);                  /* han pedido parar desde el Mac */
bool     mx_se_va(void);                /* el Mac avisa de que se va: seguir con el micro */
bool     mx_abierto(void);              /* se está aceptando audio del Mac */
bool     mx_presente(void);             /* la app del Mac ha dicho que está */
bool     mx_voz(void);                  /* el Mac pide que a su audio se le sume el micro del Kode */
uint32_t mx_saludos(void);   /* cuántas veces se ha presentado la app del Mac */

typedef enum { MX_LIBRE = 0, MX_LLAMA, MX_MIC, MX_MAC } mx_fase_t;
void     mx_fase(mx_fase_t f, uint32_t ms);   /* lo que hace el grabador: decide qué modos de mx_pcm valen, y se lo cuenta al Mac */
void     mx_ms(uint32_t ms);              /* cuánto va grabado, para quien pregunte */
void     mx_aqui(void);                   /* lo que contesta `mx_here` */
void     mx_llamar(void);
void     mx_sesion_nueva(void);         /* olvida un «parar» viejo */
uint32_t mx_huecos(void);               /* líneas perdidas (rellenas con ceros) */
uint32_t mx_desbordes(void);            /* líneas tiradas porque el anillo estaba lleno */
uint32_t mx_bytes(void);                /* recibidos en esta sesión */

/* Para la prueba de host: lo que hace `mx` con su argumento. */
int mx_b64(const char * txt, uint8_t * out, size_t cap);
int mx_linea(const char * arg);

/* El modo crudo, sin hardware: lo mueve la tarea lectora de la consola (y la prueba de host). */
void mx_raw_armar(bool empezar, uint32_t ahora);   /* empezar: con la primera trama se pide grabar */
bool mx_raw_cabe(void);                                             /* false: el anillo está lleno, no leer más del cable */
bool mx_raw_paso(const uint8_t * d, size_t n, uint32_t ahora);      /* false: se acabó, volver a la consola de líneas */
uint16_t mx_crc(const uint8_t * d, size_t n);
extern void (*mx_decir)(const char * linea);                        /* cómo se contesta al Mac */

#endif

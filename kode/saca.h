/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef SACA_H_
#define SACA_H_
/*
 * Sacar las grabaciones por el cable con Minutes abierta. El Mac pide y el Kode da un trozo corto cada vez: si alguien pulsa
 * grabar, si se quita el cable o si el Mac se va, no queda nada a medias aquí. Solo LEE la tarjeta.
 *
 * Del Mac al Kode (funciones de la app; >err code=5 si ahora no se puede: grabando, sonando, sin tarjeta u ocupado):
 *   mx_list                          las grabaciones que hay
 *   mx_get  "<fichero> <desde>"      hasta SACA_TROZO bytes del fichero, desde ese byte
 *   mx_name "<id> <nombre>"          ponerle nombre, solo si no tiene
 *
 * Del Kode al Mac, líneas sueltas:
 *   #mx f <fichero> <bytes>          una por fichero, y al final  #mx fend <cuántos>
 *   #mx d <desde> <crc> <base64>     SACA_LINEA bytes; `desde` y el CRC-16 de esos bytes, en hex. Al final  #mx dend <siguiente>
 *   #mx named <id> <ok|has|fail>     escrito en la tarjeta; ya tenía nombre; no se ha podido
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define SACA_TROZO 65536U
#define SACA_LINEA 768U

void saca_iniciar(void);
bool saca_pedir_lista(void);                  /* false: hay otra cosa en marcha o no es el momento */
bool saca_pedir_trozo(const char * arg);
bool saca_pedir_nombre(const char * arg);
bool saca_nombre(char * id, size_t cap_id, char * nombre, size_t cap_nombre);   /* lo pendiente, sin quitarlo; lo mira la interfaz */
void saca_nombre_visto(void);
void saca_nombrada(const char * id, const char * como);   /* desde la tarea del disco, con la ficha ya escrita */
bool saca_paso(void);                         /* hace lo pedido; false si no había nada */

extern bool (*saca_puede)(void);              /* ¿es buen momento? (ni grabando ni sonando) */

#endif

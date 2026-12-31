/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef META_H_
#define META_H_
/*
 * La ficha de una grabación: sd/minutes/<id>.json, al lado de sus <id>-01.wav, <id>-02.wav...
 * La escribe el grabador (cada ~10 s y al cerrar) y la biblioteca (título). Formato pensado para un paso posterior
 * («summarise with Claude»): duración, tramos con su inicio y marcas en ms de audio desde el principio.
 * Solo desde tareas (stdio sobre la SD), nunca desde un AO.
 */
#include <stdbool.h>
#include <stdint.h>

#ifndef META_DIR
/* Las builds de pruebas (ACTA_PRUEBAS, la de capturas lo es) graban, listan, reproducen y borran en OTRA carpeta: lo
 * que se inyecta en una prueba no puede tocar las grabaciones de verdad. */
#ifdef ACTA_PRUEBAS
#define META_DIR        "/sdcard/minutes_test"
#else
#define META_DIR        "/sdcard/minutes"
#endif
#endif
#define META_ID_MAX     24U     /* «20261221-1530», «20261221-1530_2», «REC-0001» */
#define META_TITULO_MAX 32U     /* bytes con el cero: 31 caracteres ASCII */
#define META_SEG_MAX    72U     /* 12 h en tramos de 10 min */
#define META_MARCAS_MAX 200U
#define META_PICOS      96U     /* el resumen de la forma de onda: picos 0..100 repartidos por toda la grabación */
#define META_FUENTES_MAX 16U    /* cambios entre el micro y el Mac que se apuntan */
#define META_HZ         16000U

typedef struct {
    char     id[META_ID_MAX];
    char     titulo[META_TITULO_MAX];
    char     fuente[8];      /* "mic" (el micro del Kode) o "mac" (todo o parte vino del Mac) */
    uint8_t  n_fuentes;      /* cambios de fuente: 0 en las de solo micro */
    struct { uint32_t ms; bool mac; } fuentes[META_FUENTES_MAX];
    bool     voz_kode;                  /* en algún momento se sumó el micro del Kode al audio del Mac */
    bool     con_fecha;                 /* había reloj al empezar */
    uint16_t anio;
    uint8_t  mes, dia, hora, min, seg;
    int64_t  unix_ini;                  /* -1 sin reloj */
    uint32_t dur_ms;
    uint32_t seg_cfg_ms;                /* lo que dura un tramo lleno */
    uint16_t n_seg;
    uint32_t seg_ms[META_SEG_MAX];
    uint16_t n_marcas;
    uint32_t marcas_ms[META_MARCAS_MAX];
    uint8_t  n_picos;        /* 0 (grabación antigua) o META_PICOS */
    uint8_t  picos[META_PICOS];
    bool     cerrada;                   /* false: la grabación sigue o se cortó (batería, reset) */
    /* diagnóstico del grabador */
    uint32_t d_heap_min, d_desborda, d_cortes, d_pico;
    int32_t  d_deriva_ms;
} meta_t;

void meta_ruta_json(char * out, uint32_t cap, const char * id);
void meta_ruta_wav(char * out, uint32_t cap, const char * id, unsigned seg);   /* seg desde 1 */
bool meta_escribir(const meta_t * m);            /* a .tmp, fsync y renombrar */
bool meta_leer(const char * id, meta_t * m);
/* Rellena dur_ms/seg_ms de una ficha sin cerrar con lo que de verdad hay en los WAV (tamaño de fichero). */
void meta_reparar(meta_t * m);

#endif

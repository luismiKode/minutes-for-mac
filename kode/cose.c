/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "cose.h"

#include <string.h>

#define MASC (COSE_ANILLO - 1U)
#define ESPERA_MIC_US 500000   /* si el micro no da lo que falta para el fundido, se sigue sin él */

static int64_t us(const uint64_t n) { return (int64_t)((n * 125ULL) / 2ULL); }   /* 62,5 us por muestra */

void cose_iniciar(cose_t * const c, int16_t * const anillo_mic, int16_t * const anillo_mac)
{
    memset(c, 0, sizeof *c);
    c->mic.d = anillo_mic;
    c->mac.d = anillo_mac;
}

static void meter(cose_pista_t * const p, const int16_t * const x, const size_t n, const int64_t t)
{
    for (size_t i = 0U; i < n; i++) {
        p->d[(p->n + i) & MASC] = x[i];
    }
    p->n += n;
    const int64_t o = t - us(p->n);      /* a qué hora empezó la cuenta, según esta llegada */
    if (!p->hay) {
        p->min_a = o; p->min_b = o; p->t_vent = t; p->hay = true;
    } else if ((t - p->t_vent) > COSE_VENTANA) {
        p->min_a = p->min_b; p->min_b = o; p->t_vent = t;
    } else if (o < p->min_b) {
        p->min_b = o;
    } else {
        /* esta llegó tarde: no dice nada nuevo */
    }
}

static int64_t origen(const cose_pista_t * const p) { return (p->min_a < p->min_b) ? p->min_a : p->min_b; }

void cose_mic(cose_t * const c, const int16_t * const x, const size_t n, const int64_t t) { meter(&c->mic, x, n, t); }

void cose_mac_abrir(cose_t * const c, const int64_t retraso_us)
{
    if (c->est != COSE_MIC) {
        return;
    }
    c->mac.n   = 0U;
    c->mac.hay = false;
    c->r_mac   = 0U;
    c->retraso = retraso_us;
    c->est     = COSE_A_MAC;
}

size_t cose_mac_cabe(const cose_t * const c)
{
    const uint64_t hay = c->mac.n - c->r_mac;
    return (hay >= COSE_ANILLO) ? 0U : (size_t)(COSE_ANILLO - hay);
}

void cose_mac(cose_t * const c, const int16_t * const x, const size_t n, const int64_t t)
{
    if ((c->est == COSE_A_MAC) || (c->est == COSE_MAC)) {
        meter(&c->mac, x, n, t);
    }
}

/* Cuánto va el Mac por delante del micro en la cuenta: mac = mic + salto, en el mismo instante. */
static int64_t salto(const cose_t * const c)
{
    const int64_t d = (origen(&c->mic) - origen(&c->mac)) + c->retraso;
    return (d >= 0) ? ((d * 2 + 62) / 125) : -((-d * 2 + 62) / 125);
}

void cose_mac_fuera(cose_t * const c, const int64_t t)
{
    if (c->est == COSE_A_MAC) {
        c->est = COSE_MIC;               /* no llegó a entrar: el micro sigue donde iba */
    } else if (c->est == COSE_MAC) {
        c->est      = COSE_A_MIC;
        c->t_espera = t;
    } else {
        /* ya estaba fuera */
    }
}

static size_t copiar(const cose_pista_t * const p, uint64_t * const r, int16_t * const out, size_t n, const uint64_t hasta)
{
    if (*r >= hasta) {
        return 0U;
    }
    if (n > (size_t)(hasta - *r)) { n = (size_t)(hasta - *r); }
    for (size_t i = 0U; i < n; i++) {
        out[i] = p->d[(*r + i) & MASC];
    }
    *r += n;
    return n;
}

/* COSE_FUNDIDO muestras: de `a` a `b` a potencia constante no hace falta, son 40 ms de dos copias parecidas. b NULL = a silencio */
static void fundir(const cose_pista_t * const a, uint64_t ra, const cose_pista_t * const b, uint64_t rb, int16_t * const out)
{
    for (uint32_t i = 0U; i < COSE_FUNDIDO; i++) {
        const int32_t k = (int32_t)i;
        const int32_t vb = (b != NULL) ? b->d[(rb + i) & MASC] : 0;
        out[i] = (int16_t)((((int32_t)a->d[(ra + i) & MASC] * ((int32_t)COSE_FUNDIDO - k)) + (vb * k)) / (int32_t)COSE_FUNDIDO);
    }
}

size_t cose_sacar(cose_t * const c, int16_t * const out, const size_t cap, const int64_t t)
{
    if (cap < COSE_FUNDIDO) {
        return 0U;
    }
    if ((c->mic.n - c->r_mic) > COSE_ANILLO) {        /* nadie sacó en 8 s: lo pisado no vuelve */
        c->r_mic = c->mic.n - COSE_ANILLO;
    }
    if (c->est == COSE_A_MAC) {
        if ((c->mac.n < COSE_FIRMES) || !c->mic.hay) {
            return copiar(&c->mic, &c->r_mic, out, cap, c->mic.n);
        }
        const int64_t m = (int64_t)c->r_mic + salto(c);   /* la muestra del Mac de este mismo instante */
        if (m < 0) {                                      /* el Mac empezó después: el micro, justo hasta ahí */
            const uint64_t tope = c->r_mic + (uint64_t)(-m);
            return copiar(&c->mic, &c->r_mic, out, cap, (tope < c->mic.n) ? tope : c->mic.n);
        }
        if (((uint64_t)m + COSE_FUNDIDO > c->mac.n) || (c->r_mic + COSE_FUNDIDO > c->mic.n)) {
            return 0U;                                    /* el Mac va unas décimas por detrás: se le espera, el micro queda en su anillo */
        }
        fundir(&c->mic, c->r_mic, &c->mac, (uint64_t)m, out);
        c->r_mic += COSE_FUNDIDO;
        c->r_mac  = (uint64_t)m + COSE_FUNDIDO;
        c->est    = COSE_MAC;
        c->cambios++;
        return COSE_FUNDIDO;
    }
    if ((c->est == COSE_MAC) || (c->est == COSE_A_MIC)) {
        const uint64_t tope = (c->mac.n > COSE_FUNDIDO) ? (c->mac.n - COSE_FUNDIDO) : 0U;   /* la cola se guarda para el fundido */
        const size_t   k    = copiar(&c->mac, &c->r_mac, out, cap, tope);
        if ((k > 0U) || (c->est == COSE_MAC)) {
            const int64_t j = (int64_t)c->r_mac - salto(c);   /* el micro acompaña, por si acaso */
            if (j > (int64_t)c->r_mic) { c->r_mic = (uint64_t)j; }
            return k;
        }
        int64_t j = (int64_t)c->r_mac - salto(c);
        if (j < 0) { j = 0; }
        if ((c->mic.n - (uint64_t)((j < (int64_t)c->mic.n) ? j : (int64_t)c->mic.n)) > COSE_ANILLO) { j = (int64_t)(c->mic.n - COSE_ANILLO); }
        const bool llega = ((uint64_t)j + COSE_FUNDIDO) <= c->mic.n;
        if (!llega && ((t - c->t_espera) < ESPERA_MIC_US)) {
            return 0U;
        }
        const uint64_t quedan = c->mac.n - c->r_mac;
        if (quedan < COSE_FUNDIDO) {                       /* un flujo de nada */
            c->est   = COSE_MIC;
            c->r_mic = (uint64_t)j;
            return copiar(&c->mac, &c->r_mac, out, cap, c->mac.n);
        }
        fundir(&c->mac, c->r_mac, llega ? &c->mic : NULL, (uint64_t)j, out);
        c->r_mac += COSE_FUNDIDO;
        c->r_mic  = llega ? ((uint64_t)j + COSE_FUNDIDO) : c->mic.n;
        c->est    = COSE_MIC;
        c->cambios++;
        return COSE_FUNDIDO;
    }
    return copiar(&c->mic, &c->r_mic, out, cap, c->mic.n);
}

bool cose_del_mac(const cose_t * const c) { return (c->est == COSE_MAC) || (c->est == COSE_A_MIC); }

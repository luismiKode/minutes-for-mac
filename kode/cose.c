/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "cose.h"

#include <math.h>
#include <string.h>

#define MASC (COSE_ANILLO - 1U)
#define ESPERA_MIC_US 500000   /* si el micro no da lo que falta para el fundido, se sigue sin él */

static int64_t us(const uint64_t n) { return (int64_t)((n * 125ULL) / 2ULL); }   /* 62,5 us por muestra */

void cose_iniciar(cose_t * const c, int16_t * const anillo_mic, int16_t * const anillo_mac)
{
    memset(c, 0, sizeof *c);
    c->mic.d   = anillo_mic;
    c->mac.d   = anillo_mac;
    c->techo   = 1.0F;
    c->n_gan   = 1.0F;
    c->n_voz   = -23.0F;
    c->n_fondo = -70.0F;
}

/* Si el Mac ya se ha ido, la cola sale como venía: el micro toma el relevo desde donde va la voz. */
void cose_voz(cose_t * const c, const bool si)
{
    if (c->est != COSE_A_MIC) {
        c->voz = si;
    }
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
    c->voz_viva = false;
    c->falta    = false;
    c->entra    = 0.0F;
    c->techo    = 1.0F;
    c->cruce    = 0U;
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

/* COSE_FUNDIDO muestras entre lo que ya hay en `out` y la pista `p` desde `r`: con `entra`, de `out` a `p`; sin él, de `p` a `out`.
 * A potencia constante no hace falta: son 40 ms de dos copias parecidas. p NULL = silencio */
static void fundir(int16_t * const out, const cose_pista_t * const p, const uint64_t r, const bool entra)
{
    for (uint32_t i = 0U; i < COSE_FUNDIDO; i++) {
        const int32_t k  = (int32_t)i;
        const int32_t v  = (p != NULL) ? p->d[(r + i) & MASC] : 0;
        const int32_t de = entra ? (int32_t)out[i] : v;
        const int32_t a  = entra ? v : (int32_t)out[i];
        out[i] = (int16_t)(((de * ((int32_t)COSE_FUNDIDO - k)) + (a * k)) / (int32_t)COSE_FUNDIDO);
    }
}

/* ---- La voz del micro ---- */

/* Cada 16 ms de micro: la ganancia que lo lleva hacia -23 dBFS, despacio, aprendiendo solo cuando hay voz. */
static void nivelar(cose_t * const c)
{
    const float l = 10.0F * log10f((c->n_suma / (float)COSE_BLOQUE) + 1e-10F);

    c->n_fondo = (l < c->n_fondo) ? (c->n_fondo + ((l - c->n_fondo) * 0.3F)) : (c->n_fondo + 0.02F);
    if ((l > -52.0F) && (l > (c->n_fondo + 10.0F))) {
        if (l > (c->n_voz - 18.0F)) {
            c->n_veces++;
            c->n_voz += (l - c->n_voz) * ((c->n_veces < 60U) ? 0.12F : 0.015F);
        } else {
            c->n_voz -= 0.03F;   /* alguien que habla mucho más bajo: se le acaba oyendo */
        }
    }
    const float quiere = fmaxf(-12.0F, fminf(18.0F, -23.0F - c->n_voz));
    c->n_db += fmaxf(-0.10F, fminf(0.05F, quiere - c->n_db));   /* 6 dB/s al bajar, 3 al subir */
    c->n_inc    = (powf(10.0F, c->n_db / 20.0F) - c->n_gan) / (float)COSE_BLOQUE;
    c->n_suma   = 0.0F;
    c->n_cuenta = 0U;
}

/* El limitador: nada bajo el techo; si la suma lo pasa, baja al momento y vuelve en una décima. Sin voz (`pisa` false) solo suelta. */
static int16_t limitar(cose_t * const c, const float x, const bool pisa)
{
    const float a = fabsf(x);

    c->techo += (1.0F - c->techo) * 0.0006F;
    if (pisa && ((a * c->techo) > COSE_TECHO)) {
        c->techo = COSE_TECHO / a;
    } else if (c->techo > 0.999F) {
        c->techo = 1.0F;
    } else {
        /* soltando */
    }
    const float y = x * c->techo;
    return (int16_t)lrintf((y > 32767.0F) ? 32767.0F : ((y < -32768.0F) ? -32768.0F : y));
}

/* Suma a `out` (n muestras del Mac) el micro desde r_voz, gastando n + s de él (s: -1, 0 o 1, repartido con interpolación). */
static void sumar(cose_t * const c, int16_t * const out, const size_t n, const int s)
{
    const uint32_t paso = (uint32_t)((int)n + s);

    for (size_t i = 0U; i < n; i++) {
        const uint32_t q  = (uint32_t)i * paso;
        const uint64_t p  = c->r_voz + ((s == 0) ? (uint32_t)i : (q / (uint32_t)n));
        const float    fr = (s == 0) ? 0.0F : ((float)(q % (uint32_t)n) / (float)n);
        float          v  = 0.0F;

        if (p < c->mic.n) {
            v = (float)c->mic.d[p & MASC];
            if ((fr > 0.0F) && ((p + 1U) < c->mic.n)) {
                v += ((float)c->mic.d[(p + 1U) & MASC] - v) * fr;
            }
            c->voz_usada = true;
        }
        if (c->cruce > 0U) {   /* tras un salto: de donde venía a donde va */
            const float k = (float)c->cruce / (float)COSE_FUNDIDO;
            v += ((float)c->mic.d[c->r_viejo & MASC] - v) * k;
            c->r_viejo++;
            c->cruce--;
        }
        c->entra = c->voz ? fminf(1.0F, c->entra + (1.0F / (float)COSE_FUNDIDO)) : fmaxf(0.0F, c->entra - (1.0F / (float)COSE_FUNDIDO));
        float x = v;
        if (!c->plano) {
            const float u = v / 32768.0F;
            c->n_suma += u * u;
            c->n_gan  += c->n_inc;
            x = v * c->n_gan;
            if (++c->n_cuenta >= COSE_BLOQUE) {
                nivelar(c);
            }
        }
        const float y = (float)out[i] + (x * c->entra);
        if (c->plano) {
            out[i] = (int16_t)lrintf(fmaxf(-32768.0F, fminf(32767.0F, y)));
        } else if ((c->entra > 0.0F) || (c->techo < 1.0F)) {
            out[i] = limitar(c, y, c->entra > 0.0F);
        } else {
            /* ya sin voz: el Mac, tal cual */
        }
    }
    c->r_voz += paso;
}

/* Lo que toca del Mac, hasta `tope`, con la voz si se pide. Sin voz pasa intacto. 0 también si se está esperando al micro. */
static size_t del_mac(cose_t * const c, int16_t * const out, const size_t cap, const uint64_t tope, const int64_t t)
{
    if (c->r_mac >= tope) {
        return 0U;
    }
    size_t n = ((tope - c->r_mac) < cap) ? (size_t)(tope - c->r_mac) : cap;

    if (!c->voz && (c->entra <= 0.0F)) {
        c->voz_viva = false;
        c->falta    = false;
        n = copiar(&c->mac, &c->r_mac, out, n, tope);
        for (size_t i = 0U; (i < n) && (c->techo < 1.0F); i++) {   /* el limitador acaba de soltar */
            out[i] = limitar(c, (float)out[i], false);
        }
        return n;
    }
    int64_t obj = (int64_t)c->r_mac - salto(c);      /* la muestra del micro de este mismo instante */
    if (obj < 0) { obj = 0; }
    if (!c->voz_viva) {
        c->voz_viva = true;
        c->r_voz    = (uint64_t)obj;
        c->entra    = 0.0F;
        c->cruce    = 0U;
    }
    const int64_t mal = obj - (int64_t)c->r_voz;
    int           s   = 0;
    if ((mal > COSE_SALTO) || (mal < -COSE_SALTO)) {
        c->r_viejo = c->r_voz;
        c->cruce   = ((c->r_voz + COSE_FUNDIDO) <= c->mic.n) ? COSE_FUNDIDO : 0U;
        c->r_voz   = (uint64_t)obj;
    } else if ((mal > COSE_HOLGURA) || (mal < -COSE_HOLGURA)) {
        s = (mal > 0) ? 1 : -1;
    } else {
        /* en su sitio */
    }
    if ((c->mic.n > COSE_ANILLO) && (c->r_voz < (c->mic.n - COSE_ANILLO))) {   /* pisado en el anillo: no vuelve */
        c->r_voz = c->mic.n - COSE_ANILLO;
        c->cruce = 0U;
    }
    size_t hay = (c->mic.n > c->r_voz) ? (size_t)(c->mic.n - c->r_voz) : 0U;
    if ((s > 0) && (hay > 0U)) { hay--; }            /* estirando hace falta una más */
    if (n > hay) { n = hay; }
    if (n < 64U) { s = 0; }                          /* en un trozo de nada, una muestra sería mucho estirar */
    if (n == 0U) {
        if (!c->falta) {
            c->falta   = true;
            c->t_falta = t;
        }
        if ((t - c->t_falta) < ESPERA_MIC_US) {
            return 0U;                               /* el micro llega a tandas: se le espera, sin meter ceros */
        }
        c->voz_viva = false;                         /* no hay micro: el Mac solo; cuando vuelva, entra con fundido */
        c->entra    = 0.0F;
        c->techo    = 1.0F;
        return copiar(&c->mac, &c->r_mac, out, cap, tope);
    }
    c->falta = false;
    n = copiar(&c->mac, &c->r_mac, out, n, tope);
    sumar(c, out, n, s);
    return n;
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
        for (uint32_t i = 0U; i < COSE_FUNDIDO; i++) {
            out[i] = c->mac.d[((uint64_t)m + i) & MASC];
        }
        if (c->voz) {                                     /* el mismo micro, que pasa de ir solo a ir sumado */
            c->voz_viva = true;
            c->r_voz    = c->r_mic;
            c->entra    = 1.0F;
            sumar(c, out, COSE_FUNDIDO, 0);
        }
        fundir(out, &c->mic, c->r_mic, false);
        c->r_mic += COSE_FUNDIDO;
        c->r_mac  = (uint64_t)m + COSE_FUNDIDO;
        c->est    = COSE_MAC;
        c->cambios++;
        return COSE_FUNDIDO;
    }
    if ((c->est == COSE_MAC) || (c->est == COSE_A_MIC)) {
        const uint64_t tope = (c->mac.n > COSE_FUNDIDO) ? (c->mac.n - COSE_FUNDIDO) : 0U;   /* la cola se guarda para el fundido */
        const size_t   k    = del_mac(c, out, cap, tope, t);
        if ((k > 0U) || (c->est == COSE_MAC) || (c->r_mac < tope)) {
            const int64_t j = c->voz_viva ? (int64_t)c->r_voz : ((int64_t)c->r_mac - salto(c));   /* el micro acompaña, por si acaso */
            if (j > (int64_t)c->r_mic) { c->r_mic = (uint64_t)j; }
            return k;
        }
        /* con la voz puesta, el micro sigue justo donde va ella: ni se repite ni se pierde */
        int64_t j = c->voz_viva ? (int64_t)c->r_voz : ((int64_t)c->r_mac - salto(c));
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
        for (uint32_t i = 0U; i < COSE_FUNDIDO; i++) {
            out[i] = c->mac.d[(c->r_mac + i) & MASC];
        }
        if (c->voz_viva) {
            c->r_voz = (uint64_t)j;
            sumar(c, out, COSE_FUNDIDO, 0);
            c->voz_viva = false;
        }
        fundir(out, llega ? &c->mic : NULL, (uint64_t)j, true);
        c->r_mac += COSE_FUNDIDO;
        c->r_mic  = llega ? ((uint64_t)j + COSE_FUNDIDO) : c->mic.n;
        c->est    = COSE_MIC;
        c->cambios++;
        return COSE_FUNDIDO;
    }
    return copiar(&c->mic, &c->r_mic, out, cap, c->mic.n);
}

bool cose_del_mac(const cose_t * const c) { return (c->est == COSE_MAC) || (c->est == COSE_A_MIC); }

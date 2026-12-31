/* SPDX-License-Identifier: GPL-3.0-or-later */
/* mx.c tal cual, con lo que en el Kode hacen sus funciones de consola a un paso de la prueba. */
#include "mx.c"
#ifndef VIEJO
#ifdef SINVOZ
void prueba_aqui(void) { atomic_store(&l_aqui, true); decir_fase(); }   /* el mx.c de antes de «can voice» */
#else
void prueba_aqui(void) { mx_aqui(); }
#endif
#endif
void prueba_fin(void) { atomic_store(&l_fin, true); }

/* SPDX-License-Identifier: GPL-3.0-or-later */
/* mx.c tal cual, con lo que en el Kode hacen sus funciones de consola a un paso de la prueba. */
#include "mx.c"
#ifndef VIEJO
void prueba_aqui(void) { atomic_store(&l_aqui, true); decir_fase(); }
#endif
void prueba_fin(void) { atomic_store(&l_fin, true); }

/*
 * gbshim.h - Lo que la "mini Game Boy" (gbshim.c) le pide a la plataforma.
 * Lo implementa gbshim_raylib.c (ventana y teclado) o un archivo de pruebas.
 */
#ifndef GBSHIM_H
#define GBSHIM_H

#include <stdint.h>

#define GB_W 160
#define GB_H 144

void    plat_init(void);                    /* abre la ventana (se llama una sola vez) */
void    plat_present(const uint8_t *rgba);  /* muestra un cuadro: GB_W x GB_H x 4 bytes */
uint8_t plat_joypad(void);                  /* botones con los valores J_* de gb.h */
int     plat_should_quit(void);             /* 1 = cerraron la ventana */
void    plat_shutdown(void);

#endif

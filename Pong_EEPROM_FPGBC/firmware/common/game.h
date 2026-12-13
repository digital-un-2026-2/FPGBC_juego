#ifndef GAME_H
#define GAME_H

#include "eeprom_storage.h"

void game_init(void);    /* carga tiles, perfil EEPROM, dibuja el fondo, deja todo listo */
void game_update(void);  /* un cuadro de logica (se llama 60 veces por segundo) */
const eeprom_profile_t *game_get_profile(void); /* consulta perfil cargado en RAM */

#endif

/* Sustituto de <generated/mem.h> (lo genera LiteX al sintetizar el SoC).
 * Solo define la base de la EEPROM para que game.c compile con perfiles y Top 3.
 * En el PC nadie lee esta direccion: el acceso I2C lo simula consola_falsa.c. */
#ifndef GENERATED_MEM_H_PRUEBAS
#define GENERATED_MEM_H_PRUEBAS
#define EEPROM_I2C_BASE 0x80450000L
#endif

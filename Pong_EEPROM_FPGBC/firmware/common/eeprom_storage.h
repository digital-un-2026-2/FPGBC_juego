/*
 * eeprom_storage.h - Driver bare-metal I2C ST24C04 y capa de persistencia
 *                    para FPGBC Pong Dual (FemtoRV32 RV32I).
 *
 * Mapa EEPROM ST24C04 (512 bytes = 2 bloques x 256 bytes):
 *   Bloque 0:
 *     0x000 .. 0x05F (96 B) : Perfiles Slot A (4 usuarios independientes + active_user + seq + crc16)
 *     0x060 .. 0x0BF (96 B) : Perfiles Slot B (respaldo doble slot para tolerancia a corte)
 *     0x0C0 .. 0x0FF        : Reservado
 *   Bloque 1:
 *     0x100 .. 0x13F (64 B) : Tabla Top 3 (magic, version, count, 3 entradas, crc16)
 *     0x140 .. 0x1FF        : Reservado
 */
#ifndef EEPROM_STORAGE_H
#define EEPROM_STORAGE_H

#include <stdint.h>

/* Dimensiones y limites */
#define EEPROM_TOTAL_SIZE        512u
#define EEPROM_NAME_MAX_LEN      12u
#define EEPROM_MAX_USERS         4u
#define EEPROM_TOP3_MAX_ENTRIES  3u

/* Direcciones base en ST24C04 */
#define EEPROM_ADDR_SLOT_A       0x000u
#define EEPROM_ADDR_SLOT_B       0x060u
#define EEPROM_ADDR_TOP3         0x100u

/* Codigos de estado / error */
typedef enum {
    EEPROM_OK          = 0,
    EEPROM_ERR_NACK    = -1,
    EEPROM_ERR_TIMEOUT = -2,
    EEPROM_ERR_ADDR    = -3,
    EEPROM_ERR_CORRUPT = -4,
    EEPROM_ERR_UNAVAIL = -5
} eeprom_status_t;

/* Registro individual de cada usuario */
typedef struct {
    char     name[EEPROM_NAME_MAX_LEN + 1u]; /* Hasta 12 chars ASCII + NUL */
    uint32_t wins;                           /* Contador independiente de victorias */
} eeprom_user_t;

/* Estado completo de perfiles en RAM (mantiene name/wins del usuario activo) */
typedef struct {
    eeprom_user_t users[EEPROM_MAX_USERS];
    char          name[EEPROM_NAME_MAX_LEN + 1u]; /* Copia del usuario activo */
    uint32_t      wins;                           /* Victorias del usuario activo */
    uint16_t      seq;                            /* Contador generacional interno (A/B) */
    uint8_t       user_count;                     /* Cantidad de usuarios guardados (1..4) */
    uint8_t       active_user;                    /* 0..user_count-1: usuario seleccionado */
    uint8_t       active_slot;                    /* 0 = Slot A, 1 = Slot B */
    uint8_t       valid;                          /* 1 = cargado/valido, 0 = defaults en RAM */
    uint8_t       hw_ok;                          /* 1 = ultima operacion EEPROM OK */
} eeprom_profile_t;

/* Entrada individual del Top 3 */
typedef struct {
    char     name[EEPROM_NAME_MAX_LEN + 1u];
    uint16_t score;
    uint8_t  valid;
} eeprom_top3_entry_t;

/* Tabla Top 3 completa en RAM */
typedef struct {
    eeprom_top3_entry_t entries[EEPROM_TOP3_MAX_ENTRIES];
    uint8_t             count;
    uint8_t             valid;
} eeprom_top3_t;

/* --------------------------------------------------------------------------
 * Capa baja I2C (ST24C04 @ 0x0045_0000)
 * -------------------------------------------------------------------------- */
eeprom_status_t eeprom_hw_present(void);
eeprom_status_t eeprom_read_byte(uint16_t addr, uint8_t *out_val);
eeprom_status_t eeprom_write_byte(uint16_t addr, uint8_t val);
eeprom_status_t eeprom_read_buf(uint16_t addr, uint8_t *buf, uint16_t len);
eeprom_status_t eeprom_write_buf(uint16_t addr, const uint8_t *buf, uint16_t len);

/* --------------------------------------------------------------------------
 * Capa de perfiles multi-usuario (doble slot A/B con CRC-16)
 * -------------------------------------------------------------------------- */
void            eeprom_profile_defaults(eeprom_profile_t *prof);
eeprom_status_t eeprom_profile_load(eeprom_profile_t *prof);
eeprom_status_t eeprom_profile_save(eeprom_profile_t *prof);
eeprom_status_t eeprom_profile_select_user(eeprom_profile_t *prof, uint8_t idx);
eeprom_status_t eeprom_profile_add_user(eeprom_profile_t *prof, const char *name);
eeprom_status_t eeprom_profile_set_name(eeprom_profile_t *prof, const char *new_name);
eeprom_status_t eeprom_profile_record_win_for(eeprom_profile_t *prof, uint8_t user_idx);
eeprom_status_t eeprom_profile_record_win(eeprom_profile_t *prof);

/* --------------------------------------------------------------------------
 * Capa Top 3 (almacenada en Bloque 1: 0x100..0x13F)
 * -------------------------------------------------------------------------- */
void            eeprom_top3_defaults(eeprom_top3_t *tbl);
eeprom_status_t eeprom_top3_load(eeprom_top3_t *tbl);
eeprom_status_t eeprom_top3_save(const eeprom_top3_t *tbl);
eeprom_status_t eeprom_top3_try_insert(eeprom_top3_t *tbl, const char *name, uint16_t score, uint8_t *inserted);

#endif

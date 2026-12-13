/*
 * eeprom_storage.c - Driver bare-metal ST24C04 + persistencia multi-usuario/Top 3
 *
 * Disenado para RV32I bare-metal (sin malloc, sin printf, sin mul/div):
 *   - Timeouts por software acotados en todas las esperas I2C.
 *   - Tolerancia a fallos: si no hay EEPROM conectada o responde NACK/corrupta,
 *     inicializa valores por defecto en RAM y devuelve error sin bloquear el juego.
 *   - Doble slot A/B en Bloque 0 (0x000 y 0x060, 96 B c/u) con 4 usuarios
 *     independientes (cada uno con su propio contador de victorias), usuario
 *     activo persistente, contador generacional seq y CRC-16 CCITT.
 *   - Comparacion previa al escribir bytes (skip-if-unchanged).
 *   - Tabla Top 3 en Bloque 1 (0x100..0x13F) con insercion ordenada y CRC-16.
 */
#include "eeprom_storage.h"
#include "soc_regs.h"
#include "player_cfg.h"

/* Versiones y firmas de formato */
#define PROFILE_FORMAT_VER  3u
#define TOP3_FORMAT_VER     1u

#define PROFILE_RAW_SIZE    96u
#define TOP3_RAW_SIZE       64u

/* Timeout por software para espera de I2C_ST_BUSY (~30 ms holgado @ 40 MHz) */
#define I2C_SW_WAIT_LIMIT   250000u

/* --------------------------------------------------------------------------
 * Utilidades bare-metal sin libc ni mul/div
 * -------------------------------------------------------------------------- */
static uint16_t crc16_ccitt(const uint8_t *data, uint16_t len)
{
    uint16_t crc = 0xFFFFu;
    uint16_t i;
    uint8_t  b;

    for (i = 0u; i < len; i++) {
        crc ^= (uint16_t)((uint16_t)data[i] << 8);
        for (b = 0u; b < 8u; b++) {
            if (crc & 0x8000u)
                crc = (uint16_t)((crc << 1) ^ 0x1021u);
            else
                crc = (uint16_t)(crc << 1);
        }
    }
    return crc;
}

static void copy_name_safe(char *dst, const char *src)
{
    uint8_t i = 0u;
    if (src) {
        while (i < EEPROM_NAME_MAX_LEN && src[i] != '\0') {
            char c = src[i];
            if (c < 0x20 || c > 0x7E) c = ' ';
            dst[i] = c;
            i++;
        }
    }
    while (i <= EEPROM_NAME_MAX_LEN) {
        dst[i] = '\0';
        i++;
    }
}

static uint8_t names_equal(const char *a, const char *b)
{
    uint8_t i;
    for (i = 0u; i < EEPROM_NAME_MAX_LEN; i++) {
        if (a[i] != b[i]) return 0u;
        if (a[i] == '\0') return 1u;
    }
    return 1u;
}

static uint16_t rd_u16_le(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static void wr_u16_le(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static uint32_t rd_u32_le(const uint8_t *p)
{
    return ((uint32_t)p[0])       |
           ((uint32_t)p[1] << 8)  |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static void wr_u32_le(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static void sync_active_view(eeprom_profile_t *prof)
{
    uint8_t cnt = prof->user_count;
    uint8_t idx;
    if (cnt < 1u || cnt > EEPROM_MAX_USERS) cnt = 1u;
    prof->user_count = cnt;
    idx = (prof->active_user < cnt) ? prof->active_user : 0u;
    prof->active_user = idx;
    copy_name_safe(prof->name, prof->users[idx].name);
    prof->wins = prof->users[idx].wins;
}

/* --------------------------------------------------------------------------
 * Capa baja I2C
 * -------------------------------------------------------------------------- */
static eeprom_status_t i2c_wait_idle(uint32_t *out_st)
{
    uint32_t lim = I2C_SW_WAIT_LIMIT;
    uint32_t st;

    do {
        st = I2C_STATUS;
        if ((st & I2C_ST_BUSY) == 0u) {
            if (out_st) *out_st = st;
            if (st & I2C_ST_TIMEOUT_ERR) return EEPROM_ERR_TIMEOUT;
            if (st & I2C_ST_ACK_ERR)     return EEPROM_ERR_NACK;
            return EEPROM_OK;
        }
    } while (--lim > 0u);

    if (out_st) *out_st = st;
    return EEPROM_ERR_TIMEOUT;
}

eeprom_status_t eeprom_hw_present(void)
{
    uint32_t st = 0u;
    if (I2C_ID != I2C_ID_EXPECTED) return EEPROM_ERR_UNAVAIL;
    I2C_CTRL = I2C_CTRL_CLEAR_ERR;
    I2C_ADDR = 0u;
    I2C_CTRL = I2C_CMD_ACK_POLL;
    return i2c_wait_idle(&st);
}

eeprom_status_t eeprom_read_byte(uint16_t addr, uint8_t *out_val)
{
    uint32_t st = 0u;
    eeprom_status_t rc;

    if (!out_val || addr >= EEPROM_TOTAL_SIZE) return EEPROM_ERR_ADDR;
    if (I2C_ID != I2C_ID_EXPECTED) return EEPROM_ERR_UNAVAIL;

    I2C_ADDR = (uint32_t)(addr & 0x1FFu);
    I2C_CTRL = I2C_CMD_READ_BYTE;
    rc = i2c_wait_idle(&st);
    if (rc != EEPROM_OK) {
        I2C_CTRL = I2C_CTRL_CLEAR_ERR;
        return rc;
    }
    *out_val = (uint8_t)(I2C_RDATA & 0xFFu);
    return EEPROM_OK;
}

eeprom_status_t eeprom_write_byte(uint16_t addr, uint8_t val)
{
    uint32_t st = 0u;
    uint8_t  cur = 0u;
    eeprom_status_t rc;

    if (addr >= EEPROM_TOTAL_SIZE) return EEPROM_ERR_ADDR;
    if (I2C_ID != I2C_ID_EXPECTED) return EEPROM_ERR_UNAVAIL;

    /* Evitar escritura redundante si el byte en EEPROM ya coincide */
    rc = eeprom_read_byte(addr, &cur);
    if (rc == EEPROM_OK && cur == val) {
        return EEPROM_OK;
    }

    I2C_ADDR  = (uint32_t)(addr & 0x1FFu);
    I2C_WDATA = (uint32_t)val;
    I2C_CTRL  = I2C_CMD_WRITE_BYTE;
    rc = i2c_wait_idle(&st);
    if (rc != EEPROM_OK) {
        I2C_CTRL = I2C_CTRL_CLEAR_ERR;
    }
    return rc;
}

eeprom_status_t eeprom_read_buf(uint16_t addr, uint8_t *buf, uint16_t len)
{
    uint16_t i;
    uint32_t st = 0u;
    eeprom_status_t rc;

    if (!buf || len == 0u || (uint32_t)addr + (uint32_t)len > EEPROM_TOTAL_SIZE)
        return EEPROM_ERR_ADDR;
    if (I2C_ID != I2C_ID_EXPECTED) return EEPROM_ERR_UNAVAIL;

    if (len == 1u) {
        return eeprom_read_byte(addr, &buf[0]);
    }

    I2C_ADDR = (uint32_t)(addr & 0x1FFu);
    I2C_CTRL = I2C_CMD_SEQ_READ_START;
    rc = i2c_wait_idle(&st);
    if (rc != EEPROM_OK) {
        I2C_CTRL = I2C_CTRL_CLEAR_ERR;
        return rc;
    }
    buf[0] = (uint8_t)(I2C_RDATA & 0xFFu);

    for (i = 1u; i < len; i++) {
        I2C_CTRL = (i + 1u == len) ? I2C_CMD_SEQ_READ_LAST : I2C_CMD_SEQ_READ_NEXT;
        rc = i2c_wait_idle(&st);
        if (rc != EEPROM_OK) {
            if (st & I2C_ST_BUS_HELD) {
                I2C_CTRL = I2C_CMD_ABORT_STOP;
                (void)i2c_wait_idle(&st);
            }
            I2C_CTRL = I2C_CTRL_CLEAR_ERR;
            return rc;
        }
        buf[i] = (uint8_t)(I2C_RDATA & 0xFFu);
    }
    return EEPROM_OK;
}

eeprom_status_t eeprom_write_buf(uint16_t addr, const uint8_t *buf, uint16_t len)
{
    uint16_t i;
    eeprom_status_t rc;

    if (!buf || len == 0u || (uint32_t)addr + (uint32_t)len > EEPROM_TOTAL_SIZE)
        return EEPROM_ERR_ADDR;

    for (i = 0u; i < len; i++) {
        rc = eeprom_write_byte((uint16_t)(addr + i), buf[i]);
        if (rc != EEPROM_OK) return rc;
    }
    return EEPROM_OK;
}

/* --------------------------------------------------------------------------
 * Serializacion y validacion de Perfiles Multi-Usuario (96 bytes por slot)
 *
 * Offset  Tam  Campo
 *  0..3    4   magic       = 'P','O','N','G'
 *  4       1   version     = 2
 *  5       1   flags       (bit 0 = valido)
 *  6       1   active_user (0..3)
 *  7       1   reservado   (0)
 *  8..9    2   seq         (uint16_t LE, generacion monotonica)
 * 10..89  80   4 usuarios x 20 bytes:
 *                +0..+11 : name[12] (ASCII, pad con 0)
 *                +12..+15: wins (uint32_t LE)
 *                +16..+19: reservado (0)
 * 90..93   4   reservado   (0)
 * 94..95   2   crc16       (CCITT sobre bytes 0..93)
 * -------------------------------------------------------------------------- */
static void profile_pack(const eeprom_profile_t *prof, uint16_t seq, uint8_t raw[PROFILE_RAW_SIZE])
{
    uint8_t  i, u;
    uint16_t crc;

    for (i = 0u; i < PROFILE_RAW_SIZE; i++) raw[i] = 0u;
    raw[0] = (uint8_t)'P';
    raw[1] = (uint8_t)'O';
    raw[2] = (uint8_t)'N';
    raw[3] = (uint8_t)'G';
    raw[4] = PROFILE_FORMAT_VER;
    raw[5] = 0x01u;
    raw[6] = (prof->active_user < EEPROM_MAX_USERS) ? prof->active_user : 0u;
    raw[7] = (prof->user_count >= 1u && prof->user_count <= EEPROM_MAX_USERS) ? prof->user_count : 1u;
    wr_u16_le(&raw[8], seq);

    for (u = 0u; u < EEPROM_MAX_USERS; u++) {
        uint8_t base = (uint8_t)(10u + (uint8_t)(u << 4) + (uint8_t)(u << 2)); /* 10 + u*20 */
        for (i = 0u; i < EEPROM_NAME_MAX_LEN; i++) {
            raw[base + i] = (uint8_t)prof->users[u].name[i];
        }
        wr_u32_le(&raw[base + 12u], prof->users[u].wins);
    }

    crc = crc16_ccitt(raw, 94u);
    wr_u16_le(&raw[94], crc);
}

static uint8_t profile_unpack_valid(const uint8_t raw[PROFILE_RAW_SIZE], eeprom_profile_t *out)
{
    uint16_t calc_crc, stored_crc;
    uint8_t  i, u;

    if (raw[0] != (uint8_t)'P' || raw[1] != (uint8_t)'O' ||
        raw[2] != (uint8_t)'N' || raw[3] != (uint8_t)'G')
        return 0u;
    if (raw[4] != PROFILE_FORMAT_VER) return 0u;
    if ((raw[5] & 0x01u) == 0u)       return 0u;
    if (raw[7] < 1u || raw[7] > EEPROM_MAX_USERS) return 0u;
    if (raw[6] >= raw[7])             return 0u;

    calc_crc   = crc16_ccitt(raw, 94u);
    stored_crc = rd_u16_le(&raw[94]);
    if (calc_crc != stored_crc) return 0u;

    for (u = 0u; u < EEPROM_MAX_USERS; u++) {
        uint8_t base = (uint8_t)(10u + (uint8_t)(u << 4) + (uint8_t)(u << 2));
        for (i = 0u; i < EEPROM_NAME_MAX_LEN; i++) {
            out->users[u].name[i] = (char)raw[base + i];
        }
        out->users[u].name[EEPROM_NAME_MAX_LEN] = '\0';
        out->users[u].wins = rd_u32_le(&raw[base + 12u]);
    }
    out->active_user = raw[6];
    out->user_count  = raw[7];
    out->seq         = rd_u16_le(&raw[8]);
    out->valid       = 1u;
    sync_active_view(out);
    return 1u;
}

static uint8_t seq_is_newer(uint16_t a, uint16_t b)
{
    return (uint8_t)((uint16_t)(a - b) > 0u && (uint16_t)(a - b) < 0x8000u);
}

void eeprom_profile_defaults(eeprom_profile_t *prof)
{
    uint8_t u;
    if (!prof) return;
    for (u = 0u; u < EEPROM_MAX_USERS; u++) {
        copy_name_safe(prof->users[u].name, "");
        prof->users[u].wins = 0u;
    }
    /* Unico usuario inicial fijo: DANIEL */
    copy_name_safe(prof->users[0].name, "DANIEL");
    prof->user_count  = 1u;
    prof->active_user = 0u;
    prof->seq         = 0u;
    prof->active_slot = 0u;
    prof->valid       = 0u;
    prof->hw_ok       = 0u;
    sync_active_view(prof);
}

eeprom_status_t eeprom_profile_load(eeprom_profile_t *prof)
{
    uint8_t raw_a[PROFILE_RAW_SIZE];
    uint8_t raw_b[PROFILE_RAW_SIZE];
    eeprom_profile_t pa, pb;
    uint8_t ok_a = 0u, ok_b = 0u;
    eeprom_status_t rc_a, rc_b;

    if (!prof) return EEPROM_ERR_ADDR;
    eeprom_profile_defaults(prof);

    rc_a = eeprom_read_buf(EEPROM_ADDR_SLOT_A, raw_a, PROFILE_RAW_SIZE);
    rc_b = eeprom_read_buf(EEPROM_ADDR_SLOT_B, raw_b, PROFILE_RAW_SIZE);

    if (rc_a != EEPROM_OK && rc_b != EEPROM_OK) {
        prof->hw_ok = 0u;
        return rc_a;
    }

    prof->hw_ok = 1u;
    if (rc_a == EEPROM_OK) ok_a = profile_unpack_valid(raw_a, &pa);
    if (rc_b == EEPROM_OK) ok_b = profile_unpack_valid(raw_b, &pb);

    if (ok_a && ok_b) {
        if (seq_is_newer(pb.seq, pa.seq)) {
            *prof = pb;
            prof->active_slot = 1u;
        } else {
            *prof = pa;
            prof->active_slot = 0u;
        }
        prof->hw_ok = 1u;
        return EEPROM_OK;
    } else if (ok_a) {
        *prof = pa;
        prof->active_slot = 0u;
        prof->hw_ok = 1u;
        return EEPROM_OK;
    } else if (ok_b) {
        *prof = pb;
        prof->active_slot = 1u;
        prof->hw_ok = 1u;
        return EEPROM_OK;
    }

    return EEPROM_ERR_CORRUPT;
}

eeprom_status_t eeprom_profile_save(eeprom_profile_t *prof)
{
    uint8_t  raw[PROFILE_RAW_SIZE];
    uint8_t  next_slot;
    uint16_t next_seq;
    uint16_t target_addr;
    eeprom_status_t rc;

    if (!prof) return EEPROM_ERR_ADDR;

    next_slot   = prof->valid ? (uint8_t)(prof->active_slot ^ 1u) : 0u;
    next_seq    = (uint16_t)(prof->seq + 1u);
    if (next_seq == 0u) next_seq = 1u;
    target_addr = (next_slot == 0u) ? EEPROM_ADDR_SLOT_A : EEPROM_ADDR_SLOT_B;

    profile_pack(prof, next_seq, raw);
    rc = eeprom_write_buf(target_addr, raw, PROFILE_RAW_SIZE);
    if (rc == EEPROM_OK) {
        prof->active_slot = next_slot;
        prof->seq         = next_seq;
        prof->valid       = 1u;
        prof->hw_ok       = 1u;
    } else {
        prof->hw_ok       = 0u;
    }
    return rc;
}

eeprom_status_t eeprom_profile_select_user(eeprom_profile_t *prof, uint8_t idx)
{
    if (!prof) return EEPROM_ERR_ADDR;
    if (idx >= prof->user_count) return EEPROM_ERR_ADDR;

    if (prof->valid && prof->active_user == idx) {
        sync_active_view(prof);
        return EEPROM_OK;
    }
    prof->active_user = idx;
    sync_active_view(prof);
    return eeprom_profile_save(prof);
}

eeprom_status_t eeprom_profile_add_user(eeprom_profile_t *prof, const char *name)
{
    char clean[EEPROM_NAME_MAX_LEN + 1u];
    uint8_t idx;
    if (!prof || !name || name[0] == '\0') return EEPROM_ERR_ADDR;
    if (prof->user_count >= EEPROM_MAX_USERS) return EEPROM_ERR_ADDR;

    copy_name_safe(clean, name);
    idx = prof->user_count;
    copy_name_safe(prof->users[idx].name, clean);
    prof->users[idx].wins = 0u;
    prof->user_count      = (uint8_t)(idx + 1u);
    prof->active_user     = idx;
    sync_active_view(prof);
    return eeprom_profile_save(prof);
}

eeprom_status_t eeprom_profile_set_name(eeprom_profile_t *prof, const char *new_name)
{
    char clean[EEPROM_NAME_MAX_LEN + 1u];
    uint8_t idx;
    if (!prof || !new_name) return EEPROM_ERR_ADDR;

    idx = (prof->active_user < EEPROM_MAX_USERS) ? prof->active_user : 0u;
    copy_name_safe(clean, new_name);
    if (prof->valid && names_equal(prof->users[idx].name, clean)) {
        sync_active_view(prof);
        return EEPROM_OK;
    }
    copy_name_safe(prof->users[idx].name, clean);
    sync_active_view(prof);
    return eeprom_profile_save(prof);
}

eeprom_status_t eeprom_profile_record_win_for(eeprom_profile_t *prof, uint8_t user_idx)
{
    if (!prof) return EEPROM_ERR_ADDR;
    if (user_idx >= prof->user_count) return EEPROM_ERR_ADDR;
    if (prof->users[user_idx].wins < 0xFFFFFFFFu) {
        prof->users[user_idx].wins++;
    }
    sync_active_view(prof);
    return eeprom_profile_save(prof);
}

eeprom_status_t eeprom_profile_record_win(eeprom_profile_t *prof)
{
    if (!prof) return EEPROM_ERR_ADDR;
    return eeprom_profile_record_win_for(prof, prof->active_user);
}

/* --------------------------------------------------------------------------
 * Serializacion y gestion de Tabla Top 3 (Bloque 1: 0x100..0x13F, 64 bytes)
 * -------------------------------------------------------------------------- */
void eeprom_top3_defaults(eeprom_top3_t *tbl)
{
    uint8_t i;
    if (!tbl) return;
    tbl->count = 0u;
    tbl->valid = 0u;
    for (i = 0u; i < EEPROM_TOP3_MAX_ENTRIES; i++) {
        copy_name_safe(tbl->entries[i].name, "");
        tbl->entries[i].score = 0u;
        tbl->entries[i].valid = 0u;
    }
}

eeprom_status_t eeprom_top3_load(eeprom_top3_t *tbl)
{
    uint8_t raw[TOP3_RAW_SIZE];
    uint16_t calc_crc, stored_crc;
    uint8_t i, j;
    eeprom_status_t rc;

    if (!tbl) return EEPROM_ERR_ADDR;
    eeprom_top3_defaults(tbl);

    rc = eeprom_read_buf(EEPROM_ADDR_TOP3, raw, TOP3_RAW_SIZE);
    if (rc != EEPROM_OK) return rc;

    if (raw[0] != (uint8_t)'T' || raw[1] != (uint8_t)'O' ||
        raw[2] != (uint8_t)'P' || raw[3] != (uint8_t)'3')
        return EEPROM_ERR_CORRUPT;
    if (raw[4] != TOP3_FORMAT_VER || raw[5] > EEPROM_TOP3_MAX_ENTRIES)
        return EEPROM_ERR_CORRUPT;

    calc_crc   = crc16_ccitt(raw, 62u);
    stored_crc = rd_u16_le(&raw[62]);
    if (calc_crc != stored_crc) return EEPROM_ERR_CORRUPT;

    tbl->count = raw[5];
    tbl->valid = 1u;
    for (i = 0u; i < EEPROM_TOP3_MAX_ENTRIES; i++) {
        uint8_t base = (uint8_t)(8u + (uint8_t)(i << 4));
        for (j = 0u; j < EEPROM_NAME_MAX_LEN; j++) {
            tbl->entries[i].name[j] = (char)raw[base + j];
        }
        tbl->entries[i].name[EEPROM_NAME_MAX_LEN] = '\0';
        tbl->entries[i].valid = raw[base + 12u] ? 1u : 0u;
        tbl->entries[i].score = rd_u16_le(&raw[base + 14u]);
    }
    return EEPROM_OK;
}

eeprom_status_t eeprom_top3_save(const eeprom_top3_t *tbl)
{
    uint8_t raw[TOP3_RAW_SIZE];
    uint8_t i, j;
    uint16_t crc;

    if (!tbl) return EEPROM_ERR_ADDR;

    for (i = 0u; i < TOP3_RAW_SIZE; i++) raw[i] = 0u;
    raw[0] = (uint8_t)'T';
    raw[1] = (uint8_t)'O';
    raw[2] = (uint8_t)'P';
    raw[3] = (uint8_t)'3';
    raw[4] = TOP3_FORMAT_VER;
    raw[5] = (tbl->count <= EEPROM_TOP3_MAX_ENTRIES) ? tbl->count : EEPROM_TOP3_MAX_ENTRIES;

    for (i = 0u; i < EEPROM_TOP3_MAX_ENTRIES; i++) {
        uint8_t base = (uint8_t)(8u + (uint8_t)(i << 4));
        for (j = 0u; j < EEPROM_NAME_MAX_LEN; j++) {
            raw[base + j] = (uint8_t)tbl->entries[i].name[j];
        }
        raw[base + 12u] = tbl->entries[i].valid ? 1u : 0u;
        wr_u16_le(&raw[base + 14u], tbl->entries[i].score);
    }

    crc = crc16_ccitt(raw, 62u);
    wr_u16_le(&raw[62], crc);

    return eeprom_write_buf(EEPROM_ADDR_TOP3, raw, TOP3_RAW_SIZE);
}

eeprom_status_t eeprom_top3_try_insert(eeprom_top3_t *tbl, const char *name, uint16_t score, uint8_t *inserted)
{
    uint8_t pos = EEPROM_TOP3_MAX_ENTRIES;
    uint8_t i;

    if (inserted) *inserted = 0u;
    if (!tbl || !name) return EEPROM_ERR_ADDR;

    for (i = 0u; i < EEPROM_TOP3_MAX_ENTRIES; i++) {
        if (!tbl->entries[i].valid || score > tbl->entries[i].score) {
            pos = i;
            break;
        }
    }

    if (pos >= EEPROM_TOP3_MAX_ENTRIES) {
        return EEPROM_OK;
    }

    for (i = EEPROM_TOP3_MAX_ENTRIES - 1u; i > pos; i--) {
        tbl->entries[i] = tbl->entries[i - 1u];
    }
    copy_name_safe(tbl->entries[pos].name, name);
    tbl->entries[pos].score = score;
    tbl->entries[pos].valid = 1u;
    if (tbl->count < EEPROM_TOP3_MAX_ENTRIES) {
        tbl->count++;
    }
    tbl->valid = 1u;

    if (inserted) *inserted = 1u;
    return eeprom_top3_save(tbl);
}

/*
 * fw_soc_eeprom_test.c - Firmware bare-metal RV32I para tb_soc_eeprom.v
 *
 * Verifica integracion real del periferico I2C (0x0045_0000) en pong_soc:
 *   1. Decodificacion de I2C_ID y lectura/escritura de CSRs.
 *   2. Escritura y lectura real en EEPROM ST24C04 bloque 0 (0x010) y bloque 1 (0x120).
 *   3. Verificacion de no colision con BRAM, UART, Botones, Timer y PPU.
 *   4. Reporte de fase 0xCAFE0001 en SYS_STATUS antes de probar bus_fault.
 *   5. Acceso intencional a direccion no asignada (0x0046_0000) -> debe activar bus_fault.
 *   6. Reporte final 0xCAFE0002 (PASS) en SYS_STATUS.
 */
#include <stdint.h>
#include "soc_regs.h"

#define UNMAPPED_TEST_REG (*(volatile uint32_t *)0x00460000u)

static void fail(uint32_t code)
{
    SYS_STATUS = 0xDEAD0000u | (code & 0xFFFFu);
    for (;;) { }
}

static uint32_t i2c_wait(void)
{
    uint32_t t = 200000u;
    uint32_t st;
    do {
        st = I2C_STATUS;
        if ((st & I2C_ST_BUSY) == 0u) return st;
    } while (--t > 0u);
    fail(0x0001u);
    return 0u;
}

static void eeprom_wr(uint16_t addr, uint8_t val)
{
    uint32_t st;
    I2C_ADDR  = (uint32_t)(addr & 0x1FFu);
    I2C_WDATA = (uint32_t)val;
    I2C_CTRL  = I2C_CMD_WRITE_BYTE;
    st = i2c_wait();
    if (st & (I2C_ST_ACK_ERR | I2C_ST_TIMEOUT_ERR)) fail(0x0010u);
}

static uint8_t eeprom_rd(uint16_t addr)
{
    uint32_t st;
    I2C_ADDR = (uint32_t)(addr & 0x1FFu);
    I2C_CTRL = I2C_CMD_READ_BYTE;
    st = i2c_wait();
    if (st & (I2C_ST_ACK_ERR | I2C_ST_TIMEOUT_ERR)) fail(0x0011u);
    return (uint8_t)(I2C_RDATA & 0xFFu);
}

int main(void)
{
    volatile uint32_t scratch;
    uint32_t c0, c1;
    uint8_t b0, b1, virgin;

    /* 1. Verificar ID y escritura/lectura de CSRs de I2C (0x0045_0000) */
    if (I2C_ID != I2C_ID_EXPECTED) fail(0x0002u);
    I2C_ADDR  = 0x15Au;
    I2C_WDATA = 0x7Eu;
    if ((I2C_ADDR & 0x1FFu) != 0x15Au) fail(0x0003u);
    if ((I2C_WDATA & 0xFFu) != 0x7Eu)  fail(0x0004u);

    /* 2. Leer byte virgen (0xFF), luego escribir y leer bloque 0 y bloque 1 */
    virgin = eeprom_rd(0x07Fu);
    if (virgin != 0xFFu) fail(0x0005u);

    eeprom_wr(0x010u, 0x3Au);
    eeprom_wr(0x120u, 0xC5u);
    b0 = eeprom_rd(0x010u);
    b1 = eeprom_rd(0x120u);
    if (b0 != 0x3Au) fail(0x0006u);
    if (b1 != 0xC5u) fail(0x0007u);

    /* 3. Verificar que otros perifericos siguen intactos y sin colision */
    c0 = SYS_CYCLES;
    scratch = BTN_STATE;        /* 0x0041_0000 */
    scratch ^= UART_STATUS;     /* 0x0040_0004 */
    PPU_VID_SCX = 0x12u;        /* 0x0050_0C08 (stub en TB, no debe generar bus_fault) */
    c1 = SYS_CYCLES;
    if (c1 == c0) fail(0x0008u);
    (void)scratch;

    /* Reconfirmar que CSR de I2C no se vio afectado por otros perifericos */
    if (I2C_ID != I2C_ID_EXPECTED) fail(0x0009u);

    /* 4. Señalizar fase previa a prueba controlada de bus_fault */
    SYS_STATUS = 0xCAFE0001u;
    for (uint32_t d = 0; d < 64u; d++) {
        __asm__ volatile ("nop");
    }

    /* 5. Acceso intencional a direccion no asignada -> debe activar bus_fault */
    scratch = UNMAPPED_TEST_REG;
    if (scratch != 0u) fail(0x000Au);

    /* 6. Señalizar fin exitoso */
    SYS_STATUS = 0xCAFE0002u;
    for (;;) { }
}

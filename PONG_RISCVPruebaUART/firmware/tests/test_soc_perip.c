/*
 * test_soc_perip.c - Firmware de verificacion de Etapa 3 (pong_soc completo)
 *
 * Ejecutado por FemtoRV32 desde BSRAM de 32 KiB a 40 MHz:
 *   1. Verifica SYS_INFO ("PG").
 *   2. Configura timer de respaldo y espera 2 ticks consecutivos por polling.
 *   3. Espera que los botones estables muestren UP | START (0x41) tras antirrebote.
 *   4. Envia un paquete LINK_ESTADO de 13 bytes (0x5A, 'S', 10 datos, checksum)
 *      por UART en loopback, espera la recepcion completa en RX FIFO y valida
 *      cada byte + suma de verificacion.
 *   5. Escribe 0xC0DE0003 en SYS_STATUS para señalar exito al testbench.
 */
#include <stdint.h>

#define UART_DATA        (*(volatile uint32_t *)0x00400000u)
#define UART_STATUS      (*(volatile uint32_t *)0x00400004u)
#define UART_CTRL        (*(volatile uint32_t *)0x00400008u)

#define BTN_STATE        (*(volatile uint32_t *)0x00410000u)

#define SYS_STATUS       (*(volatile uint32_t *)0x00430000u)
#define SYS_CYCLES       (*(volatile uint32_t *)0x00430004u)
#define SYS_TIMER_PERIOD (*(volatile uint32_t *)0x00430008u)
#define SYS_TIMER_STATUS (*(volatile uint32_t *)0x0043000Cu)
#define SYS_INFO         (*(volatile uint32_t *)0x00430010u)

int main(void)
{
    uint32_t info = SYS_INFO;
    if ((info >> 16) != 0x5047u) {
        SYS_STATUS = 0xDEAD0001u;
        while (1) {}
    }

    /* 1. Probar timer */
    SYS_TIMER_PERIOD = 500u;
    SYS_TIMER_STATUS = 1u;
    for (uint32_t t = 0; t < 2u; t++) {
        while ((SYS_TIMER_STATUS & 1u) == 0u) {}
        SYS_TIMER_STATUS = 1u;
    }

    /* 2. Leer botones filtrados esperando UP (0x01) | START (0x40) = 0x41 */
    uint32_t btn = 0u;
    while (btn != 0x41u) {
        btn = BTN_STATE & 0xFFu;
    }

    /* 3. Limpiar RX FIFO y enviar paquete de 13 bytes en loopback */
    UART_CTRL = 1u;
    uint8_t pkt[13];
    pkt[0] = 0x5Au;
    pkt[1] = 'S';
    uint8_t sum = pkt[1];
    for (uint32_t i = 0; i < 10u; i++) {
        pkt[2u + i] = (uint8_t)(0x10u + i * 3u);
        sum = (uint8_t)(sum + pkt[2u + i]);
    }
    pkt[12] = sum;

    for (uint32_t i = 0; i < 13u; i++) {
        while (UART_STATUS & (1u << 1)) {} /* esperar si TX_FULL */
        UART_DATA = pkt[i];
    }

    /* Esperar a que los 13 bytes regresen por el loopback al RX FIFO */
    while (((UART_STATUS >> 8) & 0x7Fu) < 13u) {}

    uint8_t rx_sum = 0u;
    for (uint32_t i = 0; i < 13u; i++) {
        uint32_t word = UART_DATA;
        if ((word & (1u << 8)) == 0u || (word & 0xFFu) != pkt[i]) {
            SYS_STATUS = 0xDEAD0100u | i;
            while (1) {}
        }
        if (i >= 1u && i <= 11u) {
            rx_sum = (uint8_t)(rx_sum + (word & 0xFFu));
        }
    }

    if (rx_sum != pkt[12] || (UART_STATUS & 0x19u) != 0u) {
        SYS_STATUS = 0xDEAD0002u;
        while (1) {}
    }

    /* Exito total */
    SYS_STATUS = 0xC0DE0003u;
    while (1) {}
}

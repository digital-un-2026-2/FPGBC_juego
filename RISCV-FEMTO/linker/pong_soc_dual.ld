/*
 * linker.ld - Mapa de memoria en BSRAM interna de 32 KiB (8192 x 32 bits)
 *
 * Memoria fisica unica: 0x0000_0000 .. 0x0000_7FFF (32 KiB = 16 bloques BSRAM GW2A)
 * Particion logica interna:
 *   CODE_ROM (rx): 0x0000_0000 .. 0x0000_5FFF (24 KiB) - .text, .rodata e imagen inicial .data
 *   DATA_RAM (rw): 0x0000_6000 .. 0x0000_7FFF ( 8 KiB) - .data en ejecucion, .bss y pila
 *
 * Ventaja: al mantener la copia inicial de .data en CODE_ROM (LMA) y copiarla
 * a DATA_RAM (VMA) en crt0.S, un reset en caliente (Pin 120) restaura todas
 * las variables globales inicializadas de forma determinista.
 */
OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    CODE_ROM (rx) : ORIGIN = 0x00000000, LENGTH = 24K
    DATA_RAM (rw) : ORIGIN = 0x00006000, LENGTH = 8K
}

SECTIONS
{
    .text : ALIGN(4)
    {
        KEEP(*(.text.start))
        *(.text .text.*)
        . = ALIGN(4);
    } > CODE_ROM

    .rodata : ALIGN(4)
    {
        *(.rodata .rodata.* .srodata .srodata.*)
        . = ALIGN(4);
    } > CODE_ROM

    _data_load = LOADADDR(.data);
    .data : ALIGN(4)
    {
        _data_start = .;
        *(.data .data.* .sdata .sdata.*)
        . = ALIGN(4);
        _data_end = .;
    } > DATA_RAM AT > CODE_ROM

    .bss (NOLOAD) : ALIGN(4)
    {
        _bss_start = .;
        *(.bss .bss.* .sbss .sbss.* COMMON)
        . = ALIGN(4);
        _bss_end = .;
    } > DATA_RAM

    /* Pila en el tope de los 32 KiB, alineada a 16 bytes segun ABI ILP32 */
    _stack_top = ORIGIN(DATA_RAM) + LENGTH(DATA_RAM);

    /* Reservar al menos 2 KiB libres para la pila */
    ASSERT(_bss_end + 2048 <= _stack_top, "ERROR: Menos de 2 KiB libres para la pila en BSRAM")

    /DISCARD/ :
    {
        *(.comment)
        *(.riscv.attributes)
        *(.note*)
        *(.eh_frame*)
    }
}

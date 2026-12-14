ENTRY(_start)

MEMORY
{
    BRAM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K
}

SECTIONS
{
    .text :
    {
        KEEP(*(.text.start))
        *(.text*)
        *(.rodata*)
        *(.srodata*)
    } > BRAM

    .data :
    {
        . = ALIGN(4);
        *(.data*)
        *(.sdata*)
    } > BRAM

    .bss (NOLOAD) :
    {
        . = ALIGN(4);

        _bss_start = .;

        *(.bss*)
        *(.sbss*)
        *(COMMON)

        . = ALIGN(4);

        _bss_end = .;
    } > BRAM

    _stack_top = ORIGIN(BRAM) + LENGTH(BRAM);

    ASSERT(_bss_end <= _stack_top - 1024,
           "Memoria insuficiente para la pila")
}


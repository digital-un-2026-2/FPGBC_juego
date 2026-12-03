/*
 * crt0.S - Rutina de arranque bare-metal para FemtoRV32 (RV32I + Zicsr)
 *
 * Ubicada en .text.start (direccion fisica 0x0000_0000):
 *   1. Configura puntero de pila (sp = _stack_top = 0x0000_8000).
 *   2. Copia seccion .data desde _data_load (CODE_ROM) hacia _data_start.._data_end (DATA_RAM).
 *   3. Pone en cero la seccion .bss (_bss_start.._bss_end).
 *   4. Invoca main().
 *   5. Si main() retorna, queda en bucle seguro.
 */
    .section .text.start, "ax"
    .globl _start
    .type _start, @function
_start:
    /* Inicializar pila en el tope de los 32 KiB de BSRAM */
    la   sp, _stack_top

    /* Copiar .data inicializada hacia DATA_RAM (soporta reset en caliente) */
    la   t0, _data_load
    la   t1, _data_start
    la   t2, _data_end
1:  bgeu t1, t2, 2f
    lw   t3, 0(t0)
    sw   t3, 0(t1)
    addi t0, t0, 4
    addi t1, t1, 4
    j    1b

    /* Limpiar seccion .bss */
2:  la   t1, _bss_start
    la   t2, _bss_end
3:  bgeu t1, t2, 4f
    sw   zero, 0(t1)
    addi t1, t1, 4
    j    3b

    /* Llamar a main() */
4:  call main

    /* Bucle de detencion si main() retorna */
5:  j    5b
    .size _start, . - _start

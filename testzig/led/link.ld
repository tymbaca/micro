ENTRY(_start)

MEMORY
{
    IRAM (rwx) : ORIGIN = 0x40380000, LENGTH = 0x20000
    DRAM (rw)  : ORIGIN = 0x3FC80000, LENGTH = 0x40000
}

SECTIONS
{
    .text ORIGIN(IRAM) :
    {
        KEEP(*(.text.entry))
        *(.text*)
        *(.rodata*)
        . = ALIGN(4);
    } > IRAM

    .data :
    {
        *(.data*)
        *(.sdata*)
        . = ALIGN(4);
    } > DRAM

    .bss (NOLOAD) :
    {
        *(.bss*)
        *(.sbss*)
        *(COMMON)
        . = ALIGN(4);
    } > DRAM

    __stack_top = ORIGIN(DRAM) + 0x4000;

    /DISCARD/ :
    {
        *(.comment)
        *(.riscv.attributes)
        *(.eh_frame*)
    }
}

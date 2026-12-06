// ESP32-C3, без ESP-IDF: прямая работа с GPIO8 (синий светодиод).
// Собирается как freestanding riscv32, грузится ROM-загрузчиком с 0x0.

const GPIO_BASE: usize = 0x6000_4000;
const IO_MUX_BASE: usize = 0x6000_9000;
const RTC_CNTL: usize = 0x6000_8000;
const TIMG0: usize = 0x6001_F000;

const GPIO_OUT_W1TS = ptr(GPIO_BASE + 0x08); // 1 -> высокий уровень
const GPIO_OUT_W1TC = ptr(GPIO_BASE + 0x0C); // 1 -> низкий уровень
const GPIO_ENABLE_W1TS = ptr(GPIO_BASE + 0x24);
const IO_MUX_GPIO8 = ptr(IO_MUX_BASE + 0x04 * 8);

const LED_PIN: u5 = 8;
const LED_MASK: u32 = 1 << LED_PIN;

fn ptr(addr: usize) *volatile u32 {
    return @ptrFromInt(addr);
}

export fn _start() callconv(.naked) noreturn {
    asm volatile (
        \\.option push
        \\.option norelax
        \\la sp, __stack_top
        \\.option pop
        \\call kmain
    );
}

export fn kmain() noreturn {
    // ROM оставляет включёнными watchdog-и: RTC и TIMG0. Без этого ребутит.
    ptr(RTC_CNTL + 0xA8).* = 0x50D83AA1; // unlock
    ptr(RTC_CNTL + 0x90).* = 0; // RTC_CNTL_WDTCONFIG0
    ptr(RTC_CNTL + 0x94).* = 0;
    ptr(RTC_CNTL + 0xA8).* = 0; // lock

    ptr(TIMG0 + 0x64).* = 0x50D83AA1;
    ptr(TIMG0 + 0x48).* = 0; // TIMG_WDTCONFIG0
    ptr(TIMG0 + 0x64).* = 0;

    // IO_MUX: MCU_SEL=1 (GPIO), FUN_DRV=2, FUN_IE=1
    IO_MUX_GPIO8.* = (1 << 12) | (2 << 10) | (1 << 9);
    GPIO_ENABLE_W1TS.* = LED_MASK;

    // синий светодиод на этих платах обычно висит на 3.3V, т.е. активный ноль
    while (true) {
        GPIO_OUT_W1TC.* = LED_MASK; // включён
        delay(3_000_000);
        GPIO_OUT_W1TS.* = LED_MASK; // выключен
        delay(1_000_000);
    }
}

fn delay(n: u32) void {
    var i: u32 = 0;
    while (i < n) : (i +%= 1) {
        asm volatile ("nop");
    }
}

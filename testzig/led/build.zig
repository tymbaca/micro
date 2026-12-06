const std = @import("std");

pub fn build(b: *std.Build) void {
    // Debug тянет panic-машинерию и не влезает в IRAM, по умолчанию ReleaseSmall
    const optimize = b.option(
        std.lang.Optimize,
        "optimize",
        "режим оптимизации",
    ) orelse .small;

    // ESP32-C3: single core RV32IMC, без ОС
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .riscv32,
        .os_tag = .freestanding,
        .abi = .none,
        .cpu_model = .{ .explicit = &std.Target.riscv.cpu.generic_rv32 },
        .cpu_features_add = std.Target.riscv.featureSet(&.{ .m, .c }),
    });

    const exe = b.addExecutable(.{
        .name = "led",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .single_threaded = true,
            .stack_check = false,
            .stack_protector = false,
        }),
    });

    exe.entry = .{ .symbol_name = "_start" };
    exe.linker_script = b.path("link.ld");
    exe.link_gc_sections = true;

    b.installArtifact(exe);

    const esptool = b.option(
        []const u8,
        "esptool",
        "путь до esptool (elf2image / прошивка)",
    ) orelse b.root.joinString(b.allocator, "../../.venv/bin/esptool") catch @panic("oom");

    const port = b.option([]const u8, "port", "serial port платы") orelse "/dev/ttyACM0";

    // ELF -> flashable image (0x0, вместо IDF-загрузчика)
    const image = b.addSystemCommand(&.{
        esptool,     "--chip",  "esp32c3", "elf2image",
        "--flash-mode", "dio",  "--flash-freq", "40m",
        "--flash-size", "4MB",  "-o",
    });
    const bin = image.addOutputFileArg("led.bin");
    image.addFileArg(exe.getEmittedBin());
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(bin, .bin, "led.bin").step);

    const flash = b.addSystemCommand(&.{ esptool, "-p", port, "write-flash", "0x0" });
    flash.addFileArg(bin);

    const flash_step = b.step("flash", "Прошить led.bin в 0x0");
    flash_step.dependOn(&flash.step);
}

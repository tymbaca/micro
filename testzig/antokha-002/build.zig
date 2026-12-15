const std = @import("std");

// Проект оборачивает ESP-IDF: zig собирает библиотеку, idf.py — прошивку.
//   zig build           биндинги + библиотека + прошивка
//   zig build flash     прошить (порт из --port, иначе из $ESP_PORT)
//   zig build monitor   логи

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .riscv32,
        .os_tag = .freestanding,
        .abi = .eabi,
        .cpu_model = .{ .explicit = &std.Target.riscv.cpu.generic_rv32 },
        .cpu_features_add = std.Target.riscv.featureSet(&.{ .m, .c }),
    });

    // Порт и путь до IDF берём у окружения, если не заданы флагом
    const port = b.option([]const u8, "port", "serial port платы (по умолчанию $ESP_PORT, иначе автопоиск)") orelse "";
    const idf_path = b.option([]const u8, "idf", "путь до ESP-IDF (по умолчанию $ESP_IDF или $IDF_PATH)") orelse "${ESP_IDF:-${IDF_PATH:-$HOME/esp/esp-idf}}";
    const python = b.option([]const u8, "python", "каталог с python3, если export.sh его не находит") orelse "";

    const python_path = if (python.len == 0) "" else fmt(b, "export PATH=\"{s}:$PATH\"; ", .{python});

    // CMake генерит build/compile_commands.json, из него берём флаги сборки C.
    // Метка build/.configured: если прошлый configure оборвался (Ctrl+C, таймаут),
    // build/ остаётся битым и следующие запуски падают на component_requires —
    // тогда сносим его и конфигурим с нуля.
    const reconfigure = reconfigureStep(b, python_path, idf_path);

    // IDF-заголовки -> единый .c (препроцессор esp-тулчейна + правка битфилдов)
    const preprocess = b.addSystemCommand(&.{ "bash", "-c", preprocessScript(b, python_path, idf_path), "bash" });
    preprocess.step.dependOn(&reconfigure.step);
    preprocess.setCwd(b.path("."));
    preprocess.addFileInput(b.path("src/idf.h"));
    const c_source = preprocess.addOutputFileArg("bindings.c");

    // .c -> zig-биндинги (@cImport в 0.17 больше нет)
    const translate_c = b.addTranslateC(.{
        .root_source_file = c_source,
        .target = target,
        .optimize = .small,
        .link_libc = false,
    });

    const lib = b.addLibrary(.{
        .name = "zig_antokha002",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = .small,
            .single_threaded = true,
            .stack_check = false,
            .stack_protector = false,
            .imports = &.{.{ .name = "c", .module = translate_c.createModule() }},
        }),
    });

    const install_lib = b.addInstallArtifact(lib, .{});
    b.getInstallStep().dependOn(&install_lib.step);

    // прошивка собирается только после того, как libzig_antokha002.a лёг в zig-out/lib
    const firmware = idfStep(b, python_path, idf_path, "build");
    firmware.step.dependOn(&install_lib.step);
    b.getInstallStep().dependOn(&firmware.step);

    const flash = idfPortStep(b, python_path, idf_path, port, "flash");
    flash.step.dependOn(&firmware.step);

    const flash_step = b.step("flash", "Прошить плату");
    flash_step.dependOn(&flash.step);

    const monitor = idfPortStep(b, python_path, idf_path, port, "monitor");
    const monitor_step = b.step("monitor", "Смотреть логи");
    monitor_step.dependOn(&monitor.step);

    const clean_cmd = b.addSystemCommand(&.{ "bash", "-c", "rm -rf build sdkconfig zig-out" });
    clean_cmd.setCwd(b.path("."));
    const clean_step = b.step("clean", "Снести build, sdkconfig и zig-out");
    clean_step.dependOn(&clean_cmd.step);
}

fn reconfigureStep(b: *std.Build, python_path: []const u8, idf_path: []const u8) *std.Build.Step.Run {
    const script = fmt(b,
        \\{s}. {s}/export.sh >/dev/null 2>&1 || {{ echo "IDF не найден: {s}" >&2; exit 1; }}
        \\if [ -d build ] && [ ! -f build/.configured ]; then rm -rf build; fi
        \\rm -f build/.configured
        \\idf.py reconfigure
        \\touch build/.configured
    , .{ python_path, idf_path, idf_path });
    const run = b.addSystemCommand(&.{ "bash", "-c", script });
    run.setCwd(b.path("."));
    return run;
}

fn preprocessScript(b: *std.Build, python_path: []const u8, idf_path: []const u8) []const u8 {
    return fmt(b,
        \\set -e
        \\{s}. {s}/export.sh >/dev/null 2>&1 || {{ echo "IDF не найден: {s}" >&2; exit 1; }}
        \\python3 - "$1" <<'PY'
        \\import json, re, shlex, subprocess, sys
        \\
        \\out = sys.argv[1]
        \\
        \\db = json.load(open("build/compile_commands.json"))
        \\entry = [x for x in db if x["file"].endswith("gpio.c")]
        \\entry = entry[0] if entry else db[0]
        \\args = shlex.split(entry["command"])
        \\
        \\flags = []
        \\i = 0
        \\while i < len(args):
        \\    t = args[i]
        \\    if t in ("-o", "-MT", "-MF"):
        \\        i += 2
        \\        continue
        \\    if t in ("-c", "-MD"):
        \\        i += 1
        \\        continue
        \\    if t.endswith(".c") or t.endswith(".o") or t.endswith(".obj"):
        \\        i += 1
        \\        continue
        \\    flags.append(t)
        \\    i += 1
        \\
        \\# -I и -D собираем со всех юнитов: у gpio в путях есть не всё, что нужно freertos
        \\seen = set(flags)
        \\for e in db:
        \\    for t in shlex.split(e["command"]):
        \\        if (t.startswith("-I") or t.startswith("-D")) and len(t) > 2 and t not in seen:
        \\            seen.add(t)
        \\            flags.append(t)
        \\
        \\cmd = ["riscv32-esp-elf-gcc"] + flags + ["-std=gnu17", "-E", "-P", "-dD", "-o", out, "src/idf.h"]
        \\r = subprocess.run(cmd, capture_output=True)
        \\if r.returncode != 0:
        \\    sys.stderr.write(r.stderr.decode())
        \\    sys.exit(1)
        \\
        \\# zig не умеет C-битфилды: translate-c делает такую структуру opaque.
        \\# Группу битфилдов одного типа заменяем обычным полем того же типа.
        \\widths = ["uint8_t", "uint16_t", "uint32_t"]
        \\bits = ["8", "16", "32"]
        \\bf = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*(?:\s+[A-Za-z_][A-Za-z0-9_]*)*)\s+([A-Za-z0-9_]+)\s*:\s*([0-9]+)\s*;$")
        \\
        \\def type_bits(name):
        \\    if name in widths:
        \\        return int(bits[widths.index(name)])
        \\    if name in ("int", "unsigned", "unsigned int", "signed int"):
        \\        return 32
        \\    return 0
        \\
        \\lines = open(out).read().split("\n")
        \\res = []
        \\run = None
        \\idx = 0
        \\
        \\def flush():
        \\    global run, idx
        \\    if run is None:
        \\        return
        \\    total = sum(run[1])
        \\    if total <= type_bits(run[0]):
        \\        res.append("  " + run[0] + " __bitfields_" + str(idx) + ";")
        \\        idx += 1
        \\    else:
        \\        res.extend(run[2])
        \\    run = None
        \\
        \\for line in lines:
        \\    m = bf.match(line)
        \\    if m:
        \\        t = m.group(1)
        \\        if run is None or run[0] != t:
        \\            flush()
        \\            run = [t, [], []]
        \\        run[1].append(int(m.group(3)))
        \\        run[2].append(line)
        \\        continue
        \\    flush()
        \\    res.append(line)
        \\flush()
        \\
        \\open(out, "w").write("\n".join(res))
        \\PY
    , .{ python_path, idf_path, idf_path });
}

fn idfStep(b: *std.Build, python_path: []const u8, idf_path: []const u8, args: []const u8) *std.Build.Step.Run {
    const script = fmt(b, "{s}. {s}/export.sh >/dev/null 2>&1 || {{ echo \"IDF не найден: {s}\" >&2; exit 1; }}; exec idf.py {s}", .{
        python_path, idf_path, idf_path, args,
    });
    const run = b.addSystemCommand(&.{ "bash", "-c", script });
    run.setCwd(b.path("."));
    return run;
}

// flash/monitor: порт из --port, иначе $ESP_PORT, иначе первый USB-порт из /dev,
// иначе отдаём поиск самому esptool.
fn idfPortStep(b: *std.Build, python_path: []const u8, idf_path: []const u8, port: []const u8, action: []const u8) *std.Build.Step.Run {
    const find = if (port.len != 0)
        fmt(b, "P={s}; ", .{port})
    else
        "P=\"$ESP_PORT\"; if [ -z \"$P\" ]; then P=$(ls /dev/cu.usbmodem* /dev/cu.usbserial* /dev/ttyACM* /dev/ttyUSB* 2>/dev/null | head -n 1); fi; ";
    const script = fmt(b,
        "{s}. {s}/export.sh >/dev/null 2>&1 || {{ echo \"IDF не найден: {s}\" >&2; exit 1; }}; {s}if [ -n \"$P\" ]; then echo \"port: $P\"; exec idf.py -p \"$P\" {s}; fi; exec idf.py {s}",
        .{ python_path, idf_path, idf_path, find, action, action },
    );
    const run = b.addSystemCommand(&.{ "bash", "-c", script });
    run.setCwd(b.path("."));
    return run;
}

fn fmt(b: *std.Build, comptime format: []const u8, args: anytype) []const u8 {
    return std.fmt.allocPrint(b.allocator, format, args) catch @panic("oom");
}

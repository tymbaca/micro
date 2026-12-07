const std = @import("std");
const rl = @import("raylib");

pub fn main(init: std.process.Init.Minimal) void {
    var selftest = false;
    var it = std.process.Args.Iterator.init(init.args);
    while (it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--selftest")) selftest = true;
    }

    rl.initWindow(800, 450, "antokha");
    defer rl.closeWindow();
    rl.setTargetFPS(60);

    while (!rl.windowShouldClose()) {
        rl.beginDrawing();
        rl.clearBackground(rl.Color{ .r = 30, .g = 30, .b = 40, .a = 255 });
        rl.drawText("antokha", 20, 20, 20, rl.Color{ .r = 230, .g = 230, .b = 230, .a = 255 });
        rl.endDrawing();
        if (selftest) break;
    }
}

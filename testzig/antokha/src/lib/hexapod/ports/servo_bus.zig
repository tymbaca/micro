/// Шина серв: единственное, что ядро делает с железом.
/// Симуляция рисует по этим целям, ESP32 пишет импульсы в PCA9685.
pub const ServoBus = struct {
    ctx: ?*anyopaque = null,
    write_fn: *const fn (?*anyopaque, targets: []const f32, t_ms: u32) void = noop,

    pub fn write(self: ServoBus, targets: []const f32, t_ms: u32) void {
        self.write_fn(self.ctx, targets, t_ms);
    }

    fn noop(_: ?*anyopaque, _: []const f32, _: u32) void {}
};

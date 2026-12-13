pub const Clock = struct {
    ctx: ?*anyopaque = null,
    now_ms_fn: *const fn (?*anyopaque) u32 = zero,

    pub fn now_ms(self: Clock) u32 {
        return self.now_ms_fn(self.ctx);
    }

    fn zero(_: ?*anyopaque) u32 {
        return 0;
    }
};

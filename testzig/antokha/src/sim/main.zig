const std = @import("std");
const rl = @import("raylib");
const hex = @import("hexapod");

const sim = @import("sim.zig");
const World = sim.world.World;
const imu_model = @import("imu_model.zig");
const ui = @import("ui.zig");

const Color = rl.Color;
const c_bg = Color{ .r = 18, .g = 20, .b = 26, .a = 255 };
const c_body = Color{ .r = 210, .g = 220, .b = 235, .a = 255 };
const c_leg = Color{ .r = 140, .g = 170, .b = 210, .a = 255 };
const c_foot = Color{ .r = 250, .g = 180, .b = 90, .a = 255 };
const c_hot = Color{ .r = 240, .g = 90, .b = 80, .a = 255 };
const c_text = Color{ .r = 210, .g = 210, .b = 215, .a = 255 };

const ImuCtx = struct {
    world: *World,
    model: *imu_model.ImuModel,
};

fn worldBusWrite(ctx: ?*anyopaque, targets: []const f32, t_ms: u32) void {
    _ = t_ms;
    const w: *World = @ptrCast(@alignCast(ctx.?));
    if (targets.len != 18) return;
    var t: [18]f32 = undefined;
    @memcpy(&t, targets);
    w.setTargets(&t);
}

fn imuRead(ctx: ?*anyopaque) hex.ports.imu.ImuSample {
    const c: *ImuCtx = @ptrCast(@alignCast(ctx.?));
    return c.model.sample(c.world, 1.0 / 240.0);
}

fn nowMs(_: ?*anyopaque) u32 {
    return @intFromFloat(@max(rl.getTime(), 0) * 1000.0);
}

const App = struct {
    allocator: std.mem.Allocator,
    cfg: hex.config.Config,
    world: *World,
    imu: *imu_model.ImuModel,
    imu_ctx: *ImuCtx,
    robot: hex.robot.Robot,
    camera: rl.Camera3D,
    cam_yaw: f32 = -0.7,
    cam_pitch: f32 = 0.5,
    cam_dist: f32 = 0.55,
    sliders: [10]ui.Slider = undefined,
    active: ?usize = null,
    saved_legs: [3]f32 = .{ 0, 0, 0 },
    saved_mass: f32 = 0,
    saved_stand: f32 = 0,
    fps_budget: f32 = 0,

    fn init(self: *App, allocator: std.mem.Allocator) !void {
        self.allocator = allocator;
        self.cfg = hex.config.default();
        self.world = try allocator.create(World);
        self.world.* = try World.init(allocator, self.cfg);
        self.imu = try allocator.create(imu_model.ImuModel);
        self.imu.* = imu_model.ImuModel.init(1234);
        self.imu_ctx = try allocator.create(ImuCtx);
        self.imu_ctx.* = .{ .world = self.world, .model = self.imu };

        self.robot = hex.robot.Robot.init(
            self.cfg,
            .{ .ctx = self.world, .write_fn = worldBusWrite },
            .{ .ctx = self.imu_ctx, .read_fn = imuRead },
            .{ .ctx = null, .now_ms_fn = nowMs },
        );

        self.camera = .{
            .position = .{ .x = 0.4, .y = -0.4, .z = 0.35 },
            .target = .{ .x = 0, .y = 0, .z = 0.05 },
            .up = .{ .x = 0, .y = 0, .z = 1 },
            .fovy = 45,
            .projection = .perspective,
        };
        self.buildSliders();
        self.rememberSliders();
    }

    fn buildSliders(self: *App) void {
        const leg = &self.cfg.legs[0];
        const x: f32 = 20;
        var y: f32 = 90;        const w: f32 = 190;
        const labels = [_][]const u8{
            "coxa", "femur", "tibia",
            "body kg", "battery kg", "torque Nm",
            "stand m", "stride m", "cycle s", "lift m",
        };
        self.sliders = .{
            .{ .label = labels[0], .min = 0.010, .max = 0.045, .value = &leg.coxa, .rect = .{ .x = x, .y = y, .w = w, .h = 18 } },
            .{ .label = labels[1], .min = 0.030, .max = 0.080, .value = &leg.femur, .rect = .{ .x = x, .y = y + 34, .w = w, .h = 18 } },
            .{ .label = labels[2], .min = 0.040, .max = 0.100, .value = &leg.tibia, .rect = .{ .x = x, .y = y + 68, .w = w, .h = 18 } },
            .{ .label = labels[3], .min = 0.020, .max = 0.150, .value = &self.cfg.mass.body, .rect = .{ .x = x, .y = y + 102, .w = w, .h = 18 } },
            .{ .label = labels[4], .min = 0.000, .max = 0.250, .value = &self.cfg.mass.battery, .rect = .{ .x = x, .y = y + 136, .w = w, .h = 18 } },
            .{ .label = labels[5], .min = 0.050, .max = 0.600, .value = &self.cfg.servo.stall_torque, .rect = .{ .x = x, .y = y + 170, .w = w, .h = 18 } },
            .{ .label = labels[6], .min = 0.040, .max = 0.090, .value = &self.robot.gait.params.stand, .rect = .{ .x = x, .y = y + 204, .w = w, .h = 18 } },
            .{ .label = labels[7], .min = 0.020, .max = 0.120, .value = &self.robot.gait.params.step_len, .rect = .{ .x = x, .y = y + 238, .w = w, .h = 18 } },
            .{ .label = labels[8], .min = 0.200, .max = 1.500, .value = &self.robot.gait.params.cycle_s, .rect = .{ .x = x, .y = y + 272, .w = w, .h = 18 } },
            .{ .label = labels[9], .min = 0.005, .max = 0.060, .value = &self.robot.gait.params.step_height, .rect = .{ .x = x, .y = y + 306, .w = w, .h = 18 } },
        };
        _ = &y;
    }

    fn applyConfig(self: *App) !void {
        for (0..6) |i| self.cfg.legs[i] = self.cfg.legs[0];
        self.robot.cfg = self.cfg;
        self.robot.attach = hex.body.attachPoints(self.cfg.body_radius);
        for (0..6) |i| self.robot.legs[i] = .{ .geom = self.cfg.legs[i], .limits = self.cfg.limits };
        for (0..hex.config.SERVO_COUNT) |i| {
            const lim = self.cfg.limits[i % 3];
            self.robot.channels[i].angle_min = lim.angle_min;
            self.robot.channels[i].angle_max = lim.angle_max;
        }
        self.world.deinit();
        self.world.* = try World.init(self.allocator, self.cfg);
        self.imu_ctx.world = self.world;
        self.robot.reset();
        self.rememberSliders();
    }

    fn rememberSliders(self: *App) void {
        self.saved_legs = .{ self.cfg.legs[0].coxa, self.cfg.legs[0].femur, self.cfg.legs[0].tibia };
        self.saved_mass = self.cfg.mass.body;
        self.saved_stand = self.robot.gait.params.stand;
    }

    /// Слайдеры меняют конфиг: геометрия требует пересборки мира, масса и стойка — нет.
    fn syncSliders(self: *App) void {
        const l = self.cfg.legs[0];
        if (l.coxa != self.saved_legs[0] or l.femur != self.saved_legs[1] or l.tibia != self.saved_legs[2]) {
            self.applyConfig() catch {};
            return;
        }
        if (self.cfg.mass.body != self.saved_mass) {
            self.saved_mass = self.cfg.mass.body;
            self.world.applyMass(self.cfg);
        }
        if (self.robot.gait.params.stand != self.saved_stand) {
            self.saved_stand = self.robot.gait.params.stand;
            self.robot.gait.setParams(self.robot.gait.params, self.robot.attach);
        }
    }
};

pub fn main(init: std.process.Init.Minimal) void {
    var selftest = false;
    var it = std.process.Args.Iterator.init(init.args);
    while (it.next()) |arg| {
        if (std.mem.eql(u8, arg, "--selftest")) selftest = true;
    }

    rl.setConfigFlags(.{ .msaa_4x_hint = true });
    rl.initWindow(1280, 800, "antokha");
    defer rl.closeWindow();
    rl.setTargetFPS(120);

    var app: App = undefined;
    app.init(std.heap.page_allocator) catch {
        std.debug.print("sim init failed\n", .{});
        return;
    };

    const dt = 1.0 / 240.0;
    while (!rl.windowShouldClose()) {
        const keys = hex.input.Keys{
            .w = rl.isKeyDown(.w),
            .s = rl.isKeyDown(.s),
            .a = rl.isKeyDown(.a),
            .d = rl.isKeyDown(.d),
            .q = rl.isKeyDown(.q),
            .e = rl.isKeyDown(.e),
            .space = rl.isKeyDown(.space),
        };
        if (rl.isKeyPressed(.r)) {
            // Полный сброс: пересобрать мир с нуля в стойке, а не просто обнулить контроллер.
            app.applyConfig() catch {};
        }
        if (rl.isKeyPressed(.one)) app.robot.gait.setPolicy(.tripod);
        if (rl.isKeyPressed(.two)) app.robot.gait.setPolicy(.tetrapod);
        if (rl.isKeyPressed(.three)) app.robot.gait.setPolicy(.ripple);
        if (rl.isKeyPressed(.four)) app.robot.gait.setPolicy(.wave);

        const cmd = hex.input.map(keys);
        // Несколько тиков на кадр: фиксированный шаг физики.
        const frame = @min(rl.getFrameTime(), 0.05);
        var acc = frame;
        while (acc > 0) : (acc -= dt) {
            app.robot.tick(dt, cmd);
            app.world.step(dt);
        }

        const mouse = rl.getMousePosition();
        const mouse_down = rl.isMouseButtonDown(.left);
        if (rl.isMouseButtonDown(.right)) {
            const d = rl.getMouseDelta();
            app.cam_yaw = ui.wrapAngle(app.cam_yaw + d.x * 0.008);
            app.cam_pitch = std.math.clamp(app.cam_pitch + d.y * 0.008, 0.15, 1.40);
        }
        app.cam_dist = std.math.clamp(app.cam_dist - rl.getMouseWheelMove() * 0.03, 0.2, 1.5);

        if (mouse_down) {
            if (app.active) |i| {
                app.sliders[i].setFromMouse(mouse.x);
            } else {
                for (app.sliders, 0..) |s, i| {
                    if (s.rect.contains(mouse.x, mouse.y)) {
                        app.active = i;
                        s.setFromMouse(mouse.x);
                        break;
                    }
                }
            }
        } else if (app.active != null) {
            app.active = null;
        }

        app.syncSliders();

        const cx = app.cam_dist * @cos(app.cam_pitch);
        app.camera.position = .{
            .x = app.cam_dist * @sin(app.cam_yaw) * cx,
            .y = -cx,
            .z = app.cam_dist * @sin(app.cam_pitch),
        };
        app.camera.target = .{ .x = 0, .y = 0, .z = 0.05 };

        rl.beginDrawing();
        rl.clearBackground(c_bg);
        app.camera.begin();
        drawScene(&app);
        rl.endMode3D();
        drawHud(&app);
        rl.endDrawing();

        if (selftest) break;
    }

    app.world.deinit();
}

fn drawFloorGrid() void {
    const dim = Color{ .r = 44, .g = 48, .b = 56, .a = 255 };
    const half: f32 = 0.45;
    const step: f32 = 0.05;
    var t: f32 = -half;
    while (t <= half + 1e-4) : (t += step) {
        rl.drawLine3D(.{ .x = -half, .y = t, .z = 0 }, .{ .x = half, .y = t, .z = 0 }, dim);
        rl.drawLine3D(.{ .x = t, .y = -half, .z = 0 }, .{ .x = t, .y = half, .z = 0 }, dim);
    }
    rl.drawLine3D(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 0.2, .y = 0, .z = 0 }, Color{ .r = 190, .g = 80, .b = 80, .a = 255 });
    rl.drawLine3D(.{ .x = 0, .y = 0, .z = 0 }, .{ .x = 0, .y = 0.2, .z = 0 }, Color{ .r = 80, .g = 190, .b = 80, .a = 255 });
}

fn drawScene(app: *App) void {
    drawFloorGrid();
    const pose = app.world.bodyPose();
    const attach = hex.body.attachPoints(app.cfg.body_radius);

    // корпус — шестиугольник
    var prev: ?rl.Vector3 = null;
    var first: ?rl.Vector3 = null;
    for (0..7) |k| {
        const i = k % 6;
        const p = hex.body.toWorld(pose, attach[i].local);
        const v = rl.Vector3{ .x = p.x, .y = p.y, .z = p.z };
        if (first == null) first = v;
        if (prev) |pv| rl.drawLine3D(pv, v, c_body);
        prev = v;
    }
    if (prev) |pv| if (first) |fv| rl.drawLine3D(pv, fv, c_body);

    for (0..6) |i| {
        const pts = app.world.legPoints(i);
        const base = hex.body.toWorld(pose, attach[i].local);
        const a = rl.Vector3{ .x = base.x, .y = base.y, .z = base.z };
        const b = rl.Vector3{ .x = pts[0].x, .y = pts[0].y, .z = pts[0].z };
        const c = rl.Vector3{ .x = pts[1].x, .y = pts[1].y, .z = pts[1].z };
        const d = rl.Vector3{ .x = pts[2].x, .y = pts[2].y, .z = pts[2].z };
        rl.drawLine3D(a, b, c_leg);
        rl.drawLine3D(b, c, c_leg);
        const hot = app.robot.telemetry().clamped[i * 3 + 1] or app.robot.telemetry().clamped[i * 3 + 2];
        rl.drawLine3D(c, d, if (hot) c_hot else c_leg);
        rl.drawSphere(d, 0.004, c_foot);
    }

    // полигон опоры
    const support = app.robot.telemetry().support;
    if (support.count >= 3) {
        var j: u8 = 0;
        while (j < support.count) : (j += 1) {
            const p1 = support.points[j];
            const p2 = support.points[(j + 1) % support.count];
            rl.drawLine3D(
                .{ .x = p1.x, .y = p1.y, .z = 0.001 },
                .{ .x = p2.x, .y = p2.y, .z = 0.001 },
                Color{ .r = 70, .g = 120, .b = 70, .a = 255 },
            );
        }
    }
}

fn drawHud(app: *App) void {
    rl.drawText("antokha  W/S fwd  A/D turn  Q/E strafe  1-4 gait  R reset", 20, 20, 16, c_text);
    rl.drawText("RMB drag: camera   wheel: zoom", 20, 42, 14, Color{ .r = 150, .g = 150, .b = 155, .a = 255 });

    for (app.sliders) |s| s.draw();

    const tel = app.robot.telemetry();
    const p = tel.pose;
    var buf: [256]u8 = undefined;
    const line1 = ui.textZ(&buf, "pose x={d:.3} y={d:.3} z={d:.3}", .{ p.pos.x, p.pos.y, p.pos.z });
    rl.drawText(line1, 900, 90, 14, c_text);

    var clamped: usize = 0;
    var current: f32 = 0;
    for (0..18) |i| {
        if (tel.clamped[i]) clamped += 1;
        current += sim.servo_model.current(app.cfg.servo, app.world.motorTorque(i));
    }
    var buf2: [256]u8 = undefined;
    const line2 = ui.textZ(&buf2, "servo limit: {d}/18  current: {d:.2} A", .{ clamped, current });
    rl.drawText(line2, 900, 112, 14, if (clamped > 0) c_hot else c_text);

    var buf3: [256]u8 = undefined;
    const line3 = ui.textZ(&buf3, "gait {s}  phase {d:.2}", .{ @tagName(app.robot.gait.params.policy), tel.gait_phase });
    rl.drawText(line3, 900, 134, 14, c_text);

    if (tel.fallen) rl.drawText("FELL", 900, 156, 20, c_hot);
}

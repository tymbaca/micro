const std = @import("std");
const b3 = @import("box3d");

const config = @import("hexapod").config;
const vec = @import("hexapod").vec;
const body_mod = @import("hexapod").body;
const leg_mod = @import("hexapod").leg;
const servo_model = @import("servo_model.zig");

pub const ground_friction: f32 = 1.5;
pub const default_stand: f32 = 0.060;

/// Желаемый изгиб колена в стойке. Высота корпуса считается от него,
/// поэтому длинная голень делает робота выше, а не складывает ногу вдвое.
pub const standing_knee: f32 = -1.20;

/// Высота корпуса, при которой колено согнуто на standing_knee.
pub fn standingHeight(cfg: config.Config, stand: f32, foot_clearance: f32) f32 {
    const g = cfg.legs[0];
    const gamma = std.math.pi + standing_knee; // внутренний угол в колене
    const d2 = g.femur * g.femur + g.tibia * g.tibia - 2.0 * g.femur * g.tibia * @cos(gamma);
    const u = @max(stand - g.coxa, 0.001);
    const z2 = @max(d2 - u * u, 1e-6);
    return @sqrt(z2) + foot_clearance;
}
pub const physics_dt: f32 = 1.0 / 240.0;
pub const substeps: c_int = 16;

/// Знак перевода угла IK в физический поворот сочленения.
/// yaw — вокруг +Z, pitch и knee — вокруг +Y (положительный вращает вниз).
const joint_sign = [3]f32{ 1.0, -1.0, -1.0 };

/// Лимиты дельты вокруг стойки. Обязаны включать ноль — этого требует box3d.
pub const default_delta_limits = [3]config.Limits{
    .{ .angle_min = -0.9, .angle_max = 0.9 },
    .{ .angle_min = -0.7, .angle_max = 0.7 },
    .{ .angle_min = -0.9, .angle_max = 0.9 },
};

const LegBodies = struct {
    coxa: b3.b3BodyId,
    femur: b3.b3BodyId,
    tibia: b3.b3BodyId,
    joint_coxa: b3.b3JointId,
    joint_femur: b3.b3JointId,
    joint_tibia: b3.b3JointId,
};

pub const World = struct {
    world_id: b3.b3WorldId,
    cfg: config.Config,
    stand: f32 = default_stand,
    /// Высота корпуса над землёй, пересчитывается под геометрию ног.
    height: f32 = 0.080,
    body_id: b3.b3BodyId,
    ground_id: b3.b3BodyId,
    legs: [6]LegBodies,
    joints: [config.SERVO_COUNT]b3.b3JointId,
    /// Углы IK в стойке: ноль сочленения определён здесь.
    standing: [config.SERVO_COUNT]f32 = @splat(0),
    /// Цели в конвенции IK (абсолютные углы ноги).
    targets: [config.SERVO_COUNT]f32 = @splat(0),
    applied: [config.SERVO_COUNT]f32 = @splat(std.math.nan(f32)),
    torques: [config.SERVO_COUNT]f32 = @splat(0),
    stall_override: [config.SERVO_COUNT]?f32 = @splat(null),

    pub fn init(_: std.mem.Allocator, cfg: config.Config) !World {
        var wd = b3.b3DefaultWorldDef();
        wd.gravity = .{ .x = 0, .y = 0, .z = -9.81 };
        const world_id = b3.b3CreateWorld(&wd);

        var self = World{
            .world_id = world_id,
            .cfg = cfg,
            .body_id = undefined,
            .ground_id = undefined,
            .legs = undefined,
            .joints = undefined,
        };

        self.height = standingHeight(cfg, self.stand, cfg.legs[0].foot_radius);
        self.standing = self.computeStanding();
        self.targets = self.standing;

        self.ground_id = makeGround(world_id);
        self.body_id = makeBody(world_id, b3.b3_dynamicBody, .{ .x = 0, .y = 0, .z = self.height }, .identity());
        addCapsule(
            self.body_id,
            .{ .x = -0.045 },
            .{ .x = 0.045 },
            0.03,
            cfg.mass.body + cfg.mass.battery + cfg.mass.electronics,
        );

        const attach = body_mod.attachPoints(cfg.body_radius);
        for (0..6) |i| {
            const g = cfg.legs[i];
            const yaw_total = attach[i].yaw + self.standing[i * 3 + 0];
            const a_pitch = self.standing[i * 3 + 1] * joint_sign[1];
            const a_knee = self.standing[i * 3 + 2] * joint_sign[2];

            const qz = vec.Quat.fromAxisAngle(.{ .z = 1 }, yaw_total);
            const q_coxa = qz;
            const q_femur = qz.mul(vec.Quat.fromAxisAngle(.{ .y = 1 }, a_pitch));
            const q_tibia = qz.mul(vec.Quat.fromAxisAngle(.{ .y = 1 }, a_pitch + a_knee));

            const base = vec.Vec3{ .x = attach[i].local.x, .y = attach[i].local.y, .z = self.height };
            const coxa_tip = base.add(q_coxa.rotateVec(.{ .x = g.coxa }));
            const femur_tip = coxa_tip.add(q_femur.rotateVec(.{ .x = g.femur }));

            const coxa = makeBody(world_id, b3.b3_dynamicBody, base, q_coxa);
            addCapsule(coxa, .{}, .{ .x = g.coxa }, 0.006, cfg.mass.link_coxa);

            const femur = makeBody(world_id, b3.b3_dynamicBody, coxa_tip, q_femur);
            addCapsule(femur, .{}, .{ .x = g.femur }, 0.006, cfg.mass.link_femur);

            const tibia = makeBody(world_id, b3.b3_dynamicBody, femur_tip, q_tibia);
            addCapsule(tibia, .{}, .{ .x = g.tibia }, 0.005, cfg.mass.link_tibia);
            addSphere(tibia, .{ .x = g.tibia }, g.foot_radius, cfg.mass.foot);

            const qx = vec.Quat.fromAxisAngle(.{ .x = 1 }, -std.math.pi / 2.0);

            const jc = makeJoint(
                world_id,
                self.body_id,
                coxa,
                .{ .x = attach[i].local.x, .y = attach[i].local.y, .z = 0 },
                .{},
                .identity(),
                vec.Quat.fromAxisAngle(.{ .z = 1 }, -yaw_total),
                0,
                cfg,
            );
            const jf = makeJoint(
                world_id,
                coxa,
                femur,
                .{ .x = g.coxa },
                .{},
                qx,
                vec.Quat.fromAxisAngle(.{ .y = 1 }, -a_pitch).mul(qx),
                1,
                cfg,
            );
            const jt = makeJoint(
                world_id,
                femur,
                tibia,
                .{ .x = g.femur },
                .{},
                vec.Quat.fromAxisAngle(.{ .y = 1 }, -a_pitch).mul(qx),
                vec.Quat.fromAxisAngle(.{ .y = 1 }, -(a_pitch + a_knee)).mul(qx),
                2,
                cfg,
            );

            self.legs[i] = .{
                .coxa = coxa,
                .femur = femur,
                .tibia = tibia,
                .joint_coxa = jc,
                .joint_femur = jf,
                .joint_tibia = jt,
            };
            self.joints[i * 3 + 0] = jc;
            self.joints[i * 3 + 1] = jf;
            self.joints[i * 3 + 2] = jt;
        }

        return self;
    }

    pub fn deinit(self: *World) void {
        b3.b3DestroyWorld(self.world_id);
        self.* = undefined;
    }

    /// Углы IK, при которых лапы стоят на земле под корпусом.
    fn computeStanding(self: *const World) [config.SERVO_COUNT]f32 {
        var out: [config.SERVO_COUNT]f32 = @splat(0);
        const wide = [3]config.Limits{
            .{ .angle_min = -3.0, .angle_max = 3.0 },
            .{ .angle_min = -3.0, .angle_max = 3.0 },
            .{ .angle_min = -3.0, .angle_max = 3.0 },
        };
        const attach = body_mod.attachPoints(self.cfg.body_radius);
        const pose = body_mod.Pose{ .pos = .{ .z = self.height } };
        for (0..6) |i| {
            const a = attach[i].yaw;
            const foot = vec.Vec3{
                .x = attach[i].local.x + @cos(a) * self.stand,
                .y = attach[i].local.y + @sin(a) * self.stand,
                .z = 0.003,
            };
            const p_leg = body_mod.legToLocal(pose, attach[i], foot);
            const leg = leg_mod.Leg{ .geom = self.cfg.legs[i], .limits = wide };
            const res = leg.inverse(p_leg);
            out[i * 3 + 0] = res.joints.yaw;
            out[i * 3 + 1] = res.joints.pitch;
            out[i * 3 + 2] = res.joints.knee;
        }
        return out;
    }

    /// Стойка в конвенции IK (то же, что уходит в ядро).
    pub fn standingTargets(self: *const World) [config.SERVO_COUNT]f32 {
        return self.standing;
    }

    pub fn setTargets(self: *World, targets: *const [config.SERVO_COUNT]f32) void {
        self.targets = targets.*;
    }

    pub fn setStallTorque(self: *World, index: usize, nm: f32) void {
        self.stall_override[index] = nm;
        self.wake();
    }

    pub fn wake(self: *World) void {
        b3.b3Body_SetAwake(self.body_id, true);
        for (0..6) |i| {
            b3.b3Body_SetAwake(self.legs[i].coxa, true);
            b3.b3Body_SetAwake(self.legs[i].femur, true);
            b3.b3Body_SetAwake(self.legs[i].tibia, true);
        }
    }

    pub fn step(self: *World, dt: f32) void {
        if (!std.mem.eql(f32, &self.applied, &self.targets)) {
            self.applied = self.targets;
            self.wake();
        }
        for (0..config.SERVO_COUNT) |i| {
            const kind = i % 3;
            const rel = b3.b3RevoluteJoint_GetAngle(self.joints[i]);
            const target = (self.targets[i] - self.standing[i]) * joint_sign[kind];
            var spec = self.cfg.servo;
            if (self.stall_override[i]) |torque| spec.stall_torque = torque;
            servo_model.command(self.joints[i], rel, target, spec);
            self.torques[i] = b3.b3RevoluteJoint_GetMotorTorque(self.joints[i]);
        }
        b3.b3World_Step(self.world_id, dt, substeps);
    }

    pub fn bodyPose(self: *const World) body_mod.Pose {
        const p = b3.b3Body_GetPosition(self.body_id);
        const q = b3.b3Body_GetRotation(self.body_id);
        const qq = vec.Quat{ .x = q.v.x, .y = q.v.y, .z = q.v.z, .w = q.s };
        const e = qq.toEuler();
        return .{ .pos = .{ .x = p.x, .y = p.y, .z = p.z }, .yaw = e.yaw, .pitch = e.pitch, .roll = e.roll };
    }

    /// Абсолютный угол сочленения в конвенции IK.
    pub fn jointAngle(self: *const World, index: usize) f32 {
        const kind = index % 3;
        return b3.b3RevoluteJoint_GetAngle(self.joints[index]) / joint_sign[kind] + self.standing[index];
    }

    pub fn motorTorque(self: *const World, index: usize) f32 {
        return self.torques[index];
    }

    pub fn footPos(self: *const World, leg: usize) vec.Vec3 {
        const p = b3.b3Body_GetWorldPoint(self.legs[leg].tibia, .{ .x = self.cfg.legs[leg].tibia });
        return .{ .x = p.x, .y = p.y, .z = p.z };
    }

    /// Три точки ноги в мире: конец coxa, конец femur, лапа.
    pub fn legPoints(self: *const World, i: usize) [3]vec.Vec3 {
        const g = self.cfg.legs[i];
        const a = b3.b3Body_GetWorldPoint(self.legs[i].coxa, .{ .x = g.coxa });
        const b = b3.b3Body_GetWorldPoint(self.legs[i].femur, .{ .x = g.femur });
        const c = b3.b3Body_GetWorldPoint(self.legs[i].tibia, .{ .x = g.tibia });
        return .{
            .{ .x = a.x, .y = a.y, .z = a.z },
            .{ .x = b.x, .y = b.y, .z = b.z },
            .{ .x = c.x, .y = c.y, .z = c.z },
        };
    }

    pub fn bodyPos(self: *const World) vec.Vec3 {
        const p = b3.b3Body_GetPosition(self.body_id);
        return .{ .x = p.x, .y = p.y, .z = p.z };
    }

    pub fn bodyAngularVelocity(self: *const World) vec.Vec3 {
        const v = b3.b3Body_GetAngularVelocity(self.body_id);
        return .{ .x = v.x, .y = v.y, .z = v.z };
    }

    pub fn applyMass(self: *World, cfg: config.Config) void {
        self.cfg = cfg;
        setMass(self.body_id, cfg.mass.body + cfg.mass.battery + cfg.mass.electronics);
        for (0..6) |i| {
            setMass(self.legs[i].coxa, cfg.mass.link_coxa);
            setMass(self.legs[i].femur, cfg.mass.link_femur);
            setMass(self.legs[i].tibia, cfg.mass.link_tibia + cfg.mass.foot);
        }
        b3.b3Body_SetAwake(self.body_id, true);
    }
};

fn makeGround(world: b3.b3WorldId) b3.b3BodyId {
    const id = makeBody(world, b3.b3_staticBody, .{ .x = 0, .y = 0, .z = -20 }, .identity());
    const def = b3.b3DefaultShapeDef();
    const sphere = b3.b3Sphere{ .center = .{}, .radius = 20 };
    const shape = b3.b3CreateSphereShape(id, &def, &sphere);
    b3.b3Shape_SetFriction(shape, ground_friction);
    return id;
}

fn makeBody(world: b3.b3WorldId, kind: c_uint, pos: vec.Vec3, rot: vec.Quat) b3.b3BodyId {
    var def = b3.b3DefaultBodyDef();
    def.type = kind;
    def.position = .{ .x = pos.x, .y = pos.y, .z = pos.z };
    def.rotation = .{ .v = .{ .x = rot.x, .y = rot.y, .z = rot.z }, .s = rot.w };
    return b3.b3CreateBody(world, &def);
}

fn capsuleVolume(length: f32, radius: f32) f32 {
    return std.math.pi * radius * radius * length + 4.0 / 3.0 * std.math.pi * radius * radius * radius;
}

fn sphereVolume(radius: f32) f32 {
    return 4.0 / 3.0 * std.math.pi * radius * radius * radius;
}

fn addCapsule(id: b3.b3BodyId, p1: vec.Vec3, p2: vec.Vec3, radius: f32, mass: f32) void {
    var def = b3.b3DefaultShapeDef();
    const length = p2.sub(p1).len();
    def.density = mass / @max(capsuleVolume(length, radius), 1e-9);
    const capsule = b3.b3Capsule{
        .center1 = .{ .x = p1.x, .y = p1.y, .z = p1.z },
        .center2 = .{ .x = p2.x, .y = p2.y, .z = p2.z },
        .radius = radius,
    };
    _ = b3.b3CreateCapsuleShape(id, &def, &capsule);
}

fn addSphere(id: b3.b3BodyId, center: vec.Vec3, radius: f32, mass: f32) void {
    var def = b3.b3DefaultShapeDef();
    def.density = mass / @max(sphereVolume(radius), 1e-9);
    const sphere = b3.b3Sphere{ .center = .{ .x = center.x, .y = center.y, .z = center.z }, .radius = radius };
    _ = b3.b3CreateSphereShape(id, &def, &sphere);
}

fn scaleVec(v: anytype, k: f32) @TypeOf(v) {
    return .{ .x = v.x * k, .y = v.y * k, .z = v.z * k };
}

fn setMass(id: b3.b3BodyId, mass: f32) void {
    var md = b3.b3Body_GetMassData(id);
    if (md.mass <= 0 or mass <= 0) return;
    const ratio = mass / md.mass;
    md.mass = mass;
    md.inertia.cx = scaleVec(md.inertia.cx, ratio);
    md.inertia.cy = scaleVec(md.inertia.cy, ratio);
    md.inertia.cz = scaleVec(md.inertia.cz, ratio);
    b3.b3Body_SetMassData(id, md);
}

fn makeJoint(
    world: b3.b3WorldId,
    a: b3.b3BodyId,
    b: b3.b3BodyId,
    anchor_a: vec.Vec3,
    anchor_b: vec.Vec3,
    frame_a: vec.Quat,
    frame_b: vec.Quat,
    kind: usize,
    cfg: config.Config,
) b3.b3JointId {
    var def = b3.b3DefaultRevoluteJointDef();
    def.base.bodyIdA = a;
    def.base.bodyIdB = b;
    def.base.localFrameA = .{
        .p = .{ .x = anchor_a.x, .y = anchor_a.y, .z = anchor_a.z },
        .q = toB3(frame_a),
    };
    def.base.localFrameB = .{
        .p = .{ .x = anchor_b.x, .y = anchor_b.y, .z = anchor_b.z },
        .q = toB3(frame_b),
    };
    const lim = default_delta_limits[kind];
    def.enableLimit = true;
    def.enableSpring = false;
    def.lowerAngle = lim.angle_min;
    def.upperAngle = lim.angle_max;
    def.enableMotor = true;
    def.maxMotorTorque = cfg.servo.stall_torque;
    def.motorSpeed = 0;
    const jid = b3.b3CreateRevoluteJoint(world, &def);
    b3.b3Joint_SetConstraintTuning(jid, 240.0, 1.0);
    return jid;
}

fn toB3(q: vec.Quat) b3.b3Quat {
    return .{ .v = .{ .x = q.x, .y = q.y, .z = q.z }, .s = q.w };
}

test "world builds 18 joints and steps without NaN" {
    var w = try World.init(std.testing.allocator, config.default());
    defer w.deinit();
    for (0..240) |_| w.step(physics_dt);
    const p = w.bodyPose();
    try std.testing.expect(std.math.isFinite(p.pos.z));
    try std.testing.expect(p.pos.z > -0.5);
}

test "robot stands on its feet" {
    var w = try World.init(std.testing.allocator, config.default());
    defer w.deinit();
    for (0..480) |_| w.step(physics_dt);
    const p = w.bodyPose();
    try std.testing.expect(p.pos.z > 0.06);
    try std.testing.expect(p.pos.z < 0.12);
    try std.testing.expect(@abs(p.yaw) < 0.05);
    for (0..6) |i| try std.testing.expect(w.footPos(i).z > -0.01);
}

test "dead servos drop the body" {
    var w = try World.init(std.testing.allocator, config.default());
    defer w.deinit();
    for (0..240) |_| w.step(physics_dt);
    const standing = w.bodyPos().z;
    for (0..config.SERVO_COUNT) |i| w.setStallTorque(i, 0.0);
    for (0..480) |_| w.step(physics_dt);
    try std.testing.expect(w.bodyPos().z < standing - 0.02);
}

test "mass change keeps the body out of the ground" {
    var w = try World.init(std.testing.allocator, config.default());
    defer w.deinit();
    var cfg = config.default();
    cfg.mass.battery *= 3.0;
    w.applyMass(cfg);
    for (0..240) |_| w.step(physics_dt);
    try std.testing.expect(w.bodyPose().pos.z > 0.0);
}

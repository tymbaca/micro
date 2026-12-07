const std = @import("std");
const b3 = @import("box3d");

const config = @import("hexapod").config;
const vec = @import("hexapod").vec;
const body_mod = @import("hexapod").body;
const leg_mod = @import("hexapod").leg;
const servo_model = @import("servo_model.zig");

pub const ground_friction: f32 = 1.5;
pub const body_height: f32 = 0.080;
pub const default_stand: f32 = 0.06;
pub const physics_dt: f32 = 1.0 / 240.0;
pub const substeps: c_int = 16;
/// box3d сообщает угол сочленения вдвое больше фактического поворота тела.
pub const angle_scale: f32 = 1.0;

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
    /// Вынос лапы от точки крепления в стойке, м.
    stand: f32 = default_stand,
    body_id: b3.b3BodyId,
    ground_id: b3.b3BodyId,
    legs: [6]LegBodies,
    joints: [config.SERVO_COUNT]b3.b3JointId,
    sign: [config.SERVO_COUNT]f32,
    targets: [config.SERVO_COUNT]f32 = @splat(0),
    /// Последние углы, которые реально ушли в моторы.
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
            .sign = undefined,
        };

        self.ground_id = makeGround(world_id);
        self.body_id = makeBody(world_id, b3.b3_dynamicBody, .{ .x = 0, .y = 0, .z = body_height }, 0);
        addCapsule(self.body_id, .{ .x = -0.045 }, .{ .x = 0.045 }, 0.03, cfg.mass.body);

        const attach = body_mod.attachPoints(cfg.body_radius);
        for (0..6) |i| {
            const g = cfg.legs[i];
            const yaw = attach[i].yaw;
            const dir = vec.Vec3{ .x = @cos(yaw), .y = @sin(yaw) };
            const base = vec.Vec3{ .x = attach[i].local.x, .y = attach[i].local.y, .z = body_height };

            const coxa = makeBody(world_id, b3.b3_dynamicBody, base, yaw);
            addCapsule(coxa, .{}, .{ .x = g.coxa }, 0.006, cfg.mass.link_coxa);

            const femur = makeBody(world_id, b3.b3_dynamicBody, base.add(dir.scale(g.coxa)), yaw);
            addCapsule(femur, .{}, .{ .x = g.femur }, 0.006, cfg.mass.link_femur);

            const tibia = makeBody(world_id, b3.b3_dynamicBody, base.add(dir.scale(g.coxa + g.femur)), yaw);
            addCapsule(tibia, .{}, .{ .x = g.tibia }, 0.005, cfg.mass.link_tibia);
            addSphere(tibia, .{ .x = g.tibia }, g.foot_radius, cfg.mass.foot);

            const jc = makeJoint(world_id, self.body_id, coxa, .{ .x = attach[i].local.x, .y = attach[i].local.y, .z = 0 }, .{}, 0, -yaw, cfg);
            const jf = makeJoint(world_id, coxa, femur, .{ .x = g.coxa }, .{}, -std.math.pi / 2.0, 0, cfg);
            const jt = makeJoint(world_id, femur, tibia, .{ .x = g.femur }, .{}, -std.math.pi / 2.0, 0, cfg);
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
            self.sign[i * 3 + 0] = 1;
            self.sign[i * 3 + 1] = -1;
            self.sign[i * 3 + 2] = -1;
        }

        self.targets = self.standingTargets(0.003);
        self.warmup(180);
        return self;
    }

    pub fn deinit(self: *World) void {
        b3.b3DestroyWorld(self.world_id);
        self.* = undefined;
    }

    /// Углы IK, при которых лапы стоят на земле под корпусом.
    pub fn standingTargets(self: *const World, foot_z: f32) [config.SERVO_COUNT]f32 {
        var out: [config.SERVO_COUNT]f32 = @splat(0);
        const attach = body_mod.attachPoints(self.cfg.body_radius);
        const pose = body_mod.Pose{ .pos = .{ .z = body_height } };
        for (0..6) |i| {
            const a = attach[i].yaw;
            const foot = vec.Vec3{
                .x = attach[i].local.x + @cos(a) * self.stand,
                .y = attach[i].local.y + @sin(a) * self.stand,
                .z = foot_z,
            };
            const p_leg = body_mod.legToLocal(pose, attach[i], foot);
            const leg = leg_mod.Leg{ .geom = self.cfg.legs[i], .limits = self.cfg.limits };
            const res = leg.inverse(p_leg);
            out[i * 3 + 0] = res.joints.yaw;
            out[i * 3 + 1] = res.joints.pitch;
            out[i * 3 + 2] = res.joints.knee;
        }
        return out;
    }

    pub fn setTargets(self: *World, targets: *const [config.SERVO_COUNT]f32) void {
        self.targets = targets.*;
    }

    /// Прогнать сервы в целевую позу без гравитации: робот не должны падать
    /// из начальной прямой стойки в момент появления веса.
    pub fn warmup(self: *World, steps: usize) void {
        b3.b3World_SetGravity(self.world_id, .{ .x = 0, .y = 0, .z = 0 });
        for (0..steps) |_| self.step(physics_dt);
        b3.b3World_SetGravity(self.world_id, .{ .x = 0, .y = 0, .z = -9.81 });
    }

    pub fn setStallTorque(self: *World, index: usize, nm: f32) void {
        self.stall_override[index] = nm;
        self.wake();
    }

    /// box3d усыпляет стоящие тела; после смены параметров их надо будить.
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
            const angle = b3.b3RevoluteJoint_GetAngle(self.joints[i]);
            const target = self.targets[i] * self.sign[i] * angle_scale;
            var spec = self.cfg.servo;
            if (self.stall_override[i]) |torque| spec.stall_torque = torque;
            servo_model.command(self.joints[i], angle, target, spec);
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

    /// Угол сочленения в конвенции IK.
    pub fn jointAngle(self: *const World, index: usize) f32 {
        return b3.b3RevoluteJoint_GetAngle(self.joints[index]) / angle_scale * self.sign[index];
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
        setMass(self.body_id, cfg.mass.body);
        for (0..6) |i| {
            setMass(self.legs[i].coxa, cfg.mass.link_coxa);
            setMass(self.legs[i].femur, cfg.mass.link_femur);
            setMass(self.legs[i].tibia, cfg.mass.link_tibia + cfg.mass.foot);
        }
        b3.b3Body_SetAwake(self.body_id, true);
    }
};

fn makeGround(world: b3.b3WorldId) b3.b3BodyId {
    const id = makeBody(world, b3.b3_staticBody, .{ .x = 0, .y = 0, .z = -20 }, 0);
    const def = b3.b3DefaultShapeDef();
    const sphere = b3.b3Sphere{ .center = .{}, .radius = 20 };
    const shape = b3.b3CreateSphereShape(id, &def, &sphere);
    b3.b3Shape_SetFriction(shape, ground_friction);
    return id;
}

fn makeBody(world: b3.b3WorldId, kind: c_uint, pos: vec.Vec3, yaw: f32) b3.b3BodyId {
    var def = b3.b3DefaultBodyDef();
    def.type = kind;
    def.position = .{ .x = pos.x, .y = pos.y, .z = pos.z };
    def.rotation = .{ .v = .{ .x = 0, .y = 0, .z = @sin(yaw * 0.5) }, .s = @cos(yaw * 0.5) };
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
    rot_x: f32,
    yaw_a: f32,
    cfg: config.Config,
) b3.b3JointId {
    var def = b3.b3DefaultRevoluteJointDef();
    def.base.bodyIdA = a;
    def.base.bodyIdB = b;
    def.base.localFrameA = .{
        .p = .{ .x = anchor_a.x, .y = anchor_a.y, .z = anchor_a.z },
        .q = axisAngleX(rot_x),
    };
    def.base.localFrameB = .{
        .p = .{ .x = anchor_b.x, .y = anchor_b.y, .z = anchor_b.z },
        .q = quatMul(axisAngleZ(yaw_a), axisAngleX(rot_x)),
    };
    def.enableLimit = true;
    def.enableSpring = false;
    def.lowerAngle = @max(cfg.limits.angle_min * angle_scale, -0.98 * std.math.pi);
    def.upperAngle = @min(cfg.limits.angle_max * angle_scale, 0.98 * std.math.pi);
    def.enableMotor = true;
    def.maxMotorTorque = cfg.servo.stall_torque;
    def.motorSpeed = 0;
    const jid = b3.b3CreateRevoluteJoint(world, &def);
    b3.b3Joint_SetConstraintTuning(jid, 60.0, 1.0);
    return jid;
}

fn axisAngleZ(angle: f32) b3.b3Quat {
    return .{ .v = .{ .x = 0, .y = 0, .z = @sin(angle * 0.5) }, .s = @cos(angle * 0.5) };
}

fn quatMul(a: b3.b3Quat, b: b3.b3Quat) b3.b3Quat {
    return .{
        .v = .{
            .x = a.s * b.v.x + a.v.x * b.s + a.v.y * b.v.z - a.v.z * b.v.y,
            .y = a.s * b.v.y - a.v.x * b.v.z + a.v.y * b.s + a.v.z * b.v.x,
            .z = a.s * b.v.z + a.v.x * b.v.y - a.v.y * b.v.x + a.v.z * b.s,
        },
        .s = a.s * b.s - a.v.x * b.v.x - a.v.y * b.v.y - a.v.z * b.v.z,
    };
}

fn axisAngleX(angle: f32) b3.b3Quat {
    return .{ .v = .{ .x = @sin(angle * 0.5), .y = 0, .z = 0 }, .s = @cos(angle * 0.5) };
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
    try std.testing.expect(p.pos.z > 0.05);
    try std.testing.expect(p.pos.z < 0.12);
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

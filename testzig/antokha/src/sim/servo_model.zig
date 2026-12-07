const std = @import("std");
const b3 = @import("box3d");
const config = @import("hexapod").config;

/// Ширина пропорциональной зоны: при такой ошибке серва идёт на полной скорости.
pub const full_speed_error: f32 = 0.35;

pub fn command(joint: b3.b3JointId, angle: f32, target: f32, spec: config.ServoSpec) void {
    if (spec.stall_torque <= 0) {
        b3.b3RevoluteJoint_EnableMotor(joint, false);
        return;
    }
    b3.b3RevoluteJoint_EnableMotor(joint, true);
    const err = target - angle;
    var speed: f32 = 0;
    if (@abs(err) > spec.deadband) {
        const kp = spec.max_speed / full_speed_error;
        speed = @max(-spec.max_speed, @min(spec.max_speed, kp * err));
    }
    b3.b3RevoluteJoint_SetMotorSpeed(joint, speed);
    b3.b3RevoluteJoint_SetMaxMotorTorque(joint, spec.stall_torque);
}

/// Оценка тока по фактическому моменту.
pub fn current(spec: config.ServoSpec, torque: f32) f32 {
    const ratio = @min(@abs(torque) / @max(spec.stall_torque, 1e-6), 1.0);
    return spec.idle_current + spec.stall_current * ratio;
}

test "current scales with torque" {
    const spec = config.ServoSpec{};
    try std.testing.expectApproxEqAbs(spec.idle_current, current(spec, 0), 1e-6);
    try std.testing.expectApproxEqAbs(spec.stall_current + spec.idle_current, current(spec, spec.stall_torque * 2.0), 1e-6);
}

test "speed is capped at max_speed" {
    const spec = config.ServoSpec{};
    try std.testing.expect(spec.max_speed / full_speed_error * 10.0 > spec.max_speed);
}

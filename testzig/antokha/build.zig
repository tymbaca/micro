const std = @import("std");

// Список исходников box3d (вендорнуто, меняется только вместе с обновлением).
const box3d_sources = [_][]const u8{
    "aabb.c",
    "arena_allocator.c",
    "bitset.c",
    "block_allocator.c",
    "body.c",
    "broad_phase.c",
    "capsule.c",
    "compound.c",
    "constraint_graph.c",
    "contact.c",
    "contact_solver.c",
    "convex_manifold.c",
    "core.c",
    "distance.c",
    "distance_joint.c",
    "dynamic_tree.c",
    "height_field.c",
    "hull.c",
    "id_pool.c",
    "island.c",
    "joint.c",
    "manifold.c",
    "math_functions.c",
    "mesh.c",
    "mesh_contact.c",
    "motion_lock_joint.c",
    "motor_joint.c",
    "mover.c",
    "mover_joint.c",
    "name_cache.c",
    "parallel_for.c",
    "parallel_joint.c",
    "physics_world.c",
    "pogo_joint.c",
    "prismatic_joint.c",
    "recording.c",
    "replay.c",
    "revolute_joint.c",
    "scheduler.c",
    "sensor.c",
    "shape.c",
    "simd.c",
    "solver.c",
    "solver_set.c",
    "sphere.c",
    "spherical_joint.c",
    "table.c",
    "timer.c",
    "tire_joint.c",
    "triangle_manifold.c",
    "types.c",
    "weld_joint.c",
    "wheel_joint.c",
    "wide4.c",
    "wide8.c",
    "world_snapshot.c",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core = b.createModule(.{
        .root_source_file = b.path("src/lib/hexapod/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const box3d = box3dModule(b, target, optimize);

    const raylib_dep = b.dependency("raylib_zig", .{ .target = target, .optimize = optimize });

    const exe = b.addExecutable(.{
        .name = "simulation",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/sim/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "hexapod", .module = core },
                .{ .name = "box3d", .module = box3d },
                .{ .name = "raylib", .module = raylib_dep.module("raylib") },
            },
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    const run_step = b.step("run", "Запустить симуляцию");
    run_step.dependOn(&run_cmd.step);

    const selftest_cmd = b.addRunArtifact(exe);
    selftest_cmd.addArg("--selftest");
    const selftest_step = b.step("selftest", "Открыть окно на один кадр");
    selftest_step.dependOn(&selftest_cmd.step);

    const tests = b.addTest(.{ .root_module = core });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Юнит-тесты ядра");
    test_step.dependOn(&run_tests.step);
}

fn box3dModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Module {
    const translate = b.addTranslateC(.{
        .root_source_file = b.path("vendor/box3d/include/box3d/box3d.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    translate.addIncludePath(b.path("vendor/box3d/include"));

    const mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "c", .module = translate.createModule() }},
    });
    mod.addIncludePath(b.path("vendor/box3d/include"));
    mod.addCSourceFiles(.{
        .root = b.path("vendor/box3d/src"),
        .files = &box3d_sources,
        .flags = &.{ "-std=c17", "-O2" },
    });
    return mod;
}

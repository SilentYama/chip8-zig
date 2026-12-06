//! Build script.
//!
//! `zig build` compiles the desktop frontend into `zig-out/bin`,
//! `zig build run -- <rom>` builds and runs it on a ROM,
//! `zig build test` runs the unit tests and the test ROM suite.

const std = @import("std");

pub fn build(b: *std.Build) void {
    // `-Dtarget=...` and `-Doptimize=...` on the command line; without them the
    // build targets the host machine in Debug mode, with all safety checks on.
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The emulation core is a module of its own, imported as `@import("chip8")`.
    // Keeping it apart means it compiles without any frontend code, so the
    // desktop frontend, a browser build and the tests all import the same core.
    const core = b.addModule("chip8", .{
        .root_source_file = b.path("src/core/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // libvaxis draws the terminal UI and reads the keyboard, key releases
    // included. Only the desktop frontend imports it; the core stays free of it.
    const vaxis = b.dependency("vaxis", .{
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "chip8",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/desktop/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "chip8", .module = core },
                .{ .name = "vaxis", .module = vaxis.module("vaxis") },
            },
        }),
    });
    // Copy the executable into the install prefix (`zig-out/` by default) as
    // part of the default step, the one a plain `zig build` runs.
    b.installArtifact(exe);

    // `zig build run -- <rom>`: install first, so the program runs from
    // `zig-out/bin` rather than from the cache, then forward everything after
    // `--` to it as command line arguments.
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the desktop frontend (pass the ROM path after --)");
    run_step.dependOn(&run_cmd.step);

    // `zig build test`: compile the `test` blocks of each module into a test
    // executable and run it. The desktop frontend has tests only for its
    // logic, such as the keypad; drawing is checked by running it.
    const core_tests = b.addTest(.{ .root_module = core });
    const desktop_tests = b.addTest(.{ .root_module = exe.root_module });
    const test_step = b.step("test", "Run the unit tests and the test ROM suite");
    test_step.dependOn(&b.addRunArtifact(core_tests).step);
    test_step.dependOn(&b.addRunArtifact(desktop_tests).step);

    // The test ROM suite runs Timendus' test ROMs on the core and compares
    // each final screen with a reference in `tests/screens/`.
    // `-Dupdate-screens` writes the screens into the references instead.
    const rom_suite_options = b.addOptions();
    rom_suite_options.addOption(bool, "update_screens", b.option(
        bool,
        "update-screens",
        "Write the test ROMs' final screens into tests/screens instead of comparing them",
    ) orelse false);
    const rom_suite = b.createModule(.{
        .root_source_file = b.path("tests/rom_suite.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "chip8", .module = core },
            .{ .name = "options", .module = rom_suite_options.createModule() },
        },
    });
    const rom_suite_tests = b.addTest(.{ .root_module = rom_suite });
    const run_rom_suite = b.addRunArtifact(rom_suite_tests);
    // The tests read the ROMs and references by paths from the project root.
    // Neither is a declared input of this step, so it must run every time
    // rather than be skipped as cached when the test binary is unchanged.
    run_rom_suite.setCwd(b.path("."));
    run_rom_suite.has_side_effects = true;
    test_step.dependOn(&run_rom_suite.step);

    // `zig build check`: type-check everything without producing a binary.
    // ZLS, the Zig language server, finds a step with this name and runs it on
    // every save, so the editor shows the compiler's own errors: on its own,
    // ZLS reports syntax errors but only part of the type errors.
    // The artifacts below are never installed or run: the build passes
    // `-fno-emit-bin` and stops after analysis, skipping the slow LLVM code
    // generation.
    const exe_check = b.addExecutable(.{ .name = "chip8", .root_module = exe.root_module });
    const core_tests_check = b.addTest(.{ .root_module = core });
    const desktop_tests_check = b.addTest(.{ .root_module = exe.root_module });
    const rom_suite_check = b.addTest(.{ .root_module = rom_suite });
    const check_step = b.step("check", "Check that the code compiles, without building it");
    check_step.dependOn(&exe_check.step);
    check_step.dependOn(&core_tests_check.step);
    check_step.dependOn(&desktop_tests_check.step);
    check_step.dependOn(&rom_suite_check.step);
}

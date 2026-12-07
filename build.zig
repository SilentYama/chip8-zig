//! Build script.
//!
//! `zig build` compiles the desktop frontend into `zig-out/bin`, with its
//! license and third-party notices in `zig-out/share/doc/chip8`,
//! `zig build run -- <rom>` builds and runs it on a ROM,
//! `zig build web` builds the browser page into `zig-out/web`,
//! `zig build test` runs the unit tests and the test ROM suite, and
//! `zig build check` only checks that the code compiles, for the editor.

const std = @import("std");

/// Declares the steps listed above; `zig build` runs the ones asked for.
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

    // The cartridges both frontends offer: the ROMs in `src/cartridges/` and
    // their list, with each game's platform, speed, quirks and colours.
    const cartridges = b.createModule(.{
        .root_source_file = b.path("src/cartridges/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "chip8", .module = core }},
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
                .{ .name = "cartridges", .module = cartridges },
                .{ .name = "vaxis", .module = vaxis.module("vaxis") },
            },
        }),
    });
    // Copy the executable into the install prefix (`zig-out/` by default) as
    // part of the default step, the one a plain `zig build` runs.
    b.installArtifact(exe);
    // The program has the Zig standard library, libvaxis and uucode compiled
    // in, whose licenses ask for their notices to go with every copy, so the
    // install puts this project's license and the third-party notices beside
    // it, in the folder where a Unix install keeps a program's documentation.
    b.installFile("LICENSE", "share/doc/chip8/LICENSE");
    b.installFile("THIRD-PARTY-NOTICES.md", "share/doc/chip8/THIRD-PARTY-NOTICES.md");

    // `zig build run -- <rom>`: install first, so the program runs from
    // `zig-out/bin` rather than from the cache, then forward everything after
    // `--` to it as command line arguments.
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the desktop frontend (pass the ROM path after --)");
    run_step.dependOn(&run_cmd.step);

    // `zig build web`: the browser frontend, the core compiled to WebAssembly
    // plus the page that drives it, installed together into `zig-out/web/`.
    // Browsers do not load WebAssembly into a page opened from a file, so
    // that folder is meant to be served: `py -m http.server -d zig-out/web`.
    const wasm_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    const web_module = b.createModule(.{
        .root_source_file = b.path("src/web/main.zig"),
        .target = wasm_target,
        .optimize = optimize,
        .imports = &.{
            // A module is built for one target, so the browser gets its own
            // instance of the core, from the same source.
            .{ .name = "chip8", .module = b.createModule(.{
                .root_source_file = b.path("src/core/root.zig"),
                .target = wasm_target,
                .optimize = optimize,
            }) },
        },
    });
    const web = addWasm(b, web_module);
    const web_step = b.step("web", "Build the browser frontend into zig-out/web (serve that folder to open it)");
    web_step.dependOn(&b.addInstallArtifact(web, .{ .dest_dir = .{ .override = .{ .custom = "web" } } }).step);
    web_step.dependOn(&b.addInstallDirectory(.{
        .source_dir = b.path("src/web"),
        .install_dir = .{ .custom = "web" },
        .install_subdir = "",
        .exclude_extensions = &.{".zig"},
    }).step);
    // The page fetches the cartridges' ROMs from `cartridges/` beside it, and
    // their list as JSON, which a tool writes from `src/cartridges/`. The tool
    // runs during the build, so it is built for the build machine, with a
    // core and a cartridge list of its own for that machine.
    web_step.dependOn(&b.addInstallDirectory(.{
        .source_dir = b.path("src/cartridges"),
        .install_dir = .{ .custom = "web" },
        .install_subdir = "cartridges",
        .include_extensions = &.{".ch8"},
    }).step);
    const host_core = b.createModule(.{
        .root_source_file = b.path("src/core/root.zig"),
        .target = b.graph.host,
    });
    const cartridges_json = b.addExecutable(.{
        .name = "cartridges-json",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/web/cartridges_json.zig"),
            .target = b.graph.host,
            .imports = &.{
                .{ .name = "chip8", .module = host_core },
                .{ .name = "cartridges", .module = b.createModule(.{
                    .root_source_file = b.path("src/cartridges/root.zig"),
                    .target = b.graph.host,
                    .imports = &.{.{ .name = "chip8", .module = host_core }},
                }) },
            },
        }),
    });
    const cartridge_list = b.addRunArtifact(cartridges_json).addOutputFileArg("cartridges.json");
    web_step.dependOn(&b.addInstallFile(cartridge_list, "web/cartridges.json").step);
    // The page ships the Zig standard library compiled into its module, and
    // fonts, so its license and the third-party notices go with it, as plain
    // text a browser shows rather than downloads.
    web_step.dependOn(&b.addInstallFile(b.path("LICENSE"), "web/LICENSE.txt").step);
    // The notices are not plain ASCII (the Unicode license has a copyright
    // sign), and a server that sends text/plain without a charset, such as
    // Python's http.server, leaves the browser to guess the encoding, which
    // garbles them. A UTF-8 byte order mark in front settles it in every
    // browser. `@embedFile` makes the build script recompile whenever the
    // notices change, so this copy never goes stale.
    const notices = b.addWriteFiles().add("THIRD-PARTY-NOTICES.txt", "\u{FEFF}" ++ @embedFile("THIRD-PARTY-NOTICES.md"));
    web_step.dependOn(&b.addInstallFile(notices, "web/THIRD-PARTY-NOTICES.txt").step);

    // `zig build test`: compile the `test` blocks of each module into a test
    // executable and run it. The desktop frontend has tests only for its
    // logic, such as the keypad; drawing is checked by running it.
    const core_tests = b.addTest(.{ .root_module = core });
    const desktop_tests = b.addTest(.{ .root_module = exe.root_module });
    const cartridges_tests = b.addTest(.{ .root_module = cartridges });
    const test_step = b.step("test", "Run the unit tests and the test ROM suite");
    test_step.dependOn(&b.addRunArtifact(core_tests).step);
    test_step.dependOn(&b.addRunArtifact(desktop_tests).step);
    // Among them, each cartridge plays a while on the core with its quirks.
    test_step.dependOn(&b.addRunArtifact(cartridges_tests).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = cartridges_json.root_module })).step);

    // The page's attract screen is a CHIP-8 program built in Zig. The page's
    // module is wasm32, so the program's test runs it on a native core.
    const attract = b.createModule(.{
        .root_source_file = b.path("src/web/attract.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "chip8", .module = core }},
    });
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = attract })).step);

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
    check_step.dependOn(&b.addTest(.{ .root_module = attract }).step);
    check_step.dependOn(&b.addTest(.{ .root_module = cartridges }).step);
    check_step.dependOn(&b.addTest(.{ .root_module = cartridges_json.root_module }).step);
    check_step.dependOn(&addWasm(b, web_module).step);
}

/// The browser frontend as a WebAssembly module. It has no `main`: the page
/// calls its exported functions instead, and `rdynamic` keeps every
/// `export fn` among the module's exports.
fn addWasm(b: *std.Build, root_module: *std.Build.Module) *std.Build.Step.Compile {
    const wasm = b.addExecutable(.{ .name = "chip8", .root_module = root_module });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    return wasm;
}

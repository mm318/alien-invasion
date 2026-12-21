// © 2024 Carl Åstholm
// SPDX-License-Identifier: MIT

const std = @import("std");
const builtin = @import("builtin");

const emsdk_version = "7.0.5";

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const game_mod = b.createModule(.{
        .root_source_file = b.path("src/game.zig"),
        .target = target,
        .optimize = optimize,
    });

    const emsdk = b.dependency("emsdk", .{});

    const install_sdk = sdkCommand(b, emsdk);
    install_sdk.addArgs(&.{ "install", emsdk_version });
    const activate_sdk = sdkCommand(b, emsdk);
    activate_sdk.addArgs(&.{ "activate", emsdk_version });
    activate_sdk.step.dependOn(&install_sdk.step);
    b.step("install-emsdk", "Install Emscripten " ++ emsdk_version).dependOn(&activate_sdk.step);

    if (target.result.os.tag == .emscripten) return buildWeb(b, emsdk, target, optimize, game_mod);

    const app_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    app_mod.addImport("game", game_mod);
    addAssets(b, app_mod);
    const app_exe = b.addExecutable(.{
        .name = "alien-invasion",
        .root_module = app_mod,
        .use_llvm = true,
        .use_lld = true,
    });

    const sdl_dep = b.dependency("sdl", .{
        .target = target,
        .optimize = optimize,
    });
    const sdl_lib = sdl_dep.artifact("SDL3");
    app_mod.linkLibrary(sdl_lib);

    const translator = b.addTranslateC(.{
        .root_source_file = b.addWriteFiles().add("c.h",
            \\#define SDL_DISABLE_OLD_NAMES
            \\#include <SDL3/SDL.h>
            \\#include <SDL3/SDL_revision.h>
            \\#define SDL_MAIN_HANDLED
            \\#include <SDL3/SDL_main.h>
        ),
        .target = target,
        .optimize = optimize,
    });
    translator.addIncludePath(sdl_lib.getEmittedIncludeTree());
    const c_mod = translator.createModule();
    app_mod.addImport("c", c_mod);

    const draw_mod = b.createModule(.{
        .root_source_file = b.path("src/draw.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    addAssets(b, draw_mod);
    draw_mod.addImport("game", game_mod);
    draw_mod.addImport("c", c_mod);

    const test_mod = b.createModule(.{
        .root_source_file = b.path("tests/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    test_mod.addImport("game", game_mod);
    test_mod.addImport("draw", draw_mod);
    test_mod.addImport("c", c_mod);
    test_mod.linkLibrary(sdl_lib);

    const tests = b.addTest(.{
        .root_module = test_mod,
        .use_llvm = true,
        .use_lld = true,
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.setCwd(b.path("."));
    b.step("test", "Run simulation and rendering regression tests").dependOn(&run_tests.step);

    b.installArtifact(app_exe);

    const run_app = b.addRunArtifact(app_exe);
    run_app.addPassthruArgs();
    run_app.step.dependOn(b.getInstallStep());

    const run = b.step("run", "Run the app");
    run.dependOn(&run_app.step);
}

fn buildWeb(
    b: *std.Build,
    emsdk: *std.Build.Dependency,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    game_mod: *std.Build.Module,
) void {
    const system_include_path = b.option(
        std.Build.LazyPath,
        "system_include_path",
        "System header search path for cross-compiling",
    ) orelse emsdk.path("upstream/emscripten/cache/sysroot/include");
    const lto: ?std.zig.LtoMode = if (optimize != .debug) .full else null;

    const app_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    app_mod.addImport("game", game_mod);
    addAssets(b, app_mod);
    const app_lib = b.addLibrary(.{
        .linkage = .static,
        .name = "alien-invasion",
        .root_module = app_mod,
        .use_llvm = true,
    });
    app_lib.lto = lto;

    app_mod.addSystemIncludePath(system_include_path);

    const sdl_dep = b.dependency("sdl", .{
        .target = target,
        .optimize = optimize,
        .system_include_path = system_include_path,
        .lto = lto,
    });
    const sdl_lib = sdl_dep.artifact("SDL3");
    app_mod.linkLibrary(sdl_lib);

    const translator = b.addTranslateC(.{
        .root_source_file = b.addWriteFiles().add("c.h",
            \\#define SDL_DISABLE_OLD_NAMES
            \\#include <SDL3/SDL.h>
            \\#include <SDL3/SDL_revision.h>
            \\#define SDL_MAIN_HANDLED
            \\#include <SDL3/SDL_main.h>
        ),
        .target = target,
        .optimize = optimize,
    });
    translator.addSystemIncludePath(system_include_path);
    translator.addIncludePath(sdl_lib.getEmittedIncludeTree());
    app_mod.addImport("c", translator.createModule());

    const run_emcc = b.addRunFile(emTool(b, emsdk, "emcc"));

    // Pass 'app_lib' and any static libraries or object files it links with as input files.
    // 'app_lib.getCompileDependencies()' will always return 'app_lib' as the first element.
    for (app_lib.getCompileDependencies(false)) |artifact| {
        if (artifact.isStaticLibrary() or artifact.kind == .obj) {
            run_emcc.addArtifactArg(artifact);
        }
    }

    if (target.result.cpu.arch == .wasm64) {
        run_emcc.addArg("-sMEMORY64");
    }

    run_emcc.addArgs(switch (optimize) {
        .debug => &.{
            "-O0",
            // Preserve DWARF debug information.
            "-g",
            // Use UBSan (full runtime).
            "-fsanitize=undefined",
        },
        .safe => &.{
            "-O3",
            // Use UBSan (minimal runtime).
            "-fsanitize=undefined",
            "-fsanitize-minimal-runtime",
        },
        .fast => &.{
            "-O3",
        },
        .small => &.{
            "-Oz",
        },
    });

    if (optimize != .debug) {
        // Perform link time optimization.
        run_emcc.addArg("-flto");
        // Minify JavaScript code.
        run_emcc.addArgs(&.{ "--closure", "1" });
    }

    run_emcc.addArgs(&.{ "-sALLOW_MEMORY_GROWTH=1", "-sSTACK_SIZE=1048576" });
    run_emcc.addPrefixedFileArg("--shell-file=", b.path("web_assets/shell.html"));

    // Configure log output.
    run_emcc.addArg("--pre-js");
    run_emcc.addFileArg(b.addWriteFiles().add("pre.js", (
        // Display messages printed to stderr.
        \\Module['printErr'] ??= Module['print'];
        // Disable ANSI escape sequences.
        \\Module['preRun'] = () => ENV['NO_COLOR'] = '1';
    )));

    run_emcc.addArg("-o");
    const app_html = run_emcc.addOutputFileArg("index.html");

    b.getInstallStep().dependOn(&b.addInstallDirectory(.{
        .source_dir = app_html.dirname(),
        .install_dir = .{ .custom = "web" },
        .install_subdir = "",
    }).step);
    b.installFile("web_assets/coi-serviceworker.js", "web/coi-serviceworker.js");

    const run_app = b.addRunFile(emTool(b, emsdk, "emrun"));
    run_app.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web/index.html" } });
    run_app.addPassthruArgs();
    run_app.step.dependOn(b.getInstallStep());
    b.step("run", "Run the app in a browser").dependOn(&run_app.step);
}

fn addAssets(b: *std.Build, app_mod: *std.Build.Module) void {
    app_mod.addAnonymousImport("data", .{ .root_source_file = b.path("assets/data.zig") });
}

fn emTool(b: *std.Build, emsdk: *std.Build.Dependency, name: []const u8) std.Build.LazyPath {
    const suffix = if (builtin.os.tag == .windows) ".bat" else "";
    return emsdk.path(b.fmt("upstream/emscripten/{s}{s}", .{ name, suffix }));
}

fn sdkCommand(b: *std.Build, emsdk: *std.Build.Dependency) *std.Build.Step.Run {
    if (builtin.os.tag == .windows) return b.addRunFile(emsdk.path("emsdk.bat"));
    const run = b.addSystemCommand(&.{"bash"});
    run.addFileArg(emsdk.path("emsdk"));
    return run;
}

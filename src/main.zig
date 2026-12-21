// SDL callback integration follows Carl Åstholm's Breakout example.
// © 2024 Carl Åstholm. SPDX-License-Identifier: MIT
const std = @import("std");
const c = @import("c");
const sim = @import("game");
const draw = @import("draw.zig");
const mixer = @import("audio.zig");

const allocator = std.heap.c_allocator;

const App = struct {
    window: ?*c.SDL_Window = null,
    renderer: ?*c.SDL_Renderer = null,
    drawing: ?draw.Renderer = null,
    audio: mixer.Audio = .{},
    game: sim.Game = undefined,

    keys: [512]bool = @splat(false),
    gamepad: ?*c.SDL_Gamepad = null,

    last: u64 = 0,
    accumulator: f64 = 0,
    frames: u32 = 0,

    smoke_frames: u32 = 0,
    autoplay: bool = false,
    screenshot: ?[*:0]const u8 = null,

    fullscreen: bool = false,
    show_controls: bool = false,
    return_phase: sim.Phase = .title,

    highscore_file: [1024]u8 = undefined,
    highscore_path: ?[:0]u8 = null,
    saved_highscore: u32 = 0,
};

fn sdlAppInit(state: *?*anyopaque, _: [][*:0]u8) !c.SDL_AppResult {
    c.SDL_SetMainReady();
    if (!c.SDL_SetAppMetadata(
        "Alien Invasion Resurrected",
        "0.1.0",
        "org.alien-invasion.zig",
    )) return error.SdlError;
    if (!c.SDL_Init(c.SDL_INIT_VIDEO | c.SDL_INIT_GAMEPAD)) return error.SdlError;

    const a = try allocator.create(App);
    a.* = .{};
    state.* = a;
    a.game = sim.Game.init(@truncate(c.SDL_GetPerformanceCounter()));

    a.window = c.SDL_CreateWindow(
        "Alien Invasion Resurrected",
        sim.width * 2,
        sim.height * 2,
        c.SDL_WINDOW_RESIZABLE,
    ) orelse return error.SdlError;
    const aspect: f32 = @as(f32, sim.width) / @as(f32, sim.height);
    _ = c.SDL_SetWindowAspectRatio(a.window, aspect, aspect);
    a.renderer = c.SDL_CreateRenderer(a.window, null) orelse return error.SdlError;
    if (!c.SDL_SetRenderLogicalPresentation(
        a.renderer,
        sim.width,
        sim.height,
        c.SDL_LOGICAL_PRESENTATION_LETTERBOX,
    )) return error.SdlError;
    _ = c.SDL_SetRenderVSync(a.renderer, 1);
    a.drawing = try draw.Renderer.init(a.renderer.?);

    if (c.SDL_InitSubSystem(c.SDL_INIT_AUDIO)) a.audio = mixer.Audio.init() catch blk: {
        std.log.warn("Audio unavailable: {s}", .{c.SDL_GetError()});
        break :blk .{};
    };

    if (c.SDL_getenv("ALIEN_SMOKE_FRAMES")) |v|
        a.smoke_frames = std.fmt.parseInt(u32, std.mem.span(v), 10) catch 0;
    a.autoplay = c.SDL_getenv("ALIEN_AUTOPLAY") != null;
    a.screenshot = c.SDL_getenv("ALIEN_SCREENSHOT");

    // SDL's native preference directory is optional, including in a browser.
    if (c.SDL_getenv("ALIEN_NO_SAVE") == null)
        if (c.SDL_GetPrefPath("DGSoftware", "AlienInvasionZig")) |path| {
            defer c.SDL_free(path);
            a.highscore_path = std.fmt.bufPrintSentinel(
                &a.highscore_file,
                "{s}highscore.txt",
                .{std.mem.span(path)},
                0,
            ) catch null;
            if (a.highscore_path) |p| {
                var len: usize = 0;
                if (c.SDL_LoadFile(p.ptr, &len)) |bytes| {
                    defer c.SDL_free(bytes);
                    const s: [*]const u8 = @ptrCast(bytes);
                    a.game.highscore = std.fmt.parseInt(
                        u32,
                        std.mem.trim(u8, s[0..len], "\r\n "),
                        10,
                    ) catch 0;
                }
            }
        };

    a.saved_highscore = a.game.highscore;
    if (a.autoplay) a.game.start();
    a.last = c.SDL_GetTicksNS();

    std.log.info(
        "Alien Invasion ready: SDL {d}, renderer {s}",
        .{ c.SDL_GetVersion(), c.SDL_GetRendererName(a.renderer) },
    );
    return c.SDL_APP_CONTINUE;
}

fn held(a: *const App, key: c_uint) bool {
    return key < a.keys.len and a.keys[key];
}

fn pad(a: *const App, button: c.SDL_GamepadButton) bool {
    return if (a.gamepad) |g| c.SDL_GetGamepadButton(g, button) else false;
}

fn input(a: *const App) sim.Input {
    const axis = if (a.gamepad) |g| c.SDL_GetGamepadAxis(g, c.SDL_GAMEPAD_AXIS_LEFTX) else 0;
    return .{
        .left = held(a, c.SDL_SCANCODE_LEFT) or held(a, c.SDL_SCANCODE_J) or
            axis < -10000 or pad(a, c.SDL_GAMEPAD_BUTTON_DPAD_LEFT),
        .right = held(a, c.SDL_SCANCODE_RIGHT) or held(a, c.SDL_SCANCODE_L) or
            axis > 10000 or pad(a, c.SDL_GAMEPAD_BUTTON_DPAD_RIGHT),
        .shield = held(a, c.SDL_SCANCODE_UP) or held(a, c.SDL_SCANCODE_I) or
            pad(a, c.SDL_GAMEPAD_BUTTON_DPAD_UP),
        .teleport = held(a, c.SDL_SCANCODE_DOWN) or held(a, c.SDL_SCANCODE_K) or
            pad(a, c.SDL_GAMEPAD_BUTTON_DPAD_DOWN),
        .blaster = held(a, c.SDL_SCANCODE_SPACE) or pad(a, c.SDL_GAMEPAD_BUTTON_SOUTH),
        .missile = held(a, c.SDL_SCANCODE_W) or pad(a, c.SDL_GAMEPAD_BUTTON_NORTH),
        .cluster = held(a, c.SDL_SCANCODE_D) or pad(a, c.SDL_GAMEPAD_BUTTON_EAST),
        .laser = held(a, c.SDL_SCANCODE_A) or pad(a, c.SDL_GAMEPAD_BUTTON_WEST),
    };
}

fn saveHighscore(a: *App) void {
    if (a.game.highscore == a.saved_highscore) return;

    if (a.highscore_path) |p| {
        var buf: [32]u8 = undefined;
        const s = std.fmt.bufPrint(&buf, "{d}\n", .{a.game.highscore}) catch return;
        if (c.SDL_SaveFile(p.ptr, s.ptr, s.len)) a.saved_highscore = a.game.highscore;
    }
}

fn sdlAppIterate(state: ?*anyopaque) !c.SDL_AppResult {
    const a: *App = @ptrCast(@alignCast(state.?));
    const now = c.SDL_GetTicksNS();
    a.accumulator += @min(0.25, @as(f64, @floatFromInt(now - a.last)) / 1e9);
    a.last = now;

    while (a.accumulator >= 1.0 / @as(f64, sim.tick_rate)) : (a.accumulator -= 1.0 / @as(f64, sim.tick_rate)) {
        var in = input(a);
        if (a.autoplay) in = .{
            .left = a.game.tick % 100 < 50,
            .right = a.game.tick % 100 >= 50,
            .blaster = true,
            .missile = a.game.tick % 60 == 0,
            .laser = a.game.tick % 80 == 0,
            .cluster = a.game.tick % 35 == 0,
            .shield = a.game.tick % 160 > 140,
            .teleport = a.game.tick % 180 == 0,
        };
        a.game.step(in);
    }

    a.audio.update(&a.game);
    if (a.drawing) |*d| d.render(&a.game);
    if (!c.SDL_RenderPresent(a.renderer)) return error.SdlError;

    a.frames += 1;
    if (a.frames % 260 == 0) saveHighscore(a);
    if (a.smoke_frames > 0 and a.frames >= a.smoke_frames) {
        if (a.screenshot) |path| if (c.SDL_RenderReadPixels(a.renderer, null)) |surface| {
            defer c.SDL_DestroySurface(surface);
            _ = c.SDL_SavePNG(surface, path);
        };
        std.log.info(
            "Smoke complete: {d} frames, tick {d}, score {d}, level {d}",
            .{
                a.frames,
                a.game.tick,
                a.game.score,
                a.game.level,
            },
        );
        return c.SDL_APP_SUCCESS;
    }

    c.SDL_Delay(1);
    return c.SDL_APP_CONTINUE;
}

fn toggleControls(a: *App) void {
    if (a.show_controls) {
        a.game.phase = a.return_phase;
        a.show_controls = false;
    } else {
        a.return_phase = a.game.phase;
        a.game.phase = .controls;
        a.show_controls = true;
    }
    a.keys = @splat(false);
}

fn sdlAppEvent(state: ?*anyopaque, event: *c.SDL_Event) !c.SDL_AppResult {
    const a: *App = @ptrCast(@alignCast(state.?));

    switch (event.type) {
        c.SDL_EVENT_QUIT => return c.SDL_APP_SUCCESS,
        c.SDL_EVENT_WINDOW_FOCUS_LOST => {
            a.keys = @splat(false);
            if (a.game.phase == .playing) a.game.pause();
        },
        c.SDL_EVENT_KEY_DOWN, c.SDL_EVENT_KEY_UP => {
            const down = event.type == c.SDL_EVENT_KEY_DOWN;
            const key = event.key.scancode;
            if (key >= 0 and key < a.keys.len) a.keys[@intCast(key)] = down;
            if (!down or event.key.repeat) return c.SDL_APP_CONTINUE;

            if (key == c.SDL_SCANCODE_F11) {
                a.fullscreen = !a.fullscreen;
                _ = c.SDL_SetWindowFullscreen(a.window, a.fullscreen);
            } else if (key == c.SDL_SCANCODE_F1) {
                toggleControls(a);
            } else if (a.show_controls) {
                toggleControls(a);
            } else if (a.game.phase == .controls or
                a.game.phase == .title or
                a.game.phase == .game_over)
            {
                a.game.accept();
                a.keys = @splat(false);
            } else switch (key) {
                c.SDL_SCANCODE_P => a.game.pause(),
                c.SDL_SCANCODE_ESCAPE => {
                    a.game.pause();
                },
                c.SDL_SCANCODE_S => a.game.sound_on = !a.game.sound_on,
                else => if (a.game.phase == .paused) {
                    a.game.accept();
                },
            }
        },
        c.SDL_EVENT_GAMEPAD_ADDED => {
            if (a.gamepad == null) a.gamepad = c.SDL_OpenGamepad(event.gdevice.which);
        },
        c.SDL_EVENT_GAMEPAD_REMOVED => {
            if (a.gamepad) |p| {
                if (c.SDL_GetGamepadID(p) == event.gdevice.which) {
                    c.SDL_CloseGamepad(p);
                    a.gamepad = null;
                }
            }
        },
        c.SDL_EVENT_GAMEPAD_BUTTON_DOWN => {
            if (a.game.phase != .playing)
                a.game.accept()
            else if (event.gbutton.button == c.SDL_GAMEPAD_BUTTON_START)
                a.game.pause();
        },
        c.SDL_EVENT_MOUSE_BUTTON_DOWN => {
            if (a.game.phase == .controls or
                a.game.phase == .title or
                a.game.phase == .game_over) a.game.accept();
        },
        else => {},
    }
    return c.SDL_APP_CONTINUE;
}

fn sdlAppQuit(state: ?*anyopaque, result: anyerror!c.SDL_AppResult) void {
    _ = result catch |err| {
        std.log.err("{s}: {s}", .{ @errorName(err), c.SDL_GetError() });
    };

    if (state) |p| {
        const a: *App = @ptrCast(@alignCast(p));
        saveHighscore(a);
        a.audio.deinit();
        if (a.drawing) |*d| d.deinit();
        c.SDL_CloseGamepad(a.gamepad);
        c.SDL_DestroyRenderer(a.renderer);
        c.SDL_DestroyWindow(a.window);
        allocator.destroy(a);
    }
    c.SDL_Quit();
}

//#region SDL main callbacks boilerplate

pub fn main() !u8 {
    var empty_argv: [0:null]?[*:0]u8 = .{};
    const status: u8 = @truncate(@as(c_uint, @bitCast(c.SDL_RunApp(
        empty_argv.len,
        @ptrCast(&empty_argv),
        sdlMainC,
        null,
    ))));
    return app_err.load() orelse status;
}

fn sdlMainC(argc: c_int, argv: ?[*:null]?[*:0]u8) callconv(.c) c_int {
    return c.SDL_EnterAppMainCallbacks(
        argc,
        @ptrCast(argv),
        sdlAppInitC,
        sdlAppIterateC,
        sdlAppEventC,
        sdlAppQuitC,
    );
}

fn sdlAppInitC(
    appstate: ?*?*anyopaque,
    argc: c_int,
    argv: ?[*:null]?[*:0]u8,
) callconv(.c) c.SDL_AppResult {
    return sdlAppInit(
        appstate.?,
        @ptrCast(argv.?[0..@intCast(argc)]),
    ) catch |err| app_err.store(err);
}

fn sdlAppIterateC(appstate: ?*anyopaque) callconv(.c) c.SDL_AppResult {
    return sdlAppIterate(appstate) catch |err| app_err.store(err);
}

fn sdlAppEventC(appstate: ?*anyopaque, event: ?*c.SDL_Event) callconv(.c) c.SDL_AppResult {
    return sdlAppEvent(appstate, event.?) catch |err| app_err.store(err);
}

fn sdlAppQuitC(appstate: ?*anyopaque, result: c.SDL_AppResult) callconv(.c) void {
    sdlAppQuit(appstate, app_err.load() orelse result);
}

var app_err: ErrorStore = .{};

const ErrorStore = struct {
    const status_not_stored = 0;
    const status_storing = 1;
    const status_stored = 2;

    status: c.SDL_AtomicInt = .{ .value = status_not_stored },
    err: anyerror = undefined,
    trace_index: usize = undefined,
    trace_addrs: [32]usize = undefined,

    fn store(es: *ErrorStore, err: anyerror) c.SDL_AppResult {
        if (c.SDL_CompareAndSwapAtomicInt(&es.status, status_not_stored, status_storing)) {
            es.err = err;
            if (@errorReturnTrace()) |src_trace| {
                es.trace_index = src_trace.index;
                const len = @min(es.trace_addrs.len, src_trace.instruction_addresses.len);
                @memcpy(es.trace_addrs[0..len], src_trace.instruction_addresses[0..len]);
            }
            _ = c.SDL_SetAtomicInt(&es.status, status_stored);
        }
        return c.SDL_APP_FAILURE;
    }

    fn load(es: *ErrorStore) ?anyerror {
        if (c.SDL_GetAtomicInt(&es.status) != status_stored) return null;
        if (@errorReturnTrace()) |dst_trace| {
            dst_trace.index = es.trace_index;
            const len = @min(dst_trace.instruction_addresses.len, es.trace_addrs.len);
            @memcpy(dst_trace.instruction_addresses[0..len], es.trace_addrs[0..len]);
        }
        return es.err;
    }
};

//#endregion SDL main callbacks boilerplate

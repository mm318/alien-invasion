//! Deterministic screenshots and pixel assertions for the recovered draw rules.

const std = @import("std");
const c = @import("c");
const sim = @import("game");
const draw = @import("draw");

test "weapon, shield and debris rendering follow recovered draw rules" {
    if (!c.SDL_Init(0)) return error.SdlError;
    defer c.SDL_Quit();

    if (!c.SDL_CreateDirectory("zig-out/test-artifacts")) return error.SdlError;

    const surface = c.SDL_CreateSurface(
        sim.width * 2,
        sim.height * 2,
        c.SDL_PIXELFORMAT_RGBA32,
    ) orelse return error.SdlError;
    defer c.SDL_DestroySurface(surface);

    const renderer = c.SDL_CreateSoftwareRenderer(surface) orelse return error.SdlError;
    defer c.SDL_DestroyRenderer(renderer);

    if (!c.SDL_SetRenderLogicalPresentation(
        renderer,
        sim.width,
        sim.height,
        c.SDL_LOGICAL_PRESENTATION_LETTERBOX,
    )) return error.SdlError;

    var presentation = try draw.Renderer.init(renderer);
    defer presentation.deinit();

    var game = sim.Game.init(123);
    presentation.renderAt(&game, 0);
    if (!c.SDL_RenderPresent(renderer)) return error.SdlError;
    try expectBorder(surface);

    game.phase = .controls;
    presentation.renderAt(&game, 0);
    if (!c.SDL_RenderPresent(renderer)) return error.SdlError;
    try expectBorder(surface);

    game.phase = .paused;
    game.invincible = 0;
    game.shielding = true;
    for (&game.stars) |*s| s.* = .{ .x = 0, .y = 0, .speed = 1 };
    for (&game.aliens) |*a| a.dead = true;
    game.aliens[0] = .{
        .x = 250,
        .y = 100,
        .bullet = .{
            .x = 125,
            .y = 120,
            .active = true,
        },
    };
    game.bullets[0] = .{ .x = 100, .y = 120, .active = true };
    game.laser.shot = .{ .x = 180, .y = 100, .active = true };
    game.missile.shot = .{ .x = 230, .y = 100, .active = true };
    game.cluster.shot = .{ .x = 200, .y = 230, .active = true };
    game.cluster.detonating = true;
    game.cluster.diameter = 100;
    presentation.renderAt(&game, 0);
    if (!c.SDL_RenderPresent(renderer)) return error.SdlError;
    if (!c.SDL_SavePNG(
        surface,
        "zig-out/test-artifacts/presentation-even.png",
    )) return error.SdlError;

    try expectColor(surface, 100, 120, 0x00ff00); // blaster center
    try expectColor(surface, 98, 118, 0); // transparent corner of the round blaster
    try expectColor(surface, 125, 120, 0xff0000); // alien bullet center
    try expectColor(surface, 180, 120, 0xffeb04); // laser core
    try expectColor(surface, 179, 120, 0xff0000); // laser edge
    try expectColor(surface, 250, 120, 0x808080); // lock's vertical square edge
    try expectRegion(surface, 249, 229, 251, 231, 0xff0000); // cluster circumference
    try expectColor(surface, 200, 230, 0); // cluster is hollow
    try expectColor(surface, 232, 115, 0); // no invented missile exhaust spot
    try expectRegion(surface, 201, 315, 203, 319, 0x0000ff); // shield blue
    try expectRegion(surface, 229, 338, 231, 343, 0xffffff); // HUD ring uses opposite phase

    presentation.renderAt(&game, @divTrunc(@as(u64, 1_000_000_000), sim.tick_rate));
    try std.testing.expectEqual(@as(u64, 0), game.tick);
    if (!c.SDL_RenderPresent(renderer)) return error.SdlError;
    if (!c.SDL_SavePNG(
        surface,
        "zig-out/test-artifacts/presentation-odd.png",
    )) return error.SdlError;

    try expectRegion(surface, 201, 315, 203, 319, 0xffffff); // shield white
    try expectRegion(surface, 229, 338, 231, 343, 0x0000ff); // HUD ring blue

    // Isolated fragment samples distinguish the two effects and verify that
    // player RGB/alpha fading does not tint later sprites or bullets.
    game = sim.Game.init(17);
    game.phase = .paused;
    game.invincible = 0;
    for (&game.stars) |*star| star.* = .{ .x = 0, .y = 0, .speed = 1 };
    for (&game.aliens) |*alien| alien.dead = true;
    game.aliens[0] = .{ .x = 70, .y = 80, .explosion = 25 };
    game.enemy_particles = @splat(.{ .x = -1000, .y = -1000 });
    game.enemy_particles[0] = .{ .x = 50, .y = 180 };
    game.enemy_particles[1] = .{ .x = -3, .y = 180 };
    game.player_x = 260;
    game.player_particles = @splat(.{ .x = -1000, .y = -1000 });
    game.player_particles[0] = .{ .x = 300, .y = 180 };
    game.player_particles[1] = .{ .x = 403, .y = 180 };
    game.bullets[0] = .{ .x = 210, .y = 180, .active = true };
    for ([_]u32{ 50, 40, 30, 20, 10 }, [_]u32{ 255, 204, 153, 102, 51 }) |remaining, shade| {
        game.dying = remaining;
        presentation.renderAt(&game, 0);
        if (!c.SDL_RenderPresent(renderer)) return error.SdlError;
        try expectRegion(surface, 50, 180, 51, 181, 0xc96800);
        try expectColor(surface, -3, 180, 0xc96800); // enemy debris crosses playfield edge
        // Player debris crosses the playfield's right edge inside the cropped window.
        try expectGray(surface, 403, 180, @divTrunc(shade * shade, 255));
        try expectColor(surface, 48, 178, 0); // enemy fragment is a tiny diagonal, not a square
        try expectGray(surface, 300, 180, @divTrunc(shade * shade, 255));
        try expectColor(surface, 297, 177, 0); // player's fragment is round, diameter five
        try expectColor(surface, 210, 180, 0x00ff00); // alpha/color restored after debris
    }

    // Capture both effects after sixteen updates, cropped to the window border.
    game = sim.Game.init(17);
    game.start();
    game.entry = 0;
    for (&game.aliens) |*alien| alien.dead = true;
    game.aliens[0] = .{ .x = 90, .y = 110 };
    game.player_x = 260;
    game.explodeAlien(0);
    game.killPlayer();
    for (0..16) |_| game.step(.{});
    game.phase = .paused;
    presentation.renderAt(&game, 0);
    if (!c.SDL_RenderPresent(renderer)) return error.SdlError;
    if (!c.SDL_SavePNG(
        surface,
        "zig-out/test-artifacts/debris-comparison.png",
    )) return error.SdlError;

    std.log.info(
        "Presentation checks passed: original weapon colors, square lock, " ++
            "hollow cluster, no exhaust spot, blue/white shield flash, " ++
            "distinct enemy/player debris and fade bands",
        .{},
    );
}

fn pixel(surface: *c.SDL_Surface, x: f32, y: f32) u32 {
    const px: usize = @intFromFloat((5 + x) * 2);
    const py: usize = @intFromFloat((5 + y) * 2);
    const bytes: [*]const u8 = @ptrCast(surface.pixels.?);
    const offset = py * @as(usize, @intCast(surface.pitch)) + px * 4;
    return (@as(u32, bytes[offset]) << 16) | (@as(u32, bytes[offset + 1]) << 8) | bytes[offset + 2];
}

fn expectBorder(surface: *c.SDL_Surface) !void {
    // The outer border reaches every canvas edge, with no baked-in side bars.
    try std.testing.expect(pixel(surface, -5, 175) != 0);
    try std.testing.expect(pixel(surface, 404, 175) != 0);
    try std.testing.expect(pixel(surface, 200, -5) != 0);
    try std.testing.expect(pixel(surface, 200, 354) != 0);
}

fn expectColor(surface: *c.SDL_Surface, x: f32, y: f32, color: u32) !void {
    const actual = pixel(surface, x, y);
    if (actual != color) {
        std.log.err("At {d},{d}: expected #{x:0>6}, found #{x:0>6}", .{
            x,
            y,
            color,
            actual,
        });
        return error.PresentationMismatch;
    }
}

fn expectRegion(surface: *c.SDL_Surface, x0: u32, y0: u32, x1: u32, y1: u32, color: u32) !void {
    for (x0..x1 + 1) |x| for (y0..y1 + 1) |y| {
        if (pixel(surface, @floatFromInt(x), @floatFromInt(y)) == color) return;
    };
    std.log.err("Region {d},{d}..{d},{d} lacks #{x:0>6}", .{ x0, y0, x1, y1, color });
    return error.PresentationMismatch;
}

fn expectGray(surface: *c.SDL_Surface, x: f32, y: f32, shade: u32) !void {
    const actual = pixel(surface, x, y);
    for ([_]u5{ 0, 8, 16 }) |shift| {
        const channel: i32 = @intCast((actual >> shift) & 255);
        if (@abs(channel - @as(i32, @intCast(shade))) > 2) {
            std.log.err("At {d},{d}: expected gray {d}, found #{x:0>6}", .{
                x,
                y,
                shade,
                actual,
            });
            return error.PresentationMismatch;
        }
    }
}

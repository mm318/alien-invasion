const std = @import("std");
const c = @import("c");
const data = @import("data");
const sim = @import("game");

// The original 400x350 drawing surface sits five pixels inside its border.
const origin: f32 = 5;
const origin_y: f32 = 5;
const playfield_clip: c.SDL_Rect = .{ .x = 5, .y = 5, .w = 400, .h = 350 };
pub const Renderer = struct {
    renderer: *c.SDL_Renderer,
    atlas: *c.SDL_Texture,
    font: *c.SDL_Texture,
    paused_since_ns: ?u64 = null,

    pub fn init(r: *c.SDL_Renderer) !Renderer {
        const atlas = try load(r, data.atlas);
        errdefer c.SDL_DestroyTexture(atlas);
        const font = try load(r, data.font);
        return .{ .renderer = r, .atlas = atlas, .font = font };
    }

    pub fn deinit(d: *Renderer) void {
        c.SDL_DestroyTexture(d.atlas);
        c.SDL_DestroyTexture(d.font);
    }

    fn load(r: *c.SDL_Renderer, bytes: []const u8) !*c.SDL_Texture {
        const io = c.SDL_IOFromConstMem(bytes.ptr, bytes.len) orelse return error.SdlError;
        const surface = c.SDL_LoadPNG_IO(io, true) orelse return error.SdlError;
        defer c.SDL_DestroySurface(surface);

        const texture = c.SDL_CreateTextureFromSurface(r, surface) orelse return error.SdlError;
        _ = c.SDL_SetTextureScaleMode(texture, c.SDL_SCALEMODE_LINEAR);
        _ = c.SDL_SetTextureBlendMode(texture, c.SDL_BLENDMODE_BLEND);
        return texture;
    }

    fn color(d: *Renderer, rgb: u32) void {
        _ = c.SDL_SetRenderDrawColor(
            d.renderer,
            @truncate(rgb >> 16),
            @truncate(rgb >> 8),
            @truncate(rgb),
            255,
        );
    }

    fn rect(d: *Renderer, x: f32, y: f32, w: f32, h: f32, rgb: u32) void {
        d.color(rgb);
        const r: c.SDL_FRect = .{ .x = origin + x, .y = origin_y + y, .w = w, .h = h };
        _ = c.SDL_RenderFillRect(d.renderer, &r);
    }

    fn sprite(d: *Renderer, id: data.Sprite, x: f32, y: f32, w: f32, h: f32) void {
        const s = data.rects[@backingInt(id)];
        const src: c.SDL_FRect = .{ .x = s[0], .y = s[1], .w = s[2], .h = s[3] };
        const dst: c.SDL_FRect = .{ .x = origin + x, .y = origin_y + y, .w = w, .h = h };
        _ = c.SDL_RenderTexture(d.renderer, d.atlas, &src, &dst);
    }

    fn textBaseline(
        d: *Renderer,
        value: []const u8,
        x: f32,
        baseline: f32,
        size: f32,
        rgb: u32,
    ) void {
        _ = c.SDL_SetTextureColorMod(
            d.font,
            @truncate(rgb >> 16),
            @truncate(rgb >> 8),
            @truncate(rgb),
        );
        var px = x;
        var previous: ?usize = null;
        const scale = size / data.font_size;

        for (value) |ch| {
            if (ch < 32 or ch > 126) continue;
            const index: usize = ch - 32;
            const g = data.glyphs[index];
            if (previous) |prev| px += f(data.kernings[prev][index]) / 64 * scale;
            const src: c.SDL_FRect = .{
                .x = f(g[0]),
                .y = f(g[1]),
                .w = f(g[2]),
                .h = f(g[3]),
            };
            const dst: c.SDL_FRect = .{
                .x = origin + px + f(g[4]) * scale,
                .y = origin_y + baseline + f(g[5]) * scale,
                .w = f(g[2]) * scale,
                .h = f(g[3]) * scale,
            };
            if (g[2] > 0 and g[3] > 0) _ = c.SDL_RenderTexture(d.renderer, d.font, &src, &dst);
            px += f(g[6]) / 64 * scale;
            previous = index;
        }
    }

    // JavaGraphics.drawString uses bottom-left alignment, or middle-center.
    fn text(d: *Renderer, value: []const u8, x: f32, y: f32, size: f32, rgb: u32) void {
        d.textBaseline(value, x, y + data.font_descent * size, size, rgb);
    }

    fn textWidth(value: []const u8, size: f32) f32 {
        var width: f32 = 0;
        var previous: ?usize = null;
        for (value) |ch| if (ch >= 32 and ch <= 126) {
            const index: usize = ch - 32;
            if (previous) |prev| width += f(data.kernings[prev][index]);
            width += f(data.glyphs[index][6]);
            previous = index;
        };
        return width / 64 * size / data.font_size;
    }

    fn center(d: *Renderer, value: []const u8, y: f32, size: f32, rgb: u32) void {
        d.textBaseline(
            value,
            200 - textWidth(value, size) / 2,
            y + (data.font_ascent + data.font_descent) * size / 2,
            size,
            rgb,
        );
    }

    fn number(
        d: *Renderer,
        prefix: []const u8,
        value: anytype,
        x: f32,
        y: f32,
        size: f32,
        rgb: u32,
    ) void {
        var buf: [100]u8 = undefined;
        const s = std.fmt.bufPrint(&buf, "{s}{d}", .{ prefix, value }) catch return;
        d.text(s, x, y, size, rgb);
    }

    fn circle(d: *Renderer, x: f32, y: f32, radius: f32, rgb: u32) void {
        d.color(rgb);
        var prevx = origin + x + radius;
        var prevy = origin_y + y;
        for (1..49) |i| {
            const angle = f(i) * std.math.tau / 48;
            const px = origin + x + @cos(angle) * radius;
            const py = origin_y + y + @sin(angle) * radius;
            _ = c.SDL_RenderLine(d.renderer, prevx, prevy, px, py);
            prevx = px;
            prevy = py;
        }
    }

    fn explosionFrame(d: *Renderer, x: i32, y: i32, frame: u32) void {
        if (frame > 16) return;
        const id: data.Sprite = @fromBackingInt(@intCast(@backingInt(data.Sprite.exp_01) + frame));
        const size = data.rects[@backingInt(id)];
        d.sprite(id, f(x), f(y), size[2], size[3]);
    }

    fn enemyExplosion(d: *Renderer, a: sim.Alien, particles: *const [20]sim.Particle) void {
        // Unity draws explosion sprites/particles outside the decorative border.
        _ = c.SDL_SetRenderClipRect(d.renderer, null);
        defer _ = c.SDL_SetRenderClipRect(d.renderer, &playfield_clip);

        const frame = 25 - a.explosion;
        if (frame <= 16) d.explosionFrame(a.x - 6, a.y - 10, frame);
        if (frame >= 4 and frame <= 20) d.explosionFrame(a.x + 1, a.y - 12, frame - 4);
        if (frame >= 7 and frame <= 23) d.explosionFrame(a.x - 10, a.y - 9, frame - 7);
        d.color(0xc96800);
        for (particles) |p| _ = c.SDL_RenderLine(
            d.renderer,
            origin + f(p.x),
            origin_y + f(p.y),
            origin + f(p.x + 1),
            origin_y + f(p.y + 1),
        );
    }

    fn playerExplosion(d: *Renderer, g: *const sim.Game) void {
        _ = c.SDL_SetRenderClipRect(d.renderer, null);
        defer _ = c.SDL_SetRenderClipRect(d.renderer, &playfield_clip);
        // The player advances one flame frame every two simulation updates.
        const frame = (50 - g.dying) / 2;
        if (frame <= 16) d.explosionFrame(g.player_x - 3, 275, frame);
        if (frame >= 3 and frame <= 19) d.explosionFrame(g.player_x + 11, 271, frame - 3);
        if (frame >= 6 and frame <= 22) d.explosionFrame(g.player_x - 15, 277, frame - 6);

        // DrawPlayerExplosion reduces both RGB and alpha in five 20% bands.
        const shade: u32 = 255 - 51 * @as(u32, @min(4, frame / 5));
        const rgb = shade * 0x010101;
        for (g.player_particles) |p| d.filledCircleAlpha(f(p.x), f(p.y), 5, rgb, @intCast(shade));
    }

    pub fn render(d: *Renderer, g: *const sim.Game) void {
        d.renderAt(g, c.SDL_GetTicksNS());
    }

    pub fn renderAt(d: *Renderer, g: *const sim.Game, now_ns: u64) void {
        // Unity's DrawCanvas toggles the shield color even when Update is paused.
        // This clock only selects presentation colors; it never advances the game.
        const flash_phase = if (g.phase == .paused) phase: {
            if (d.paused_since_ns == null) d.paused_since_ns = now_ns;
            const flash_period_ns = @divTrunc(@as(u64, 1_000_000_000), sim.tick_rate);
            break :phase (g.tick + (now_ns - d.paused_since_ns.?) / flash_period_ns) % 2;
        } else phase: {
            d.paused_since_ns = null;
            break :phase g.tick % 2;
        };

        d.color(0);
        _ = c.SDL_RenderClear(d.renderer);

        d.sprite(.GameBorder, -5, -5, sim.width, sim.height);

        if (g.phase == .controls) {
            d.controls();
            return;
        }

        _ = c.SDL_SetRenderClipRect(d.renderer, &playfield_clip);
        for (g.stars) |s| d.rect(
            f(s.x),
            f(s.y),
            if (s.speed > 4) 1 else 0.65,
            0.8,
            if (s.speed > 3) 0xffffff else 0x999999,
        );
        d.sprite(.earth, 300, 50, 83, 68);

        if (g.phase == .title) {
            d.center("Alien Invasion", 155, 20, 0xff0000);
            d.center("by", 175, 12, 0xff0000);
            d.center("Ben Librojo", 195, 12, 0xff0000);
        } else {
            for (g.aliens) |a| {
                if (a.dead) continue;
                if (a.explosion > 0) d.enemyExplosion(a, &g.enemy_particles) else {
                    const n: usize = @backingInt(data.Sprite.ALIEN_1A) +
                        a.kind * 4 + @as(usize, @intCast(g.tick / 11 % 4));
                    d.sprite(@fromBackingInt(@intCast(n)), f(a.x), f(a.y), 40, 40);
                }
            }

            if (g.dying > 0) {
                d.playerExplosion(g);
            } else if (g.teleport_frame >= 0) {
                d.sprite(
                    @fromBackingInt(@intCast(
                        @backingInt(data.Sprite.n_tp2) +
                            @as(usize, @intCast(@min(3, g.teleport_frame))),
                    )),
                    f(g.player_x),
                    295,
                    40,
                    40,
                );
            } else if (g.invincible > 0) {
                d.sprite(
                    @fromBackingInt(@intCast(
                        @backingInt(data.Sprite.n_tp2) + @as(usize, @intCast(g.tick % 4)),
                    )),
                    f(g.player_x),
                    295,
                    40,
                    40,
                );
            } else d.sprite(.n_player, f(g.player_x), 295, 40, 40);

            if (g.shielding) d.circle(
                f(g.player_x) + 20,
                317,
                22,
                if (flash_phase == 0) 0x0000ff else 0xffffff,
            );

            for (g.bullets) |b| if (b.active) {
                d.filledCircle(f(b.x), f(b.y), 4, 0x00ff00);
            };

            if (g.laser.shot.active) {
                const x = f(g.laser.shot.x);
                const y = f(g.laser.shot.y);
                const length = f(@max(0, @min(295 - g.laser.shot.y, g.laser.length)));
                d.rect(x - 1, y, 3, length, 0xff0000);
                d.rect(x, y, 1, length, 0xffeb04);
            }

            if (g.missile.shot.active) {
                d.sprite(.n_missile, f(g.missile.shot.x), f(g.missile.shot.y), 5, 12);
                const a = g.aliens[g.missile.target];
                if (!a.dead and a.explosion == 0) d.outlineRect(f(a.x), f(a.y), 40, 40, 0x808080);
            }

            if (g.cluster.shot.active) {
                if (g.cluster.detonating) {
                    const diam = f(g.cluster.diameter);
                    const rgb: u32 = if (flash_phase == 0) 0xff0000 else 0xffeb04;
                    d.circle(f(g.cluster.shot.x), f(g.cluster.shot.y), diam / 2, rgb);
                } else d.sprite(.n_cluster, f(g.cluster.shot.x), f(g.cluster.shot.y), 10, 10);
            }

            if (g.pickup.active) d.sprite(.pickup, f(g.pickup.x), f(g.pickup.y), 20, 20);
            for (g.aliens) |a| if (a.bullet.active) {
                d.filledCircle(f(a.bullet.x), f(a.bullet.y), 4, 0xff0000);
            };

            if (g.message_time > 0) {
                const x: f32 = if (std.mem.eql(u8, g.message, "Temporary Invincibility"))
                    130
                else if (std.mem.eql(u8, g.message, "Picked Up Triple Fire Upgrade"))
                    105
                else if (std.mem.eql(u8, g.message, "Picked Up Some Laser Ammo"))
                    125
                else if (std.mem.endsWith(u8, g.message, "Ammo") or
                    std.mem.startsWith(u8, g.message, "Shield"))
                    110
                else
                    100;
                d.text(g.message, x, 12, 12, if (g.tick % 2 == 0) 0xffffff else 0x808080);
            }

            if (g.phase == .paused) d.center(">> PAUSED <<", 175, 12, 0xff0000);
            if (g.phase == .game_over) {
                d.rect(85, 138, 240, 100, 0);
                d.center("Game Over", 147, 20, 0xff0000);
                var buf: [80]u8 = undefined;
                const s = std.fmt.bufPrint(&buf, "Score : {d}", .{g.score}) catch "";
                d.center(s, 181, 12, 0xffffff);
            }

            d.hud(g, flash_phase);
        }

        d.number("Level : ", g.level, 2, 15, 12, 0xffffff);
        d.number("Score : ", g.score, 2, 347, 12, 0xffffff);
        if (!g.sound_on) d.text("Sound Off", 329, 15, 12, 0xff0000);
        _ = c.SDL_SetRenderClipRect(d.renderer, null);
    }

    fn controls(d: *Renderer) void {
        d.center("Controls", 30, 20, 0xff0000);

        const bindings = [_][2][]const u8{
            .{ "Move", "Left / Right or J / L" },
            .{ "Blaster", "Space" },
            .{ "Missile", "W" },
            .{ "Cluster bomb", "D; press again to detonate" },
            .{ "Laser", "A" },
            .{ "Shield", "Hold Up / I" },
            .{ "Teleport", "Down / K" },
            .{ "Pause / resume", "P / Escape" },
            .{ "Sound", "S" },
            .{ "Fullscreen", "F11" },
        };
        for (bindings, 0..) |binding, i| {
            const y = 65 + f(i) * 22;
            d.text(binding[0], 20, y, 12, 0xffffff);
            d.text(binding[1], 140, y, 12, 0xffffff);
        }

        d.center("Gamepad: stick / D-pad, A / B / X / Y", 300, 11, 0xffffff);
        d.center("Press any key to return", 330, 12, 0xffffff);
    }

    fn filledCircle(d: *Renderer, x: f32, y: f32, diameter: f32, rgb: u32) void {
        d.filledCircleAlpha(x, y, diameter, rgb, 255);
    }

    fn filledCircleAlpha(d: *Renderer, x: f32, y: f32, diameter: f32, rgb: u32, alpha: u8) void {
        _ = c.SDL_SetTextureAlphaMod(d.atlas, alpha);
        _ = c.SDL_SetTextureColorMod(
            d.atlas,
            @truncate(rgb >> 16),
            @truncate(rgb >> 8),
            @truncate(rgb),
        );
        d.sprite(.SolidCircle, x - diameter / 2, y - diameter / 2, diameter, diameter);
        _ = c.SDL_SetTextureColorMod(d.atlas, 255, 255, 255);
        _ = c.SDL_SetTextureAlphaMod(d.atlas, 255);
    }

    fn outlineRect(d: *Renderer, x: f32, y: f32, w: f32, h: f32, rgb: u32) void {
        d.color(rgb);
        _ = c.SDL_RenderLine(d.renderer, origin + x, origin_y + y, origin + x + w, origin_y + y);
        _ = c.SDL_RenderLine(
            d.renderer,
            origin + x + w,
            origin_y + y,
            origin + x + w,
            origin_y + y + h,
        );
        _ = c.SDL_RenderLine(
            d.renderer,
            origin + x + w,
            origin_y + y + h,
            origin + x,
            origin_y + y + h,
        );
        _ = c.SDL_RenderLine(d.renderer, origin + x, origin_y + y + h, origin + x, origin_y + y);
    }

    fn hud(d: *Renderer, g: *const sim.Game, flash_phase: u64) void {
        d.rect(99, 337, 1, 10, 0xffeb04);
        d.number("", g.laser_ammo, 103, 347, 12, 0xffffff);

        d.sprite(.n_missile, 130, 337, 5, 12);
        d.number("", g.missile_ammo, 138, 347, 12, 0xffffff);

        d.sprite(.n_cluster, 167, 337, 10, 10);
        d.number("", g.cluster_ammo, 180, 347, 12, 0xffffff);

        d.sprite(.n_player_half, 212, 331, 15, 15);
        d.circle(219.5, 340.5, 10.5, if (flash_phase == 0) 0xffffff else 0x0000ff);
        d.outlineRect(240, 340, 100, 3, 0x808080);
        if (g.shield > 0) d.rect(241, 341, @max(0, f(@divTrunc(g.shield, 10)) - 1), 2, 0xffffff);

        d.sprite(.n_player_half, 366, 331, 15, 15);
        d.number("x", @max(0, g.lives), 382, 346, 12, 0xffffff);
    }
};

fn f(n: anytype) f32 {
    return @floatFromInt(n);
}

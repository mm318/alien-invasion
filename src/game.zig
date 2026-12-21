const std = @import("std");

// Coordinates and increments follow the Unity IL2CPP/WebAssembly build.
pub const width = 410;
pub const height = 360;
pub const tick_rate = 26;
pub const Phase = enum { controls, title, playing, paused, game_over };
pub const Sound = enum { explosion, pickup, fire, blaster, missile, cluster, afterburner, laser };
pub const Input = struct {
    left: bool = false,
    right: bool = false,
    blaster: bool = false,
    laser: bool = false,
    missile: bool = false,
    cluster: bool = false,
    shield: bool = false,
    teleport: bool = false,
};
pub const Point = struct { x: i32 = 0, y: i32 = 0, active: bool = false };
pub const Alien = struct {
    x: i32 = 0,
    y: i32 = 0,
    sx: i32 = 1,
    sy: i32 = 1,
    dx: i32 = 1,
    dy: i32 = 1,
    kind: usize = 0,
    dead: bool = false,
    explosion: u32 = 0,
    bullet: Point = .{},
    dodged: bool = false,
};
pub const Star = struct { x: i32, y: i32, speed: i32 };
pub const Particle = struct { x: i32 = 0, y: i32 = 0, dx: i32 = 0, dy: i32 = 0 };
pub const Missile = struct { shot: Point = .{}, target: usize = 0, level: i32 = 3 };
pub const Cluster = struct { shot: Point = .{}, detonating: bool = false, diameter: i32 = 5, max_diameter: i32 = 100, armed: bool = false };
pub const Laser = struct { shot: Point = .{}, length: i32 = 40 };
pub const Pickup = enum { triple, spread, cluster_ammo, missile_ammo, laser_ammo, shield, missile_upgrade, laser_upgrade, cluster_upgrade };

pub const Game = struct {
    phase: Phase = .controls,
    tick: u64 = 0,
    random: u32 = 1,
    player_x: i32 = 160,
    lives: i32 = 3, // Spare ships, in addition to the current ship.
    score: u32 = 0,
    highscore: u32 = 0,
    level: u32 = 0,
    shield: i32 = 1000,
    shielding: bool = false,
    invincible: u32 = 100,
    dying: u32 = 0,
    teleport_frame: i32 = -1,
    teleport_out: bool = false,
    teleport_ready: bool = true,
    triple: bool = false,
    spread: bool = false,
    laser_ammo: u32 = 5,
    missile_ammo: u32 = 5,
    cluster_ammo: u32 = 5,
    bullets: [5]Point = @splat(.{}),
    aliens: [5]Alien = @splat(.{}),
    missile: Missile = .{},
    cluster: Cluster = .{},
    laser: Laser = .{},
    pickup: Point = .{},
    stars: [50]Star = undefined,
    // The original has two independent 20-fragment banks. Enemy explosions
    // share their bank: another kill replaces it instead of adding more debris.
    enemy_particles: [20]Particle = @splat(.{}),
    player_particles: [20]Particle = @splat(.{}),
    entry: i32 = 0,
    ceiling: i32 = 100,
    homing: i32 = 0,
    depth: i32 = 100,
    formation_kind: usize = 0,
    sound_on: bool = true,
    sounds: std.EnumSet(Sound) = .{},
    message: []const u8 = "",
    message_time: u32 = 0,
    game_over_delay: u32 = 0,

    pub fn init(seed: u32) Game {
        var g: Game = .{ .random = if (seed == 0) 1 else seed };
        for (&g.stars) |*s| s.* = .{ .x = g.rand(400), .y = g.rand(350), .speed = g.rand(5) + 1 };
        return g;
    }

    fn rand(g: *Game, max: u32) i32 {
        var x = g.random;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        g.random = x;
        return @intCast(x % max);
    }

    pub fn start(g: *Game) void {
        const hi = g.highscore;
        const sound_enabled = g.sound_on;
        const seed = g.random;
        g.* = init(seed);
        g.highscore = hi;
        g.sound_on = sound_enabled;
        g.phase = .playing;
        g.spawnWave();
        g.msg("Temporary Invincibility", 100);
    }

    pub fn accept(g: *Game) void {
        switch (g.phase) {
            .controls => g.phase = .title,
            .title => g.start(),
            .paused => g.phase = .playing,
            .game_over => if (g.game_over_delay == 0) {
                g.start();
            },
            else => {},
        }
    }

    pub fn pause(g: *Game) void {
        if (g.phase == .playing) g.phase = .paused else if (g.phase == .paused) g.phase = .playing;
    }

    fn msg(g: *Game, text: []const u8, ticks: u32) void {
        g.message = text;
        g.message_time = ticks;
    }
    fn sound(g: *Game, s: Sound) void {
        if (g.sound_on) g.sounds.insert(s);
    }

    pub fn spawnWave(g: *Game) void {
        const formation = g.rand(100) > 20;
        if (formation) g.formation_kind = (g.formation_kind + 1) % 3;
        const sx = 1 + g.rand(10);
        const sy = 1 + g.rand(5);
        g.ceiling = 100 + g.rand(@intCast(g.depth));
        const xoff = g.rand(20);
        const yoff = g.rand(20);
        var miny: i32 = 10000;
        for (&g.aliens, 0..) |*a, i| {
            const n: i32 = @intCast(i);
            a.* = .{
                .x = 300 - n * 30 + xoff,
                .y = g.ceiling - yoff - n * 30,
                .sx = if (formation) sx else g.rand(10) + 1,
                .sy = if (formation) sy else g.rand(5) + 1,
                .dx = if (formation or g.rand(2) == 0) 1 else -1,
                .dy = if (formation or g.rand(2) == 0) 1 else -1,
                .kind = if (formation) g.formation_kind else @intCast(g.rand(3)),
            };
            miny = @min(miny, a.y);
        }
        g.entry = miny + 40;
        for (&g.aliens) |*a| a.y -= g.entry;
    }

    fn nextWave(g: *Game) void {
        g.level += 1;
        if (g.homing <= 3) {
            if (g.level == 5 or g.level == 10 or g.level == 15 or g.level == 20) g.homing += 1;
        } else if (g.depth <= 209) g.depth += 20;
        g.spawnWave();
    }

    pub fn step(g: *Game, in: Input) void {
        if (g.phase == .paused or g.phase == .controls) return;
        g.tick +%= 1;
        for (&g.stars) |*s| {
            s.y += s.speed;
            if (s.y >= 350) {
                s.y = 0;
                s.x = g.rand(400);
            }
        }
        if (g.phase == .title) return;
        if (g.phase == .game_over) {
            if (g.game_over_delay > 0) g.game_over_delay -= 1;
            return;
        }
        if (g.message_time > 0) g.message_time -= 1;
        if (g.invincible > 0) g.invincible -= 1;
        g.shielding = in.shield and g.shield > 0 and g.dying == 0;
        if (g.shielding) g.shield = @max(0, g.shield - 5);
        if (!in.teleport and g.teleport_frame < 0) g.teleport_ready = true;
        if (!in.cluster and g.cluster.shot.active) g.cluster.armed = true;

        if (g.entry > 0) {
            g.entry -= 5;
            for (&g.aliens) |*a| a.y += 5;
        }
        var all_dead = true;
        for (&g.aliens) |*a| {
            if (a.explosion > 0) {
                // UpdateAlien advances the shared bank once per exploding alien.
                for (&g.enemy_particles) |*p| {
                    p.x += p.dx;
                    p.y += p.dy;
                }
                a.explosion -= 1;
                if (a.explosion == 0) a.dead = true;
            }
            if (!a.dead) all_dead = false;
            if (a.dead or a.explosion > 0) continue;
            if (g.entry <= 0) {
                if (a.dx == 1 and a.x >= 351) {
                    a.dx = -1;
                    a.x = 350;
                }
                if (a.dx == -1 and a.x <= 10) {
                    a.dx = 1;
                    a.x = 11;
                }
                if (a.dy == 1 and a.y > g.ceiling) {
                    a.dy = -1;
                    a.y = g.ceiling;
                }
                if (a.dy == -1 and a.y <= 49) {
                    a.dy = 1;
                    a.y = 50;
                }
                a.x += a.sx * a.dx;
                a.y += a.sy * a.dy;
                if (!a.bullet.active) {
                    a.bullet = .{ .x = a.x + 20, .y = a.y + 40, .active = true };
                    a.dodged = false;
                }
            }
        }
        if (all_dead and !g.cluster.detonating) g.nextWave();
        for (&g.aliens) |*a| {
            if (!a.bullet.active) continue;
            a.bullet.y += 5;
            if (!a.dodged and g.dying == 0) {
                const delta = g.player_x + 20 - a.bullet.x;
                if (delta > g.homing) a.bullet.x += g.homing else if (delta < -g.homing) a.bullet.x -= g.homing;
            }
            if (a.bullet.y > 295 and a.bullet.y <= 334 and a.bullet.x > g.player_x and a.bullet.x < g.player_x + 40) {
                a.bullet.active = false;
                if (!g.shielding and g.teleport_frame < 0 and g.invincible == 0) g.killPlayer();
            }
            if (a.bullet.y >= 345) a.bullet.active = false;
        }
        for (&g.bullets, 0..) |*b, i| {
            if (!b.active) continue;
            b.y -= 10;
            if (g.spread) {
                b.x += switch (i) {
                    1 => -1,
                    2 => 1,
                    3 => -2,
                    4 => 2,
                    else => 0,
                };
            }
            if (b.y <= 9 or b.x < 0 or b.x > 400) {
                b.active = false;
                continue;
            }
            for (&g.aliens, 0..) |*a, ai| if (alive(a) and inside(b.x, b.y, a.x, a.y, 40, 40)) {
                b.active = false;
                g.explodeAlien(ai);
                break;
            };
        }
        if (g.laser.shot.active) {
            g.laser.shot.y -= 15;
            for (&g.aliens, 0..) |*a, ai| if (alive(a) and g.laser.shot.x > a.x and g.laser.shot.x < a.x + 40 and g.laser.shot.y < a.y + 40 and g.laser.shot.y + g.laser.length > a.y) {
                g.explodeAlien(ai);
            };
            if (g.laser.shot.y + g.laser.length <= 9) g.laser.shot.active = false;
        }
        if (g.missile.shot.active) {
            const m = &g.missile;
            m.shot.y -= 12;
            const target = &g.aliens[m.target];
            if (m.shot.x < target.x + 20) m.shot.x += m.level else if (m.shot.x > target.x + 20) m.shot.x -= 3;
            for (&g.aliens, 0..) |*a, ai| if (alive(a) and overlap(m.shot.x, m.shot.y, 24, 10, a.x, a.y, 40, 40)) {
                m.shot.active = false;
                g.explodeAlien(ai);
            };
            if (m.shot.y <= 9) m.shot.active = false;
        }
        if (g.cluster.shot.active) {
            const cl = &g.cluster;
            if (cl.detonating) {
                for (&g.aliens, 0..) |*a, ai| if (alive(a) and overlap(cl.shot.x - @divTrunc(cl.diameter, 2), cl.shot.y - @divTrunc(cl.diameter, 2), cl.diameter, cl.diameter, a.x, a.y, 40, 40)) {
                    g.explodeAlien(ai);
                };
                cl.diameter += 5;
                if (cl.diameter > cl.max_diameter) {
                    cl.shot.active = false;
                    cl.detonating = false;
                }
            } else {
                cl.shot.y -= 10;
                if (cl.shot.y <= 9) cl.shot.active = false;
            }
        }
        if (g.pickup.active) {
            g.pickup.y += 6;
            if (overlap(g.player_x, 295, 40, 40, g.pickup.x, g.pickup.y, 20, 20) and g.dying == 0) {
                g.collectRandom();
                g.pickup.active = false;
            }
            if (g.pickup.y >= 351) g.pickup.active = false;
        }
        if (g.dying > 0) {
            for (&g.player_particles) |*p| {
                p.x += p.dx;
                p.y += p.dy;
            }
            g.dying -= 1;
            if (g.dying == 0) {
                g.lives -= 1;
                if (g.lives < 0) {
                    g.phase = .game_over;
                    g.game_over_delay = 100;
                }
                g.restartPlayer();
            }
            return;
        }
        if (g.teleport_frame >= 0) {
            if (g.teleport_out) {
                g.teleport_frame += 1;
                if (g.teleport_frame >= 4) {
                    g.teleport_frame = 3;
                    g.teleport_out = false;
                    g.player_x = if (g.player_x <= 179) 359 else 1;
                }
            } else {
                g.teleport_frame -= 1;
            }
        }
        if (in.left and g.player_x >= 10) g.player_x -= 10;
        if (in.right and g.player_x <= 349) g.player_x += 10;
        if (!in.shield) {
            if (in.blaster and !g.bullets[0].active) g.fireBlaster();
            if (in.laser and !g.laser.shot.active and g.laser_ammo > 0) {
                g.laser_ammo -= 1;
                g.laser.shot = .{ .x = g.player_x + 20, .y = 295, .active = true };
                g.sound(.laser);
            }
            if (in.missile and !g.missile.shot.active and g.missile_ammo > 0) {
                g.missile_ammo -= 1;
                g.missile.shot = .{ .x = g.player_x + 18, .y = 289, .active = true };
                var best: i32 = 10000;
                for (g.aliens, 0..) |a, i| if (!a.dead and a.explosion == 0) {
                    const d = @abs(a.x + 20 - g.missile.shot.x);
                    if (d < best) {
                        best = @intCast(d);
                        g.missile.target = i;
                    }
                };
                g.sound(.missile);
            }
            if (in.cluster) {
                if (!g.cluster.shot.active and g.cluster_ammo > 0) {
                    g.cluster_ammo -= 1;
                    g.cluster.shot = .{ .x = g.player_x + 15, .y = 290, .active = true };
                    g.cluster.diameter = 5;
                    g.cluster.detonating = false;
                    g.cluster.armed = false;
                    g.sound(.fire);
                } else if (g.cluster.armed and !g.cluster.detonating) {
                    g.cluster.detonating = true;
                    g.sound(.cluster);
                }
            }
        }
        if (in.teleport and g.teleport_ready and g.teleport_frame < 0) {
            g.teleport_frame = 0;
            g.teleport_out = true;
            g.teleport_ready = false;
            for (&g.aliens) |*a| if (a.bullet.active) {
                a.dodged = true;
            };
        }
    }

    fn restartPlayer(g: *Game) void {
        g.player_x = 160;
        g.invincible = 100;
        g.shield = 1000;
        g.triple = false;
        g.spread = false;
        g.laser_ammo = 5;
        g.missile_ammo = 5;
        g.cluster_ammo = 5;
        g.missile.level = 3;
        g.laser.length = 40;
        g.cluster.max_diameter = 100;
        g.teleport_frame = -1;
        g.teleport_ready = true;
        g.msg("Temporary Invincibility", 100);
    }

    fn fireBlaster(g: *Game) void {
        g.bullets[0] = .{ .x = g.player_x + 19, .y = 289, .active = true };
        if (g.triple) {
            g.bullets[1] = .{ .x = g.player_x, .y = 300, .active = true };
            g.bullets[2] = .{ .x = g.player_x + 39, .y = 300, .active = true };
        }
        if (g.spread) {
            g.bullets[3] = .{ .x = g.player_x - 5, .y = 305, .active = true };
            g.bullets[4] = .{ .x = g.player_x + 44, .y = 305, .active = true };
        }
        g.sound(.blaster);
    }

    pub fn killPlayer(g: *Game) void {
        if (g.dying > 0) return;
        g.dying = 50;
        g.sound(.explosion);
        for (&g.player_particles) |*p| p.* = .{
            .x = g.player_x + 20,
            .y = 315,
            .dx = g.rand(20) - 8,
            .dy = 2 - g.rand(10),
        };
        g.message_time = 0;
    }

    pub fn explodeAlien(g: *Game, i: usize) void {
        const a = &g.aliens[i];
        if (!alive(a)) return;
        a.explosion = 25;
        g.score +|= @intCast(20 + 2 * a.sx);
        g.highscore = @max(g.highscore, g.score);
        g.sound(.explosion);
        var last = true;
        for (g.aliens) |other| if (!other.dead and other.explosion == 0) {
            last = false;
        };
        if (last) g.pickup = .{ .x = a.x + 10, .y = a.y + 20, .active = true };
        for (&g.enemy_particles) |*p| p.* = .{
            .x = a.x + 20,
            .y = a.y + 20,
            .dx = g.rand(20) - 8,
            .dy = g.rand(20) - 8,
        };
    }

    fn collectRandom(g: *Game) void {
        if (g.rand(100) >= 75 and !g.spread) {
            g.collect(if (g.triple) .spread else .triple);
            return;
        }
        const n = g.rand(100);
        g.collect(if (n < 20) .cluster_ammo else if (n < 40) .missile_ammo else if (n < 60) .laser_ammo else if (n < 80) .shield else if (n < 87) .missile_upgrade else if (n < 94) .laser_upgrade else .cluster_upgrade);
    }

    pub fn collect(g: *Game, pickup: Pickup) void {
        const text: []const u8 = switch (pickup) {
            .triple => blk: {
                g.triple = true;
                break :blk "Picked Up Triple Fire Upgrade";
            },
            .spread => blk: {
                g.triple = true;
                g.spread = true;
                break :blk "Picked Up Spreader Fire Upgrade";
            },
            .cluster_ammo => blk: {
                g.cluster_ammo +|= 5;
                break :blk "Picked Up Cluster Bomb Ammo";
            },
            .missile_ammo => blk: {
                g.missile_ammo +|= 5;
                break :blk "Picked Up Heat Seeker Ammo";
            },
            .laser_ammo => blk: {
                g.laser_ammo +|= 5;
                break :blk "Picked Up Some Laser Ammo";
            },
            .shield => blk: {
                g.shield = 1000;
                break :blk "Shield Now At Full Strength";
            },
            .missile_upgrade => blk: {
                g.missile.level +|= 1;
                break :blk "Picked Up Heat Seeker Upgrade";
            },
            .laser_upgrade => blk: {
                g.laser.length +|= 40;
                break :blk "Picked Up Laser Weapon Upgrade";
            },
            .cluster_upgrade => blk: {
                g.cluster.max_diameter +|= 50;
                break :blk "Picked Up Cluster Bomb Upgrade";
            },
        };
        g.msg(text, 50);
        g.sound(.pickup);
    }
};

fn alive(a: *const Alien) bool {
    return !a.dead and a.explosion == 0;
}
fn inside(x: i32, y: i32, bx: i32, by: i32, w: i32, h: i32) bool {
    return x > bx and x < bx + w and y > by and y < by + h;
}
fn overlap(x: i32, y: i32, w: i32, h: i32, bx: i32, by: i32, bw: i32, bh: i32) bool {
    return x < bx + bw and x + w > bx and y < by + bh and y + h > by;
}

test "starting inventory and bounded movement follow recovered constants" {
    var g = Game.init(123);
    g.start();
    try std.testing.expectEqual(@as(i32, 3), g.lives);
    try std.testing.expectEqual(@as(u32, 5), g.laser_ammo);
    for (0..200) |_| g.step(.{ .left = true, .shield = true });
    try std.testing.expect(g.player_x >= 0 and g.player_x <= 9);
    try std.testing.expectEqual(@as(i32, 0), g.shield);
    for (0..100) |_| g.step(.{ .right = true });
    try std.testing.expect(g.player_x <= 359);
}

test "pause freezes simulation and resumes" {
    var g = Game.init(42);
    g.start();
    g.pause();
    const tick = g.tick;
    g.step(.{ .blaster = true });
    try std.testing.expectEqual(tick, g.tick);
    try std.testing.expect(!g.bullets[0].active);
    g.pause();
    g.step(.{ .blaster = true });
    try std.testing.expect(g.bullets[0].active);
}

test "shield blocks weapons and teleport crosses the playfield" {
    var g = Game.init(42);
    g.start();
    g.step(.{ .shield = true, .blaster = true, .missile = true, .laser = true });
    try std.testing.expect(!g.bullets[0].active and !g.missile.shot.active and !g.laser.shot.active);
    g.step(.{ .teleport = true });
    for (0..4) |_| g.step(.{});
    try std.testing.expectEqual(@as(i32, 359), g.player_x);
    for (0..5) |_| g.step(.{});
    g.step(.{ .teleport = true });
    for (0..4) |_| g.step(.{});
    try std.testing.expectEqual(@as(i32, 1), g.player_x);
}

test "cluster requires release before manual detonation and ammo is consumed once" {
    var g = Game.init(7);
    g.start();
    g.step(.{ .cluster = true });
    g.step(.{ .cluster = true });
    try std.testing.expect(!g.cluster.detonating);
    try std.testing.expectEqual(@as(u32, 4), g.cluster_ammo);
    g.step(.{});
    g.step(.{ .cluster = true });
    try std.testing.expect(g.cluster.detonating);
}

test "scoring is awarded once, five deaths advance wave, upgrades reset on ship loss" {
    var g = Game.init(7);
    g.start();
    g.explodeAlien(0);
    const score = g.score;
    g.explodeAlien(0);
    try std.testing.expectEqual(score, g.score);
    for (1..5) |i| g.explodeAlien(i);
    for (0..25) |_| g.step(.{});
    try std.testing.expectEqual(@as(u32, 1), g.level);
    g.collect(.spread);
    g.collect(.laser_upgrade);
    g.killPlayer();
    for (0..50) |_| g.step(.{});
    try std.testing.expectEqual(@as(i32, 2), g.lives);
    try std.testing.expect(!g.triple and !g.spread);
    try std.testing.expectEqual(@as(i32, 40), g.laser.length);
}

test "four lost ships reach game over and restarting retains high score" {
    var g = Game.init(1234);
    g.start();
    g.explodeAlien(0);
    const hi = g.highscore;
    for (0..4) |_| {
        g.killPlayer();
        for (0..50) |_| g.step(.{});
    }
    try std.testing.expectEqual(Phase.game_over, g.phase);
    try std.testing.expectEqual(@as(i32, -1), g.lives);
    g.accept();
    try std.testing.expectEqual(Phase.game_over, g.phase);
    for (0..100) |_| g.step(.{});
    g.accept();
    try std.testing.expectEqual(Phase.playing, g.phase);
    try std.testing.expectEqual(hi, g.highscore);
    try std.testing.expectEqual(@as(u32, 0), g.score);
}

test "deterministic sustained simulation keeps inventory and coordinates valid" {
    var a = Game.init(4321);
    var b = Game.init(4321);
    a.start();
    b.start();
    for (0..30_000) |i| {
        const in: Input = .{ .left = i % 120 < 60, .right = i % 120 >= 60, .blaster = true, .laser = i % 100 < 20, .missile = i % 160 < 30, .cluster = i % 40 < 5, .teleport = i % 140 == 0, .shield = i % 200 > 180 };
        a.step(in);
        b.step(in);
        if (a.phase == .game_over) {
            a.accept();
            b.accept();
        }
        try std.testing.expectEqual(a.score, b.score);
        try std.testing.expectEqual(a.player_x, b.player_x);
        try std.testing.expect(a.player_x >= 0 and a.player_x <= 359);
        try std.testing.expect(a.shield >= 0 and a.shield <= 1000);
        try std.testing.expect(a.missile.target < a.aliens.len);
    }
}

test "enemy and player debris use independent twenty-fragment banks and original launch ranges" {
    var g = Game.init(54321);
    g.start();
    g.aliens[0].x = 50;
    g.aliens[0].y = 70;
    g.explodeAlien(0);
    const enemy_before = g.enemy_particles;
    for (enemy_before) |p| {
        try std.testing.expectEqual(@as(i32, 70), p.x);
        try std.testing.expectEqual(@as(i32, 90), p.y);
        try std.testing.expect(p.dx >= -8 and p.dx <= 11);
        try std.testing.expect(p.dy >= -8 and p.dy <= 11);
    }
    g.player_x = 200;
    g.killPlayer();
    try std.testing.expectEqualDeep(enemy_before, g.enemy_particles);
    const player_before = g.player_particles;
    for (player_before) |p| {
        try std.testing.expectEqual(@as(i32, 220), p.x);
        try std.testing.expectEqual(@as(i32, 315), p.y);
        try std.testing.expect(p.dx >= -8 and p.dx <= 11);
        try std.testing.expect(p.dy >= -7 and p.dy <= 2);
    }
    g.aliens[1].x = 130;
    g.aliens[1].y = 90;
    g.explodeAlien(1);
    try std.testing.expectEqualDeep(player_before, g.player_particles);
    for (g.enemy_particles) |p| {
        try std.testing.expectEqual(@as(i32, 150), p.x);
        try std.testing.expectEqual(@as(i32, 110), p.y);
    }
}

test "debris motion follows its owner and respects pause and explosion lifetimes" {
    var g = Game.init(321);
    g.start();
    g.entry = 0;
    for (&g.aliens) |*a| a.dead = true;
    for (g.aliens[0..2]) |*a| a.* = .{ .explosion = 25 };
    g.enemy_particles = @splat(.{ .x = 100, .y = 100, .dx = 2, .dy = -3 });
    g.player_particles = @splat(.{ .x = 200, .y = 300, .dx = -1, .dy = -2 });
    g.dying = 50;
    g.step(.{});
    // The shipped game updates its shared enemy bank once for each exploding alien.
    try std.testing.expectEqual(@as(i32, 104), g.enemy_particles[0].x);
    try std.testing.expectEqual(@as(i32, 94), g.enemy_particles[0].y);
    try std.testing.expectEqual(@as(i32, 199), g.player_particles[0].x);
    try std.testing.expectEqual(@as(i32, 298), g.player_particles[0].y);
    try std.testing.expectEqual(@as(u32, 24), g.aliens[0].explosion);
    try std.testing.expectEqual(@as(u32, 49), g.dying);
    g.pause();
    const snapshot = g;
    g.step(.{});
    try std.testing.expectEqualDeep(snapshot, g);
    g.pause();
    for (0..23) |_| g.step(.{});
    try std.testing.expectEqual(@as(u32, 1), g.aliens[0].explosion);
    try std.testing.expectEqual(@as(u32, 26), g.dying);
    g.step(.{});
    try std.testing.expectEqual(@as(u32, 0), g.aliens[0].explosion);
    try std.testing.expectEqual(@as(u32, 25), g.dying);
}

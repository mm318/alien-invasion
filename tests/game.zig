const std = @import("std");
const sim = @import("game");

const Game = sim.Game;
const Phase = sim.Phase;
const Input = sim.Input;

test "startup opens the game title and one confirmation starts playing" {
    var g = Game.init(123);

    try std.testing.expectEqual(Phase.title, g.phase);

    g.accept();

    try std.testing.expectEqual(Phase.playing, g.phase);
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

test "wave entry matches JavaScript movement and delays firing until entry finishes" {
    var g = Game.init(1);
    g.phase = .playing;
    g.ceiling = 150;
    g.entry = 60;
    g.invincible = 10000;
    for (&g.aliens, 0..) |*alien, i| {
        const n: i32 = @intCast(i);
        alien.* = .{
            .x = 310 - n * 30,
            .y = 80 - n * 30,
            .sx = 6,
            .sy = 3,
        };
    }

    g.step(.{});

    try std.testing.expectEqual(@as(i32, 55), g.entry);
    for (g.aliens, 0..) |alien, i| {
        const n: i32 = @intCast(i);
        try std.testing.expectEqual(@as(i32, 316) - n * 30, alien.x);
        try std.testing.expectEqual(@as(i32, 88) - n * 30, alien.y);
        try std.testing.expect(!alien.bullet.active);
    }

    for (0..10) |_| {
        g.step(.{});
        for (g.aliens) |alien| try std.testing.expect(!alien.bullet.active);
    }
    g.step(.{});

    // Coordinates from engine.js updateAliens() after the same twelve updates.
    const expected = [_][2]i32{
        .{ 320, 151 },
        .{ 352, 146 },
        .{ 322, 116 },
        .{ 292, 86 },
        .{ 262, 56 },
    };
    try std.testing.expectEqual(@as(i32, 0), g.entry);
    for (g.aliens, expected) |alien, point| {
        try std.testing.expectEqual(point[0], alien.x);
        try std.testing.expectEqual(point[1], alien.y);
        try std.testing.expect(alien.bullet.active);
    }
}

test "independent aliens bounce off every movement boundary during entry" {
    var g = Game.init(1);
    g.phase = .playing;
    g.ceiling = 150;
    g.entry = 20;
    for (&g.aliens) |*alien| alien.dead = true;
    g.aliens[0] = .{
        .x = 10,
        .y = -30,
        .sx = 6,
        .sy = 3,
        .dx = -1,
        .dy = -1,
    };
    g.aliens[1] = .{ .x = 351, .y = 149, .sx = 4, .sy = 2 };

    g.step(.{});

    try std.testing.expectEqual(@as(i32, 15), g.entry);
    try std.testing.expectEqual(@as(i32, 17), g.aliens[0].x);
    try std.testing.expectEqual(@as(i32, 53), g.aliens[0].y);
    try std.testing.expectEqual(@as(i32, 1), g.aliens[0].dx);
    try std.testing.expectEqual(@as(i32, 1), g.aliens[0].dy);
    try std.testing.expectEqual(@as(i32, 346), g.aliens[1].x);
    try std.testing.expectEqual(@as(i32, 148), g.aliens[1].y);
    try std.testing.expectEqual(@as(i32, -1), g.aliens[1].dx);
    try std.testing.expectEqual(@as(i32, -1), g.aliens[1].dy);
    for (g.aliens) |alien| try std.testing.expect(!alien.bullet.active);
}

test "shield blocks weapons and teleport crosses the playfield" {
    var g = Game.init(42);
    g.start();
    g.step(.{ .shield = true, .blaster = true, .missile = true, .laser = true });

    try std.testing.expect(
        !g.bullets[0].active and !g.missile.shot.active and !g.laser.shot.active,
    );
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
        const in: Input = .{
            .left = i % 120 < 60,
            .right = i % 120 >= 60,
            .blaster = true,
            .laser = i % 100 < 20,
            .missile = i % 160 < 30,
            .cluster = i % 40 < 5,
            .teleport = i % 140 == 0,
            .shield = i % 200 > 180,
        };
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

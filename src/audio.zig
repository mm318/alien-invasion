const c = @import("c");
const data = @import("data");
const sim = @import("game");

pub const Audio = struct {
    device: c.SDL_AudioDeviceID = 0,
    streams: [12]?*c.SDL_AudioStream = @splat(null),

    pub fn init() !Audio {
        var a: Audio = .{};
        errdefer a.deinit();

        const spec: c.SDL_AudioSpec = .{
            .format = c.SDL_AUDIO_S16LE,
            .channels = 1,
            .freq = 22050,
        };

        a.device = c.SDL_OpenAudioDevice(c.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, null);
        if (a.device == 0) return error.AudioDevice;

        for (&a.streams) |*s| {
            s.* = c.SDL_CreateAudioStream(&spec, null) orelse return error.AudioDevice;
            if (!c.SDL_BindAudioStream(a.device, s.*)) return error.AudioDevice;
            _ = c.SDL_SetAudioStreamGain(s.*, 0.4);
        }

        if (!c.SDL_ResumeAudioDevice(a.device)) return error.AudioDevice;
        return a;
    }

    pub fn deinit(a: *Audio) void {
        for (a.streams) |s| if (s != null) {
            c.SDL_DestroyAudioStream(s);
        };

        if (a.device != 0) c.SDL_CloseAudioDevice(a.device);
        a.* = .{};
    }

    pub fn update(a: *Audio, g: *sim.Game) void {
        defer g.sounds = .{};
        if (!g.sound_on or g.phase == .paused) {
            for (a.streams) |s| if (s != null) {
                _ = c.SDL_ClearAudioStream(s);
            };
            return;
        }

        var it = g.sounds.iterator();
        while (it.next()) |sound| {
            const region = data.sounds[@backingInt(sound)];
            for (a.streams) |maybe| if (maybe) |s| {
                if (c.SDL_GetAudioStreamQueued(s) == 0) {
                    const bytes = data.pcm[region[0]..][0..region[1]];
                    _ = c.SDL_PutAudioStreamData(s, bytes.ptr, @intCast(bytes.len));
                    _ = c.SDL_FlushAudioStream(s);
                    break;
                }
            };
        }
    }
};

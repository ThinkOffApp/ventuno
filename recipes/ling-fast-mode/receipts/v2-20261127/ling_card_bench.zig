//! Local card bench (not for upstream): pp512 and tg128 from reset state, fixed LCG token IDs, 1 warm-up + 3.
//! usage: ling-card-bench [--fast] MODEL.gguf THREADS [REPEATS]
const std = @import("std");
const cpu = @import("ling_cpu");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const w = &out.interface;
    var fast = false;
    var verify = false;
    var pos: [3][]const u8 = undefined;
    var npos: usize = 0;
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--fast")) fast = true else if (std.mem.eql(u8, arg, "--verify-cache")) verify = true else if (npos < 3) {
            pos[npos] = arg;
            npos += 1;
        }
    }
    if (npos < 2) return error.Usage;
    const threads = try std.fmt.parseInt(usize, pos[1], 10);
    const repeats: usize = if (npos == 3) try std.fmt.parseInt(usize, pos[2], 10) else 4;
    const t_open = std.Io.Clock.awake.now(init.io);
    var file = try cpu.gguf.File.open(init.gpa, init.io, pos[0]);
    defer file.close(init.io);
    if (fast) {
        if (comptime !@hasDecl(cpu.gguf.File, "enableFastMode")) return error.NoFastMode;
        if (comptime @hasDecl(cpu.gguf_repack_cache.Cache, "Verify")) {
            try file.enableFastMode(if (verify) .full else .sampled);
        } else try @call(.auto, cpu.gguf.File.enableFastMode, .{&file});
    }
    const c = try file.config();
    var session = try cpu.Gguf.Session.init(init.gpa, &file, c, 512, threads);
    defer session.deinit();
    const t_ready = std.Io.Clock.awake.now(init.io);
    try w.print("OPEN mode={s} threads={d} seconds={d:.3}\n", .{ if (fast) "fast" else "exact", threads, @as(f64, @floatFromInt(t_open.durationTo(t_ready).toNanoseconds())) / 1e9 });
    try w.flush();
    var ids: [512]u32 = undefined;
    var state: u64 = 1;
    for (&ids) |*id| {
        state = state *% 6364136223846793005 +% 1;
        id.* = @intCast((state >> 32) % c.vocab);
    }
    var check: u64 = 0;
    for (0..repeats) |r| {
        session.reset();
        try w.print("BEGIN pp512 {d}\n", .{r});
        try w.flush();
        const t0 = std.Io.Clock.awake.now(init.io);
        var at: usize = 0;
        while (at < 512) : (at += 8) {
            const step = try session.prefillChunk(ids[at..][0..8], at + 8 == 512);
            if (at + 8 == 512) check = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(step.logits));
        }
        const ns = t0.durationTo(std.Io.Clock.awake.now(init.io)).toNanoseconds();
        try w.print("END pp512 {d} ns={d} tps={d:.6} logits={x}\n", .{ r, ns, 512.0 * 1e9 / @as(f64, @floatFromInt(ns)), check });
        try w.flush();
    }
    for (0..repeats) |r| {
        session.reset();
        check = 0;
        try w.print("BEGIN tg128 {d}\n", .{r});
        try w.flush();
        const t0 = std.Io.Clock.awake.now(init.io);
        for (ids[0..128]) |id| {
            const step = try session.step(&.{id});
            check = std.hash.Wyhash.hash(check, std.mem.sliceAsBytes(step.logits));
        }
        const ns = t0.durationTo(std.Io.Clock.awake.now(init.io)).toNanoseconds();
        try w.print("END tg128 {d} ns={d} tps={d:.6} logits={x}\n", .{ r, ns, 128.0 * 1e9 / @as(f64, @floatFromInt(ns)), check });
        try w.flush();
    }
}

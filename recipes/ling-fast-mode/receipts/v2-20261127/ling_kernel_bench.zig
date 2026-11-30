//! Local kernel microbench (not for upstream): synthetic Q4_K/Q6_K rows, one thread, ns per weight.
const std = @import("std");
const builtin = @import("builtin");
const cpu = @import("ling_cpu");

fn now() u64 {
    if (builtin.os.tag == .linux) {
        var ts: std.os.linux.timespec = undefined;
        _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
        return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
    }
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

fn fill(a: std.mem.Allocator, comptime q6: bool, width: usize, n: usize, seed: u64) ![]u8 {
    var prng = std.Random.DefaultPrng.init(seed);
    const rng = prng.random();
    const bpr = width / 256;
    const bb: usize = if (q6) 210 else 144;
    const raw = try a.alloc(u8, n * bpr * bb);
    for (0..n * bpr) |bi| {
        const b = raw[bi * bb ..][0..bb];
        for (b) |*byte| byte.* = rng.int(u8);
        const d: f16 = @floatCast(0.01 + rng.float(f32) * 0.25);
        if (q6) {
            std.mem.writeInt(u16, b[208..210], @bitCast(d), .little);
        } else {
            const m: f16 = @floatCast(0.005 + rng.float(f32) * 0.15);
            std.mem.writeInt(u16, b[0..2], @bitCast(d), .little);
            std.mem.writeInt(u16, b[2..4], @bitCast(m), .little);
        }
    }
    return raw;
}

fn hash(x: []const f32) u64 {
    return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(x));
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const w = &out.interface;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const reps: usize = if (args.len > 1) try std.fmt.parseInt(usize, args[1], 10) else 20;
    const width: usize = 1536;
    const n: usize = 2048;
    var prng = std.Random.DefaultPrng.init(42);
    const rng = prng.random();
    const x = try a.alloc(f32, 8 * width);
    for (x) |*v| v.* = (rng.float(f32) - 0.5) * 4.0;
    const y = try a.alloc(f32, 8 * n);
    inline for (.{ false, true }) |q6| {
        const raw = try fill(a, q6, width, n, 7);
        const kind: @TypeOf(@as(@import("ling_cpu").gguf.views.View, undefined).tensor.kind) = if (q6) .q6_k else .q4_k;
        for ([_]usize{ 1, 2, 4, 8 }) |count| {
            var best: u64 = std.math.maxInt(u64);
            for (0..reps) |_| {
                const t0 = now();
                cpu.gguf_rows.dispatchRange(kind, raw.ptr, x.ptr, y.ptr, count, width, n, true, 0, n);
                best = @min(best, now() - t0);
            }
            try w.print("exact {s} rows={d}: {d:.4} ns/weight/row  ({d:.3} ms per call) hash {x}\n", .{ if (q6) "q6_k" else "q4_k", count, @as(f64, @floatFromInt(best)) / @as(f64, @floatFromInt(width * n * count)), @as(f64, @floatFromInt(best)) / 1e6, hash(y[0 .. count * n]) });
            try w.flush();
        }
        if (comptime @hasDecl(cpu, "gguf_repack8")) if (cpu.gguf_q4_sdot.checkTarget()) |_| {
            const r8 = cpu.gguf_repack8;
            const bpr = width / 256;
            const acts = try a.alloc(cpu.gguf_q4_sdot.Activation256, 8 * bpr);
            {
                var best: u64 = std.math.maxInt(u64);
                for (0..reps * 20) |_| {
                    const t0 = now();
                    try cpu.gguf_q4_sdot.quantize256(x[0..width], acts[0..bpr], true);
                    best = @min(best, now() - t0);
                }
                if (!q6) try w.print("fast quantize256 one row of {d}: {d:.3} us\n", .{ width, @as(f64, @floatFromInt(best)) / 1e3 });
            }
            for (0..8) |r| try cpu.gguf_q4_sdot.quantize256(x[r * width ..][0..width], acts[r * bpr ..][0..bpr], true);
            const T = if (q6) r8.BlockQ6Kx8 else r8.BlockQ4Kx8;
            const tiles = try a.alignedAlloc(T, .@"16", (n / 8) * bpr);
            if (q6) r8.repackQ6KInto(raw, width, n, tiles) else r8.repackQ4KInto(raw, width, n, tiles);
            for ([_]usize{ 1, 2, 3, 4, 6, 8 }) |count| {
                var best: u64 = std.math.maxInt(u64);
                for (0..reps) |_| {
                    const t0 = now();
                    if (q6) r8.projectRangeQ6Kx8(tiles.ptr, raw.ptr, acts.ptr, y.ptr, count, bpr, n, true, 0, n / 8) else r8.projectRangeQ4Kx8(tiles.ptr, raw.ptr, acts.ptr, y.ptr, count, bpr, n, true, 0, n / 8);
                    best = @min(best, now() - t0);
                }
                try w.print("fast  {s} rows={d}: {d:.4} ns/weight/row  ({d:.3} ms per call) hash {x}\n", .{ if (q6) "q6_k" else "q4_k", count, @as(f64, @floatFromInt(best)) / @as(f64, @floatFromInt(width * n * count)), @as(f64, @floatFromInt(best)) / 1e6, hash(y[0 .. count * n]) });
                try w.flush();
            }
        } else |_| {};
    }
    if (comptime @hasDecl(cpu, "bench_mla")) try cpu.bench_mla.run(a, w, reps, &now);
    try w.flush();
}

const std = @import("std");
const build_options = @import("build_options");
const cbor = @import("zbor");
const zgp = @import("zgp");
const typst = @import("typst.zig");
const gnuplot = @import("gnuplot.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const c_allocator = std.heap.c_allocator;

pub const panic = std.debug.no_panic;
pub const std_options: std.Options = .{
    .log_level = @fromBackingInt(@backingInt(build_options.log_level)),
};

comptime {
    @export(&pluginInit, .{ .name = "init" });
    @export(&pluginExec, .{ .name = "exec" });
}

fn pluginInit() callconv(.c) typst.ReturnValue {
    zgp.init("svg");
    return .success;
}

fn pluginExec(length: usize) callconv(.c) typst.ReturnValue {
    // Do nothing when length is 0
    if (length == 0) return .success;

    bridge(length) catch |err| {
        const err_msg = switch (err) {
            error.GnuplotError => zgp.errorMessage(),
            else => @errorName(err),
        };
        typst.send(err_msg);
        return .failure;
    };

    return .success;
}

fn bridge(length: usize) !void {
    var arena_state = std.heap.ArenaAllocator.init(c_allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const input = try typstInput(arena, length);
    // Do nothing when code is empty
    if (input.code.len == 0) return;

    const output = try gnuplot.call(arena, input);
    var buffer: Io.Writer.Allocating = .init(arena);
    try output.toCbor(&buffer.writer);
    typst.send(buffer.written());
}

fn typstInput(allocator: Allocator, length: usize) !gnuplot.Input {
    const buf = try allocator.alloc(u8, length);
    defer allocator.free(buf);
    typst.receive(buf);

    var reader: Io.Reader = .fixed(buf);
    const data_item: cbor.DataItem = try .new(&reader);
    const input = try data_item.decode(gnuplot.Input, .{ .allocator = allocator });
    return input;
}

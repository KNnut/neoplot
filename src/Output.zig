const std = @import("std");
const cbor = @import("zbor");

pub const Output = @This();

terminal: ?[]const u8,
print: ?[]const u8,

pub fn cborSettings() cbor.DataItem.Settings {
    return .{
        .field_settings = &.{
            .{ .name = "terminal", .field_options = .{ .skip = .None } },
            .{ .name = "print", .field_options = .{ .skip = .None } },
        },
    };
}

pub fn toCbor(self: Output, writer: *std.Io.Writer) !void {
    try cbor.DataItem.encode(writer, self, .{});
}

//! Provides functions of the plugin protocol.
//!
//! See https://typst.app/docs/reference/foundations/plugin/.
const std = @import("std");
const log = std.log.scoped(.typst);

extern "typst_env" fn wasm_minimal_protocol_send_result_to_host(ptr: [*]const u8, len: usize) void;
extern "typst_env" fn wasm_minimal_protocol_write_args_to_buffer(ptr: [*]u8) void;

/// Return values used by the plugin protocol.
pub const ReturnValue = enum(i32) {
    success,
    failure,
};

/// Sends `bytes` to Typst.
///
/// `bytes` should be encoded as valid UTF-8
/// when the plugin function signals an error.
pub fn send(bytes: []const u8) void {
    log.debug("bytes={s}", .{bytes});
    wasm_minimal_protocol_send_result_to_host(bytes.ptr, bytes.len);
}

/// Writes arguments into a single buffer.
///
/// `buf` must be large enough to hold all the arguments.
pub fn receive(buf: []u8) void {
    log.debug("buf.len={s}", .{buf.len});
    wasm_minimal_protocol_write_args_to_buffer(buf.ptr);
}

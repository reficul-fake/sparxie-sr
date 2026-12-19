const std = @import("std");
const State = @import("GridFightState.zig");
const Config = @import("GridFightConfig.zig");

// Only box/occupancy tests request this layout; production Start creates none.
pub fn seedBoxes(state: *State, config: Config) void {
    const current = &state.active.?;
    @memcpy(current.forges[0..4], &config.forge.?.boxes(std.crypto.random));
    current.forge_count = 4;
    current.next_forge_uid = 1004;
}

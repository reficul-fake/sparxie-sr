const std = @import("std");
const protocol = @import("protocol");
const Misc = @import("data/misc_config.zig");

// PamChat_ActivityModuleID. Without this schedule the client opens the friend tab.
const pam_chat_module_id: u32 = 5008901;

pub const Phase = enum { all, time_limit, resident };
pub const Selection = struct {
    activity_id: u32,
    phase: Phase = .all,
    begin_time: i64 = 1664308800,
    end_time: i64 = 4294967295,
};

// null preserves the range-based policy; [] explicitly selects no activities.
pub fn parse(value: std.json.Value, allocator: std.mem.Allocator) !?[]const Selection {
    if (value == .null) return null;
    const parsed = std.json.parseFromValue([]const Selection, allocator, value, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidActivitySchedules,
    };
    defer parsed.deinit();
    for (parsed.value, 0..) |selection, i| {
        if (selection.activity_id == 0 or selection.begin_time < 0 or selection.begin_time >= selection.end_time or selection.end_time > std.math.maxInt(u32))
            return error.InvalidActivitySchedules;
        for (parsed.value[0..i]) |previous| {
            if (previous.activity_id == selection.activity_id) return error.DuplicateActivitySchedule;
        }
    }
    return try allocator.dupe(Selection, parsed.value);
}

pub fn find(config: *const Misc.ActivityConfig, activity_id: u32) ?*const Misc.Activity {
    for (config.activity_config.items) |*activity| {
        if (activity.activity_id == activity_id) return activity;
    }
    return null;
}

fn modules(activity: *const Misc.Activity, phase: Phase) [2][]const u32 {
    return .{
        if (phase != .resident) activity.activity_module_list.items else &.{},
        if (phase != .time_limit) activity.resident_module_list.items else &.{},
    };
}

// The client indexes by module ID and checks the candidate's ActivityID. Reject
// competing selections rather than leaving equal-window candidates to client order.
pub fn validate(config: *const Misc.ActivityConfig, selections: ?[]const Selection) !void {
    const selected = selections orelse return;
    for (selected, 0..) |selection, i| {
        const activity = find(config, selection.activity_id) orelse return error.UnknownActivitySchedule;
        const selected_modules = modules(activity, selection.phase);
        if (selected_modules[0].len == 0 and selected_modules[1].len == 0)
            return error.UnavailableActivitySchedulePhase;
        for (selected[0..i]) |previous| {
            if (selection.begin_time >= previous.end_time or previous.begin_time >= selection.end_time) continue;
            const other = find(config, previous.activity_id) orelse return error.UnknownActivitySchedule;
            for (selected_modules) |list| {
                for (list) |module_id| {
                    for (modules(other, previous.phase)) |other_list| {
                        if (std.mem.indexOfScalar(u32, other_list, module_id) != null)
                            return error.ConflictingActivitySchedules;
                    }
                }
            }
        }
    }
}

pub fn append(rsp: *protocol.client.activity_schedule.GetActivityScheduleConfigScRsp, activity: *const Misc.Activity, selection: Selection) !void {
    const selected_modules = modules(activity, selection.phase);
    for (selected_modules, 0..) |list, index| {
        for (list) |module_id| {
            if (module_id == pam_chat_module_id) continue;
            if (index == 1 and std.mem.indexOfScalar(u32, selected_modules[0], module_id) != null) continue;
            try rsp.schedule_data.append(.{
                .module_id = module_id,
                .activity_id = activity.activity_id,
                .begin_time = selection.begin_time,
                .end_time = selection.end_time,
            });
        }
    }
}

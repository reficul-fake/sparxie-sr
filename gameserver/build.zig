const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const protocol = b.dependency("protocol", .{});

    const exe = b.addExecutable(.{
        .name = "gameserver",
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    const lua = addLua(b, target, optimize);
    linkLua(b, exe, lua);
    exe.root_module.addImport("protocol", protocol.module("protocol"));
    if (target.result.os.tag == .windows) {
        exe.addWin32ResourceFile(.{
            .file = b.path("../assets/app.rc"),
            .include_paths = &.{b.path("../assets")},
        });
    }

    b.installArtifact(exe);

    const test_filters = b.option([]const []const u8, "test-filter", "Run protocol tests containing any supplied name filter") orelse &.{};
    const protocol_tests = b.addTest(.{
        .root_source_file = b.path(b.option([]const u8, "test-source", "Test root relative to the gameserver directory") orelse "src/protocol_test.zig"),
        .filters = test_filters,
        .target = target,
        .optimize = optimize,
    });
    linkLua(b, protocol_tests, lua);
    protocol_tests.root_module.addImport("protocol", protocol.module("protocol"));
    const run_protocol_tests = b.addRunArtifact(protocol_tests);
    const test_step = b.step("test", "Run focused client protocol tests");
    test_step.dependOn(&run_protocol_tests.step);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);
}

// The interpreter is shared by the game server and its tests.
fn addLua(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const library = b.addStaticLibrary(.{ .name = "server_lua", .target = target, .optimize = optimize });
    library.linkLibC();
    library.addIncludePath(b.path("vendor/lua"));
    library.addCSourceFiles(.{
        .files = &.{
            "vendor/lua/lapi.c",
            "vendor/lua/lauxlib.c",
            "vendor/lua/lbaselib.c",
            "vendor/lua/lcode.c",
            "vendor/lua/lcorolib.c",
            "vendor/lua/lctype.c",
            "vendor/lua/ldblib.c",
            "vendor/lua/ldebug.c",
            "vendor/lua/ldo.c",
            "vendor/lua/ldump.c",
            "vendor/lua/lfunc.c",
            "vendor/lua/lgc.c",
            "vendor/lua/linit.c",
            "vendor/lua/liolib.c",
            "vendor/lua/llex.c",
            "vendor/lua/lmathlib.c",
            "vendor/lua/lmem.c",
            "vendor/lua/loadlib.c",
            "vendor/lua/lobject.c",
            "vendor/lua/lopcodes.c",
            "vendor/lua/loslib.c",
            "vendor/lua/lparser.c",
            "vendor/lua/lstate.c",
            "vendor/lua/lstring.c",
            "vendor/lua/lstrlib.c",
            "vendor/lua/ltable.c",
            "vendor/lua/ltablib.c",
            "vendor/lua/ltm.c",
            "vendor/lua/lundump.c",
            "vendor/lua/lutf8lib.c",
            "vendor/lua/lvm.c",
            "vendor/lua/lzio.c",
        },
        .flags = if (target.result.os.tag == .windows) &.{} else &.{ "-DLUA_USE_POSIX", "-DLUA_USE_DLOPEN" },
    });
    if (target.result.os.tag != .windows) {
        library.linkSystemLibrary("m");
        library.linkSystemLibrary("dl");
    }
    return library;
}

fn linkLua(b: *std.Build, compile: *std.Build.Step.Compile, lua: *std.Build.Step.Compile) void {
    compile.linkLibC();
    compile.addIncludePath(b.path("vendor/lua"));
    compile.linkLibrary(lua);
    // The release position exists only on the client. Ship the adapter in the
    // executable while keeping one Lua source for Windy and the build.
    compile.root_module.addAnonymousImport("sell_equipment_return", .{
        .root_source_file = b.path("../Lua/sell_equipment_return.lua"),
    });
    compile.root_module.addAnonymousImport("grid_fight_settle_rank", .{
        .root_source_file = b.path("../Lua/grid_fight_settle_rank.lua"),
    });
    compile.root_module.addAnonymousImport("grid_fight_handbook", .{
        .root_source_file = b.path("../Lua/grid_fight_handbook.lua"),
    });
}

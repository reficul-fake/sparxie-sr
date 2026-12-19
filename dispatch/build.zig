const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "dispatch",
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    const httpz_dep = b.dependency("httpz", .{
        .target = target,
        .optimize = optimize,
    });
    if (target.result.os.tag == .windows) useWindowsRequestReader(b, httpz_dep);
    exe.root_module.addImport("httpz", httpz_dep.module("httpz"));

    const protocol_dep = b.dependency("protocol", .{
        .target = target,
        .optimize = optimize,
    });
    exe.root_module.addImport("protocol", protocol_dep.module("protocol"));

    const tls_dep = b.dependency("tls", .{
        .target = target,
        .optimize = optimize,
    });
    exe.root_module.addImport("tls", tls_dep.module("tls"));

    if (target.result.os.tag == .windows) {
        exe.addWin32ResourceFile(.{
            .file = b.path("../assets/app.rc"),
            .include_paths = &.{b.path("../assets")},
        });
    }

    b.installArtifact(exe);

    const gateway_tests = b.addTest(.{
        .root_source_file = b.path("src/gateway_test.zig"),
        .target = target,
        .optimize = optimize,
    });
    gateway_tests.root_module.addImport("httpz", httpz_dep.module("httpz"));
    gateway_tests.root_module.addImport("protocol", protocol_dep.module("protocol"));
    gateway_tests.root_module.addImport("tls", tls_dep.module("tls"));
    const run_gateway_tests = b.addRunArtifact(gateway_tests);
    const test_step = b.step("test", "Run offline 4.5.51 gateway response tests");
    test_step.dependOn(&run_gateway_tests.step);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    const run_dispatch_step = b.step("run-dispatch", "Run dispatch");
    run_dispatch_step.dependOn(&run_cmd.step);
}

// httpz accepts a reader in Request.State.parse, but its blocking worker
// always passes net.Stream. Adapt only that call in the build output.
fn useWindowsRequestReader(b: *std.Build, dep: *std.Build.Dependency) void {
    const worker = dep.builder.build_root.handle.readFileAlloc(b.allocator, "src/worker.zig", std.math.maxInt(usize)) catch |err|
        std.debug.panic("Cannot read httpz worker ({s})", .{@errorName(err)});
    const call = "conn.req_state.parse(conn.req_arena.allocator(), stream)";
    const adapted = "conn.req_state.parse(conn.req_arena.allocator(), @import(\"windows_request_reader.zig\"){ .handle = stream.handle })";
    if (std.mem.count(u8, worker, call) != 1) @panic("Review the Windows request reader for this version of httpz");

    const sources = b.addWriteFiles();
    _ = sources.addCopyDirectory(dep.path("src"), "src", .{ .exclude_extensions = &.{"worker.zig"} });
    _ = sources.addCopyFile(b.path("src/windows_request_reader.zig"), "src/windows_request_reader.zig");
    _ = sources.add("src/worker.zig", std.mem.replaceOwned(u8, b.allocator, worker, call, adapted) catch @panic("OOM"));
    dep.module("httpz").root_source_file = sources.getDirectory().path(b, "src/httpz.zig");
}

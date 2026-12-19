const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const dep_opts = .{ .target = target, .optimize = optimize };

    const protobuf_dep = b.dependency("protobuf", dep_opts);

    const dispatch = b.dependency("dispatch", dep_opts);
    b.installArtifact(dispatch.artifact("dispatch"));

    const gameserver = b.dependency("gameserver", dep_opts);
    b.installArtifact(gameserver.artifact("gameserver"));

    // "run-dispatch" command
    const dispatch_cmd = b.addRunArtifact(dispatch.artifact("dispatch"));
    dispatch_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        dispatch_cmd.addArgs(args);
    }

    const dispatch_step = b.step("run-dispatch", "Run the dispatch server");
    dispatch_step.dependOn(&dispatch_cmd.step);

    // "run-gameserver" command
    const gameserver_cmd = b.addRunArtifact(gameserver.artifact("gameserver"));
    gameserver_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        gameserver_cmd.addArgs(args);
    }

    const gameserver_step = b.step("run-gameserver", "Run the game server");
    gameserver_step.dependOn(&gameserver_cmd.step);
    // Regenerate both formal and business-named types explicitly. Normal builds
    // consume the generated sources already present in the project.
    const gen_proto = b.step("gen-proto", "Generate current Zig bindings from the authoritative proto");
    const proto_tools = b.pathFromRoot(b.option([]const u8, "proto-tools", "Static parser project containing tools/zig_protocol_codegen.py") orelse "../hsr_3.7_real/staic_parse_proto");
    const proto_input = b.pathFromRoot(b.option([]const u8, "proto", "Authoritative proto input") orelse
        b.pathJoin(&.{ proto_tools, "output", "proto_4_5_51_all_type_rust.proto" }));
    const generator = b.addExecutable(.{
        .name = "protoc-gen-zig",
        .root_source_file = b.path("protocol/codegen/main.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    generator.root_module.addImport("protobuf", protobuf_dep.module("protobuf"));
    const generate = b.addSystemCommand(&.{
        "uv",      "run",       "--project", proto_tools,                              "--group",   "dev",     "python",   "-B", "-m", "tools.zig_protocol_codegen",
        "--input", proto_input, "--output",  b.pathFromRoot("protocol/src/generated"), "--package", "current", "--plugin",
    });
    generate.addArtifactArg(generator);
    generate.addArgs(&.{ "--bindings", b.pathFromRoot("protocol/bindings/client.json") });
    generate.setCwd(.{ .cwd_relative = proto_tools });
    const format = b.addSystemCommand(&.{ b.graph.zig_exe, "fmt", b.pathFromRoot("protocol/src/generated") });
    format.step.dependOn(&generate.step);
    gen_proto.dependOn(&format.step);
}

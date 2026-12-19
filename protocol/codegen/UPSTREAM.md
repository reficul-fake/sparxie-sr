# Generator source

The four Zig source files in this directory are copied from zig-protobuf 2.0.0,
revision `da4d17264fcfdd793e71b3a8b466fb0f05bc6fd3`, the version already pinned by
this project. Original paths are under `bootstrapped-generator/` with the same
relative layout. The upstream MIT license and copyright notice are retained in
[LICENSE.md](LICENSE.md).

Local patch: classify a synthetic proto3 optional oneof by its member's
`proto3_optional` flag instead of by member count. Real oneofs retain their
nullable tagged union, including one-member scalar oneofs, so selecting zero
preserves presence. Nullable oneof fields default to `null` for ordinary struct
construction, matching their empty-message state. Synthetic optional fields
continue to generate `?T`.

Generated real oneofs also expose `get_<group>` and `get_<group>_ptr`
accessors for optional value access and mutable borrowing. Repeated fields have
empty list defaults for struct literals; `init(allocator)` still initializes
all containers with the caller's allocator. These are generator changes, not
runtime patches.

The protobuf runtime is unchanged and remains the original pinned dependency.
Build `main.zig` as a host executable and add the existing dependency module as
its `protobuf` import. All other imports are standard library or relative files
included here. This directory contains no separate runtime or upstream tests.
